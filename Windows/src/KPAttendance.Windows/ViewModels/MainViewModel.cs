using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Globalization;
using System.Net.NetworkInformation;
using System.Runtime.CompilerServices;
using System.Windows.Media;
using System.Windows.Threading;
using KPAttendance.Core.Formatting;
using KPAttendance.Core.Models;
using KPAttendance.Core.Network;
using KPAttendance.Core.PayPeriod;
using KPAttendance.Core.Storage;
using KPAttendance.Windows.Services;

namespace KPAttendance.Windows.ViewModels;

public enum DashboardSection
{
    Overview,
    AttendanceLog,
    Analytics,
    PayPeriod,
    Settings
}

public enum AttendanceLogFilter
{
    All,
    Workdays,
    Met,
    Short,
    Issues,
    OffDays
}

public enum PayPeriodDayFilter
{
    All,
    Working,
    Absences,
    Excluded
}

public sealed class MainViewModel : INotifyPropertyChanged, IDisposable
{
    private static readonly int[] RetryDelaysSeconds = [5, 15, 30, 60];
    private static readonly string[] MonthNames =
    [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December"
    ];

    private readonly AppDataStore _dataStore;
    private readonly SecretStore _secretStore;
    private readonly KnowledgeProClient _kpClient = new();
    private readonly EsproClient _esproClient = new();
    private readonly ReleaseUpdater _releaseUpdater = new();
    private readonly WindowsNotificationService _notificationService;
    private readonly TrayIconHost _trayHost;
    private readonly DesktopWidgetController _widgetController;
    private readonly DispatcherTimer _tickTimer;

    private AppSettingsData _settings;
    private PayPeriodConfigData _payConfig;
    private readonly Dictionary<string, AttendanceDay> _payPeriodRecordsByDate = new(StringComparer.Ordinal);

    private DispatcherTimer? _refreshTimer;
    private CancellationTokenSource? _retryCts;
    private CancellationTokenSource? _payRetryCts;
    private int _autoRetryAttempt;
    private int _payRetryAttempt;
    private bool _authBlocked;
    private bool? _wasNetworkAvailable;
    private bool _disposed;

    // Navigation & Shell
    private DashboardSection _selectedSection = DashboardSection.Overview;
    private DateTimeOffset _now = IstTime.Now;
    private AttendanceSnapshot? _snapshot;
    private AttendanceSnapshot? _currentMonthSnapshot;
    private int _selectedYear;
    private int _selectedMonthIndex;
    private bool _isLoading;
    private string? _errorMessage;
    private DateTimeOffset? _nextRetryAt;
    private bool _isSingleSessionConflict;
    private bool _hasSavedCredentials;
    private string _savedUsername = string.Empty;
    private bool _hasEsproBackupSession;
    private string _esproUsername = string.Empty;
    private bool _isUsingFallbackData;
    private string? _fallbackStatusMessage;
    private bool _esproNeedsReauth;

    // Log filters
    private AttendanceLogFilter _logFilter = AttendanceLogFilter.All;
    private string _logSearchText = string.Empty;

    // Pay Period
    private PayPeriodIdentifier _selectedPeriod;
    private PayPeriodEvaluation _payEvaluation;
    private PayPeriodDayFilter _payDayFilter = PayPeriodDayFilter.All;
    private int _simFullLeaves;
    private int _simHalfLeaves;
    private bool _showAllCatalogHolidays;
    private DateTime _newHolidayDate;
    private string _newHolidayName = string.Empty;
    private bool _isPaySyncing;
    private DateTimeOffset? _payLastSyncedAt;
    private string? _payErrorMessage;
    private DateTimeOffset? _payNextRetryAt;
    private bool _payUsingFallback;
    private string? _payFallbackStatusMessage;
    private bool _payEsproNeedsReauth;

    // Releases
    private bool _isCheckingUpdates;
    private GitHubReleaseInfo? _latestRelease;
    private bool _hasUpdateAvailable;
    private string? _updateErrorMessage;
    private DateTimeOffset? _lastUpdateCheckAt;

    public event PropertyChangedEventHandler? PropertyChanged;
    public event Action? OpenDashboardRequested;
    public event Action? ToggleFlyoutRequested;
    public event Action? OpenEsproSignInRequested;
    public event Action? QuitRequested;

    public MainViewModel(TrayIconHost trayHost, DesktopWidgetController widgetController)
    {
        _trayHost = trayHost;
        _widgetController = widgetController;
        _dataStore = new AppDataStore();
        _secretStore = new SecretStore(_dataStore.RootDirectory, new DpapiSecretProtector());
        _notificationService = new WindowsNotificationService((title, msg) => _trayHost.ShowBalloonFallback(title, msg));

        _settings = _dataStore.LoadSettings();
        _payConfig = _dataStore.LoadPayPeriodConfig();

        var initialNow = IstTime.Now;
        _selectedYear = initialNow.Year;
        _selectedMonthIndex = initialNow.Month;
        _selectedPeriod = PayPeriodIdentifier.Current(initialNow, _payConfig.CycleStartDay);
        _newHolidayDate = initialNow.Date;
        _payEvaluation = PayPeriodCalculator.Evaluate(
            _selectedPeriod,
            _payPeriodRecordsByDate,
            BuildHolidayDictionary(),
            _payConfig.PlannedOverrides,
            _payConfig.ThirdSatOverrides,
            _payConfig.HalfDayDates,
            _payConfig.TargetPercentage / 100.0,
            initialNow,
            BuildFullDaySaturdaySet(),
            _payConfig.ThreeHalfDaysEqualOneFull);

        _trayHost.LeftClicked += () => ToggleFlyoutRequested?.Invoke();
        _trayHost.OpenDashboardRequested += () => OpenDashboardRequested?.Invoke();
        _trayHost.SyncRequested += () => _ = RefreshAllAsync();
        _trayHost.ToggleWidgetRequested += enabled => WidgetEnabled = enabled;
        _trayHost.WidgetSizeRequested += size => WidgetSize = size;
        _trayHost.WidgetLayerRequested += layer => WidgetLayer = layer;
        _trayHost.ResetWidgetPositionRequested += ResetWidgetPosition;
        _trayHost.ToggleStartupRequested += enabled => LaunchAtStartup = enabled;
        _trayHost.OpenSettingsRequested += () =>
        {
            SelectedSection = DashboardSection.Settings;
            OpenDashboardRequested?.Invoke();
        };
        _trayHost.QuitRequested += () => QuitRequested?.Invoke();

        NetworkChange.NetworkAvailabilityChanged += OnNetworkAvailabilityChanged;

        _tickTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
        _tickTimer.Tick += (_, _) => OnTick();

        Bootstrap();
    }

    // Collections for lists and charts
    public ObservableCollection<DayRowItem> RecentEntries { get; } = [];
    public ObservableCollection<DayRowItem> TrayRecentEntries { get; } = [];
    public ObservableCollection<DayRowItem> FilteredLogEntries { get; } = [];
    public ObservableCollection<DailyHoursBarItem> RecentHoursBars { get; } = [];
    public ObservableCollection<InOutSpanItem> InOutSpans { get; } = [];
    public ObservableCollection<DeltaBarItem> DailyDeltaBars { get; } = [];
    public ObservableCollection<PayPeriodDayRowItem> PayPeriodLedgerRows { get; } = [];
    public ObservableCollection<HolidayRowItem> DisplayedHolidays { get; } = [];

    // Properties
    public DashboardSection SelectedSection
    {
        get => _selectedSection;
        set
        {
            if (SetField(ref _selectedSection, value))
            {
                OnPropertyChanged(nameof(CurrentSectionTitle));
                OnPropertyChanged(nameof(ShowMonthToolbarControls));
                OnPropertyChanged(nameof(IsOverviewSelected));
                OnPropertyChanged(nameof(IsLogSelected));
                OnPropertyChanged(nameof(IsAnalyticsSelected));
                OnPropertyChanged(nameof(IsPayPeriodSelected));
                OnPropertyChanged(nameof(IsSettingsSelected));
                if (value == DashboardSection.PayPeriod)
                {
                    _ = EnsurePayPeriodLoadedAsync();
                }
                else if (value == DashboardSection.Settings)
                {
                    _ = CheckForUpdatesAsync(force: false);
                }
            }
        }
    }

    public bool IsOverviewSelected { get => SelectedSection == DashboardSection.Overview; set { if (value) SelectedSection = DashboardSection.Overview; } }
    public bool IsLogSelected { get => SelectedSection == DashboardSection.AttendanceLog; set { if (value) SelectedSection = DashboardSection.AttendanceLog; } }
    public bool IsAnalyticsSelected { get => SelectedSection == DashboardSection.Analytics; set { if (value) SelectedSection = DashboardSection.Analytics; } }
    public bool IsPayPeriodSelected { get => SelectedSection == DashboardSection.PayPeriod; set { if (value) SelectedSection = DashboardSection.PayPeriod; } }
    public bool IsSettingsSelected { get => SelectedSection == DashboardSection.Settings; set { if (value) SelectedSection = DashboardSection.Settings; } }

    public bool ShowMonthToolbarControls => SelectedSection is
        DashboardSection.Overview or
        DashboardSection.AttendanceLog or
        DashboardSection.Analytics;

    public string CurrentSectionTitle => SelectedSection switch
    {
        DashboardSection.Overview => SelectedMonthTitle,
        DashboardSection.AttendanceLog => $"Attendance Log — {SelectedMonthTitle}",
        DashboardSection.Analytics => $"Analytics — {SelectedMonthTitle}",
        DashboardSection.PayPeriod => "Pay Period (85% Target)",
        DashboardSection.Settings => "Settings",
        _ => "KP Attendance"
    };

    public string SelectedMonthTitle =>
        (_selectedMonthIndex is >= 1 and <= 12 ? MonthNames[_selectedMonthIndex - 1] : string.Empty) + $" {_selectedYear}";

    public bool IsViewingCurrentMonth => _selectedYear == _now.Year && _selectedMonthIndex == _now.Month;

    public bool HasSavedCredentials
    {
        get => _hasSavedCredentials;
        private set
        {
            if (SetField(ref _hasSavedCredentials, value))
            {
                OnPropertyChanged(nameof(RequiresSignIn));
                RefreshAllComputed();
            }
        }
    }

    public bool RequiresSignIn => !HasSavedCredentials;
    public string SavedUsername { get => _savedUsername; private set => SetField(ref _savedUsername, value); }
    public bool IsLoading { get => _isLoading; private set { if (SetField(ref _isLoading, value)) RefreshAllComputed(); } }
    public string? ErrorMessage { get => _errorMessage; private set { if (SetField(ref _errorMessage, value)) RefreshAllComputed(); } }
    public bool HasError => !string.IsNullOrWhiteSpace(ErrorMessage);
    public bool IsSingleSessionConflict { get => _isSingleSessionConflict; private set => SetField(ref _isSingleSessionConflict, value); }
    public bool HasEsproBackupSession
    {
        get => _hasEsproBackupSession;
        private set
        {
            if (SetField(ref _hasEsproBackupSession, value))
            {
                OnPropertyChanged(nameof(EsproStatusText));
                OnPropertyChanged(nameof(ShowConnectEsproAction));
                OnPropertyChanged(nameof(ShowPayConnectEsproAction));
                OnPropertyChanged(nameof(ConnectEsproButtonLabel));
            }
        }
    }
    public string EsproUsername { get => _esproUsername; private set { if (SetField(ref _esproUsername, value)) OnPropertyChanged(nameof(EsproStatusText)); } }
    public bool EsproNeedsReauth { get => _esproNeedsReauth; private set { if (SetField(ref _esproNeedsReauth, value)) { OnPropertyChanged(nameof(EsproStatusText)); OnPropertyChanged(nameof(ShowConnectEsproAction)); } } }
    public bool IsUsingFallbackData { get => _isUsingFallbackData; private set { if (SetField(ref _isUsingFallbackData, value)) RefreshAllComputed(); } }
    public string? FallbackStatusMessage { get => _fallbackStatusMessage; private set => SetField(ref _fallbackStatusMessage, value); }
    public bool ShowConnectEsproAction =>
        !HasEsproBackupSession ||
        EsproNeedsReauth ||
        (!string.IsNullOrEmpty(ErrorMessage) && ErrorMessage.Contains("ESPro", StringComparison.OrdinalIgnoreCase));
    public string ConnectEsproButtonLabel => HasEsproBackupSession ? "Reconnect ESPro" : "Connect ESPro Backup";

    public string EsproStatusText
    {
        get
        {
            if (!HasEsproBackupSession) return "Not Connected";
            if (EsproNeedsReauth) return "Session Expired — Reconnect";
            return string.IsNullOrEmpty(EsproUsername) ? "Connected" : $"Connected ({EsproUsername})";
        }
    }

    public int? RetryCountdownSeconds =>
        _nextRetryAt is { } at ? Math.Max(0, (int)Math.Ceiling((at - _now).TotalSeconds)) : null;

    public string RetryBannerSubtext => RetryCountdownSeconds is { } s
        ? (s > 0 ? $"Retrying automatically in {s}s…" : "Retrying automatically now…")
        : string.Empty;

    // Settings bindings
    public SchedulePolicy Policy => _settings.Policy;

    public int WeekdayMinutes
    {
        get => (int)Math.Round(_settings.WeekdayTargetSeconds / 60.0);
        set
        {
            int clamped = Math.Clamp(value, 60, 720);
            _settings.WeekdayTargetSeconds = clamped * 60.0;
            SaveSettingsAndRefresh();
        }
    }

    public int SaturdayMinutes
    {
        get => (int)Math.Round(_settings.SaturdayTargetSeconds / 60.0);
        set
        {
            int clamped = Math.Clamp(value, 60, 720);
            _settings.SaturdayTargetSeconds = clamped * 60.0;
            SaveSettingsAndRefresh();
        }
    }

    public int HalfDayMinutes
    {
        get => (int)Math.Round(_settings.HalfDayTargetSeconds / 60.0);
        set
        {
            int clamped = Math.Clamp(value, 60, 480);
            _settings.HalfDayTargetSeconds = clamped * 60.0;
            SaveSettingsAndRefresh();
        }
    }

    public bool WinterTimingsEnabled
    {
        get => _settings.WinterTimingsEnabled;
        set
        {
            if (_settings.WinterTimingsEnabled == value) return;
            _settings.WinterTimingsEnabled = value;
            SaveSettingsAndRefresh();
        }
    }

    public bool EnforceMorningStartFloor
    {
        get => _settings.EnforceMorningStartFloor;
        set
        {
            if (_settings.EnforceMorningStartFloor == value) return;
            _settings.EnforceMorningStartFloor = value;
            SaveSettingsAndRefresh();
        }
    }

    public string BaseMorningStartDisplay
    {
        get => Policy.BaseMorningStartDisplay;
        set
        {
            if (TimeFormatting.TryParseTimeMinutes(value, out var parsed))
            {
                int clamped = Math.Clamp(parsed, 300, 720);
                _settings.MorningStartMinutesFromMidnight = clamped;
                if (_settings.MorningCutoffMinutesFromMidnight < clamped)
                {
                    _settings.MorningCutoffMinutesFromMidnight = clamped;
                }
                SaveSettingsAndRefresh();
            }
            else
            {
                OnPropertyChanged();
            }
        }
    }

    public string BaseMorningCutoffDisplay
    {
        get => Policy.BaseMorningCutoffDisplay;
        set
        {
            if (TimeFormatting.TryParseTimeMinutes(value, out var parsed))
            {
                int minCutoff = Math.Clamp(_settings.MorningStartMinutesFromMidnight, 300, 720);
                _settings.MorningCutoffMinutesFromMidnight = Math.Clamp(parsed, minCutoff, 840);
                SaveSettingsAndRefresh();
            }
            else
            {
                OnPropertyChanged();
            }
        }
    }

    public string BaseAfternoonStartDisplay
    {
        get => Policy.BaseAfternoonStartDisplay;
        set
        {
            if (TimeFormatting.TryParseTimeMinutes(value, out var parsed))
            {
                _settings.AfternoonStartMinutesFromMidnight = Math.Clamp(parsed, 600, 1080);
                SaveSettingsAndRefresh();
            }
            else
            {
                OnPropertyChanged();
            }
        }
    }

    public void AdjustMorningStartMinutes(int delta)
    {
        int clamped = Math.Clamp(_settings.MorningStartMinutesFromMidnight + delta, 300, 720);
        _settings.MorningStartMinutesFromMidnight = clamped;
        if (_settings.MorningCutoffMinutesFromMidnight < clamped)
        {
            _settings.MorningCutoffMinutesFromMidnight = clamped;
        }
        SaveSettingsAndRefresh();
    }

    public void AdjustMorningCutoffMinutes(int delta)
    {
        int minCutoff = Math.Clamp(_settings.MorningStartMinutesFromMidnight, 300, 720);
        _settings.MorningCutoffMinutesFromMidnight = Math.Clamp(_settings.MorningCutoffMinutesFromMidnight + delta, minCutoff, 840);
        SaveSettingsAndRefresh();
    }

    public void AdjustAfternoonStartMinutes(int delta)
    {
        _settings.AfternoonStartMinutesFromMidnight = Math.Clamp(_settings.AfternoonStartMinutesFromMidnight + delta, 600, 1080);
        SaveSettingsAndRefresh();
    }

    public int AutoRefreshMinutes
    {
        get => _settings.AutoRefreshMinutes;
        set
        {
            if (_settings.AutoRefreshMinutes == value) return;
            _settings.AutoRefreshMinutes = value;
            _dataStore.SaveSettings(_settings);
            RestartAutoRefreshTimer();
            OnPropertyChanged();
        }
    }

    public bool NotificationsEnabled
    {
        get => _settings.NotificationsEnabled;
        set
        {
            if (_settings.NotificationsEnabled == value) return;
            _settings.NotificationsEnabled = value;
            _dataStore.SaveSettings(_settings);
            OnPropertyChanged();
        }
    }

    public TrayDisplayMode TrayDisplayMode
    {
        get => _settings.TrayDisplayMode;
        set
        {
            if (_settings.TrayDisplayMode == value) return;
            _settings.TrayDisplayMode = value;
            _dataStore.SaveSettings(_settings);
            OnPropertyChanged();
            UpdateTrayVisuals();
        }
    }

    public bool ReleaseSessionAfterSync
    {
        get => _settings.ReleaseSessionAfterSync;
        set
        {
            if (_settings.ReleaseSessionAfterSync == value) return;
            _settings.ReleaseSessionAfterSync = value;
            _dataStore.SaveSettings(_settings);
            OnPropertyChanged();
        }
    }

    public bool EsproFallbackEnabled
    {
        get => _settings.EsproFallbackEnabled;
        set
        {
            if (_settings.EsproFallbackEnabled == value) return;
            _settings.EsproFallbackEnabled = value;
            _dataStore.SaveSettings(_settings);
            OnPropertyChanged();
        }
    }

    public bool LaunchAtStartup
    {
        get => StartupManager.IsLaunchAtStartupEnabled();
        set
        {
            StartupManager.SetLaunchAtStartup(value);
            OnPropertyChanged();
            UpdateTrayVisuals();
        }
    }

    public bool WidgetEnabled
    {
        get => _settings.WidgetEnabled;
        set
        {
            if (_settings.WidgetEnabled == value) return;
            _settings.WidgetEnabled = value;
            _dataStore.SaveSettings(_settings);
            OnPropertyChanged();
            _widgetController.ApplySettings(_settings);
            UpdateTrayVisuals();
        }
    }

    public DesktopWidgetSize WidgetSize
    {
        get => _settings.WidgetSize;
        set
        {
            if (_settings.WidgetSize == value) return;
            _settings.WidgetSize = value;
            _dataStore.SaveSettings(_settings);
            OnPropertyChanged();
            OnPropertyChanged(nameof(IsWidgetCompact));
            OnPropertyChanged(nameof(IsWidgetStandard));
            _widgetController.ApplySettings(_settings);
            UpdateTrayVisuals();
        }
    }

    public bool IsWidgetCompact => WidgetSize == DesktopWidgetSize.Compact;
    public bool IsWidgetStandard => WidgetSize == DesktopWidgetSize.Standard;

    public DesktopWidgetLayer WidgetLayer
    {
        get => _settings.WidgetLayer;
        set
        {
            if (_settings.WidgetLayer == value) return;
            _settings.WidgetLayer = value;
            _dataStore.SaveSettings(_settings);
            OnPropertyChanged();
            OnPropertyChanged(nameof(IsWidgetDesktopLayer));
            OnPropertyChanged(nameof(IsWidgetFloatingLayer));
            _widgetController.ApplySettings(_settings);
            UpdateTrayVisuals();
        }
    }

    public bool IsWidgetDesktopLayer => WidgetLayer == DesktopWidgetLayer.Desktop;
    public bool IsWidgetFloatingLayer => WidgetLayer == DesktopWidgetLayer.Floating;

    // Profile & Header
    public string EmployeeDisplayName
    {
        get
        {
            var p = CurrentMonthOrSelectedProfile();
            if (p is not null && !string.IsNullOrWhiteSpace(p.EmployeeName))
            {
                return CultureInfo.InvariantCulture.TextInfo.ToTitleCase(p.EmployeeName.ToLowerInvariant());
            }
            return string.IsNullOrEmpty(SavedUsername) ? "KnowledgePro User" : SavedUsername;
        }
    }

    public string EmployeeSubtitle
    {
        get
        {
            var p = CurrentMonthOrSelectedProfile();
            return p is not null && !string.IsNullOrWhiteSpace(p.EmployeeId) ? $"ID {p.EmployeeId}" : SavedUsername;
        }
    }

    public string EmployeeInitials
    {
        get
        {
            var name = CurrentMonthOrSelectedProfile()?.EmployeeName;
            if (string.IsNullOrWhiteSpace(name)) return "KP";
            var parts = name.Split(' ', StringSplitOptions.RemoveEmptyEntries).Take(2);
            var letters = string.Concat(parts.Select(p => char.ToUpperInvariant(p[0])));
            return string.IsNullOrEmpty(letters) ? "KP" : letters;
        }
    }

    public string LastSyncedText =>
        _snapshot is { } snap ? $"Synced {TimeFormatting.TimeOfDay12h(snap.FetchedAt)}" : "Not synced yet";

    // Today & Widget computed properties
    public AttendanceDay? TodayRecord
    {
        get
        {
            var source = _currentMonthSnapshot ?? _snapshot;
            return source?.Days.FirstOrDefault(d => IstTime.IsSameIstDay(d.Date, _now));
        }
    }

    public bool HasTodayRecord => TodayRecord is not null;
    public bool IsViewingCurrentMonthAndHasNoToday => IsViewingCurrentMonth && !HasTodayRecord;

    public DayScheduleMode TodayMode
    {
        get => TodayRecord is { } today ? GetMode(today) : DayScheduleMode.Standard;
        set
        {
            if (TodayRecord is { } today)
            {
                SetMode(value, today);
            }
        }
    }

    public bool IsTodayModeStandard
    {
        get => TodayMode == DayScheduleMode.Standard;
        set { if (value) TodayMode = DayScheduleMode.Standard; }
    }

    public bool IsTodayModeFullDay
    {
        get => TodayMode == DayScheduleMode.FullDay;
        set { if (value) TodayMode = DayScheduleMode.FullDay; }
    }

    public bool IsTodayModeForenoon
    {
        get => TodayMode == DayScheduleMode.ForenoonHalfDay;
        set { if (value) TodayMode = DayScheduleMode.ForenoonHalfDay; }
    }

    public bool IsTodayModeAfternoon
    {
        get => TodayMode == DayScheduleMode.AfternoonHalfDay;
        set { if (value) TodayMode = DayScheduleMode.AfternoonHalfDay; }
    }

    public bool ShowTodayDayModePicker
    {
        get
        {
            if (TodayRecord is not { } t) return false;
            return !Policy.IsSaturday(t.Date) && !Policy.IsSunday(t.Date) && t.InDate is not null;
        }
    }

    public bool ShowTodaySaturdayModePicker
    {
        get
        {
            if (TodayRecord is not { } t) return false;
            return Policy.IsSaturday(t.Date) && t.InDate is not null;
        }
    }

    public string TodaySatDefaultLabel => $"Saturday ({TimeFormatting.CompactHoursMinutes(Policy.SaturdayTargetSeconds)})";
    public string TodaySatFullDayLabel => $"Full Day ({TimeFormatting.CompactHoursMinutes(Policy.WeekdayTargetSeconds)})";

    public string TodayHeaderDateText => TodayRecord is { } t
        ? $"Today — {TimeFormatting.FullDate(t.Date)}"
        : $"Today — {TimeFormatting.FullDate(_now)}";

    public string TodayEmptyStateText => IsLoading
        ? "Syncing today's attendance from KnowledgePro…"
        : "No punch recorded for today yet.";

    public string TodayStatusLabel => TodayRecord?.Status.Label ?? "No Punch";

    public string WidgetTodayTitle => TodayRecord?.Status.Kind switch
    {
        AttendanceStatusKind.InProgress => "Clocked In",
        AttendanceStatusKind.Present => "Completed",
        AttendanceStatusKind.Sunday => "Sunday",
        AttendanceStatusKind.Holiday => "Holiday",
        AttendanceStatusKind.Absent => "Absent",
        AttendanceStatusKind.Partial => "Partial",
        null => "Today",
        _ => TodayRecord!.Status.Label
    };

    public string TodayTimerText
    {
        get
        {
            if (TodayRecord is not { } today) return IsLoading ? "Syncing…" : "—";
            if (today.InDate is null) return today.Status.Label;
            var worked = today.WorkedDurationSeconds(_now, Policy, GetMode(today));
            return TimeFormatting.Hms(worked);
        }
    }

    public string WidgetTimerText
    {
        get
        {
            if (!HasSavedCredentials) return "Sign in";
            if (TodayRecord is not { } today) return IsLoading ? "Syncing…" : "Waiting…";
            var mode = GetMode(today);
            var worked = today.WorkedDurationSeconds(_now, Policy, mode);
            if (today.Status.Kind == AttendanceStatusKind.InProgress) return TimeFormatting.Hms(worked);
            return today.InDate is not null ? TimeFormatting.HoursMinutes(worked) : today.Status.Label;
        }
    }

    public double TodayProgress
    {
        get
        {
            if (TodayRecord is not { } today) return 0;
            var mode = GetMode(today);
            var target = Policy.TargetSeconds(today.Date, mode);
            if (target <= 0) return 1.0;
            var worked = today.WorkedDurationSeconds(_now, Policy, mode);
            return Math.Clamp(worked / target, 0, 1);
        }
    }

    public string TodayProgressPercentText
    {
        get
        {
            if (TodayRecord is not { } today) return "0%";
            var target = Policy.TargetSeconds(today.Date, GetMode(today));
            if (target <= 0) return today.Status.Label;
            return $"{(int)Math.Round(TodayProgress * 100)}%";
        }
    }

    public string TodayTargetSummaryText
    {
        get
        {
            if (TodayRecord is not { } today) return string.Empty;
            var mode = GetMode(today);
            var target = Policy.TargetSeconds(today.Date, mode);
            if (target <= 0) return today.Status.Label;
            return Policy.IsSaturday(today.Date)
                ? (mode == DayScheduleMode.FullDay
                    ? $"Saturday Full Day • Min {TimeFormatting.HoursMinutes(target)}"
                    : $"Saturday • Min {TimeFormatting.HoursMinutes(target)}")
                : $"{mode.ShortLabel()} • Min {TimeFormatting.HoursMinutes(target)}";
        }
    }

    public string TodayInDetailsText
    {
        get
        {
            if (TodayRecord is not { } today || today.InDate is not { } inDt) return string.Empty;
            var mode = GetMode(today);
            if (today.IsClampedToCountingFloor(Policy, mode) &&
                today.EffectiveCountingStartDate(Policy, mode) is { } effStart)
            {
                return $"In: {TimeFormatting.TimeOfDay12h(inDt)} (counts {TimeFormatting.TimeOfDay12h(effStart)})";
            }
            return $"In: {TimeFormatting.TimeOfDay12h(inDt)}";
        }
    }

    public string TodayOutOrTargetText
    {
        get
        {
            if (TodayRecord is not { } today) return string.Empty;
            if (today.OutDate is { } outDt) return $"Out: {TimeFormatting.TimeOfDay12h(outDt)}";
            if (today.TargetPunchOutDate(Policy, GetMode(today)) is { } targetOut)
            {
                return $"Min Punch-Out: {TimeFormatting.TimeOfDay12h(targetOut)}";
            }
            return string.Empty;
        }
    }

    public string WidgetBottomLeftText
    {
        get
        {
            if (TodayRecord is not { } today) return string.Empty;
            var mode = GetMode(today);
            if (today.Status.Kind == AttendanceStatusKind.InProgress &&
                today.TargetPunchOutDate(Policy, mode) is { } targetOut)
            {
                return $"Out {TimeFormatting.TimeOfDay12h(targetOut)}";
            }
            if (today.InDate is { } inDt)
            {
                return today.OutDate is { } outDt
                    ? $"In {TimeFormatting.TimeOfDay12h(inDt)} • Out {TimeFormatting.TimeOfDay12h(outDt)}"
                    : $"In {TimeFormatting.TimeOfDay12h(inDt)}";
            }
            return "No campus hours";
        }
    }

    public bool ShowTodayDeltaBox
    {
        get
        {
            if (TodayRecord is not { } today) return false;
            return today.InDate is not null && Policy.TargetSeconds(today.Date, GetMode(today)) > 0;
        }
    }

    public string TodayDeltaHeaderText
    {
        get
        {
            if (!ShowTodayDeltaBox || TodayRecord is not { } today) return string.Empty;
            var delta = today.WorkedDurationSeconds(_now, Policy, GetMode(today)) - Policy.TargetSeconds(today.Date, GetMode(today));
            return delta >= 0 ? "SURPLUS" : "REMAINING";
        }
    }

    public string TodayDeltaValueText
    {
        get
        {
            if (!ShowTodayDeltaBox || TodayRecord is not { } today) return string.Empty;
            var delta = today.WorkedDurationSeconds(_now, Policy, GetMode(today)) - Policy.TargetSeconds(today.Date, GetMode(today));
            return delta >= 0 ? $"+{TimeFormatting.Hms(delta)}" : TimeFormatting.Hms(-delta);
        }
    }

    public string TodayDeltaFooterText
    {
        get
        {
            if (!ShowTodayDeltaBox || TodayRecord is not { } today) return string.Empty;
            var target = Policy.TargetSeconds(today.Date, GetMode(today));
            var delta = today.WorkedDurationSeconds(_now, Policy, GetMode(today)) - target;
            return delta >= 0 ? "Minimum met!" : $"Until {TimeFormatting.HoursMinutes(target)}";
        }
    }

    public Brush TodayDeltaValueBrush
    {
        get
        {
            if (!ShowTodayDeltaBox || TodayRecord is not { } today) return TodayTintBrush;
            var delta = today.WorkedDurationSeconds(_now, Policy, GetMode(today)) - Policy.TargetSeconds(today.Date, GetMode(today));
            return delta >= 0 ? UiPalette.MetGreenBrush : TodayTintBrush;
        }
    }

    public Brush TodayTintBrush => UiPalette.FrozenBrush(TodayTintColor);
    public Brush TodayTintBgBrush => UiPalette.Translucent(TodayTintColor, 26);

    private Color TodayTintColor => TodayRecord is { } today
        ? UiPalette.BadgeColor(today, Policy, GetMode(today), _now)
        : UiPalette.MutedSlate;

    public bool TodayAfterMorningCutoff =>
        TodayRecord is { } today && today.IsAfterMorningCutoff(Policy, GetMode(today));

    public string MorningCutoffPillText => $"After {Policy.MorningCutoffDisplay}";

    public string WinterToggleLabel => WinterTimingsEnabled ? "Winter (+1h)" : "Regular";

    public string WinterTrayLabel => WinterTimingsEnabled
        ? $"Winter +1h ({Policy.MorningStartDisplay}–{Policy.MorningCutoffDisplay})"
        : $"Regular ({Policy.MorningStartDisplay}–{Policy.MorningCutoffDisplay})";

    public string SettingsTimingsCaption => WinterTimingsEnabled
        ? $"NCR Winter +1h active: Morning sign-in {Policy.MorningStartDisplay} – {Policy.MorningCutoffDisplay}, full-day out {Policy.FullDayOutWindowDisplay}, afternoon half-day starts {Policy.AfternoonStartDisplay}."
        : $"Christ NCR campus only. Active timings: Morning sign-in {Policy.MorningStartDisplay} – {Policy.MorningCutoffDisplay}, full-day out {Policy.FullDayOutWindowDisplay}, afternoon half-day starts {Policy.AfternoonStartDisplay}.";

    public string SettingsMorningFloorToggleLabel => $"Enforce morning counting floor ({Policy.MorningStartDisplay})";
    public string SettingsMorningFloorCaption =>
        $"Early punch-ins before {Policy.MorningStartDisplay} begin counting at {Policy.MorningStartDisplay} (afternoon half-day starts at {Policy.AfternoonStartDisplay}).";

    public string WeekdayMinDisplay => TimeFormatting.HoursMinutes(Policy.WeekdayTargetSeconds);
    public string SaturdayMinDisplay => TimeFormatting.HoursMinutes(Policy.SaturdayTargetSeconds);
    public string HalfDayMinDisplay => TimeFormatting.HoursMinutes(Policy.HalfDayTargetSeconds);
    public double WeekdayTargetHours => Policy.WeekdayTargetSeconds / 3600.0;
    public double SaturdayTargetHours => Policy.SaturdayTargetSeconds / 3600.0;
    public string SignInPolicySummary => $"Weekday target: {WeekdayMinDisplay}  •  Saturday target: {SaturdayMinDisplay}";
    public string SignInButtonLabel => IsLoading ? "Connecting to KnowledgePro…" : "Sign In & Sync";
    public string RetryButtonLabel => RetryCountdownSeconds is not null ? "Retry Now" : "Retry";
    public string ChartSubtitle => $"Weekdays require {WeekdayMinDisplay} • Saturdays require {SaturdayMinDisplay}";

    // Overview KPIs
    private MonthStats CurrentStats => MonthStats.Compute(
        _snapshot?.Days ?? [],
        Policy,
        GetMode,
        _now);

    public string KpiTotalWorked => TimeFormatting.HoursMinutes(CurrentStats.TotalWorkedSeconds);
    public string KpiTotalWorkedSub => CurrentStats.AverageDailyWorkedSeconds is { } avg
        ? $"Avg {TimeFormatting.HoursMinutes(avg)} / workday"
        : "No tracked workdays";
    public string KpiTargetBalance => TimeFormatting.SignedHoursMinutes(CurrentStats.NetBalanceSeconds);
    public string KpiTargetBalanceSub =>
        $"Target {TimeFormatting.HoursMinutes(CurrentStats.TotalTargetSeconds)} ({CurrentStats.TargetMetDays}/{CurrentStats.TrackedWorkdays} met)";
    public Brush KpiTargetBalanceBrush => CurrentStats.NetBalanceSeconds >= 0 ? UiPalette.MetGreenBrush : UiPalette.DeficitRedBrush;
    public string MonthNetSummary => $"Month Net: {KpiTargetBalance}";
    public string KpiAttendancePresent => $"{CurrentStats.PresentDays} Present";
    public string KpiAttendanceSub => $"{CurrentStats.AbsentDays} Absent • {CurrentStats.HolidaysAndSundays} Off days";
    public string KpiTypicalIn => CurrentStats.AverageInSecondsFromMidnight is { } inSec
        ? TimeFormatting.TimeOfDay12h(IstTime.StartOfDay(_now).AddSeconds(inSec))
        : "—";
    public string KpiTypicalOutSub
    {
        get
        {
            var outStr = CurrentStats.AverageOutSecondsFromMidnight is { } outSec
                ? TimeFormatting.TimeOfDay12h(IstTime.StartOfDay(_now).AddSeconds(outSec))
                : "—";
            return $"Avg punch-out: {outStr}";
        }
    }

    // Analytics metrics
    private List<AttendanceDay> PunchedDaysAscending => (_snapshot?.Days ?? [])
        .Where(d => d.InDate is not null)
        .OrderBy(d => d.Date)
        .ToList();

    public string AnalyticsWeekdayAvg
    {
        get
        {
            var list = PunchedDaysAscending.Where(d => !Policy.IsSaturday(d.Date) && !Policy.IsSunday(d.Date)).ToList();
            if (list.Count == 0) return "—";
            return TimeFormatting.HoursMinutes(list.Average(d => d.WorkedDurationSeconds(_now, Policy, GetMode(d))));
        }
    }

    public string AnalyticsWeekdayDetail
    {
        get
        {
            int count = PunchedDaysAscending.Count(d => !Policy.IsSaturday(d.Date) && !Policy.IsSunday(d.Date));
            return $"Target {WeekdayMinDisplay} across {count} days";
        }
    }

    public string AnalyticsSaturdayAvg
    {
        get
        {
            var list = PunchedDaysAscending.Where(d => Policy.IsSaturday(d.Date)).ToList();
            if (list.Count == 0) return "—";
            return TimeFormatting.HoursMinutes(list.Average(d => d.WorkedDurationSeconds(_now, Policy, GetMode(d))));
        }
    }

    public string AnalyticsSaturdayDetail
    {
        get
        {
            var sats = PunchedDaysAscending.Where(d => Policy.IsSaturday(d.Date)).ToList();
            int fullDayCount = sats.Count(d => GetMode(d) == DayScheduleMode.FullDay);
            return fullDayCount > 0
                ? $"{sats.Count} Saturdays ({fullDayCount} Full Day)"
                : $"Target {SaturdayMinDisplay} across {sats.Count} Saturdays";
        }
    }

    public string AnalyticsLongestDay
    {
        get
        {
            var longest = PunchedDaysAscending.MaxBy(d => d.WorkedDurationSeconds(_now, Policy, GetMode(d)));
            return longest is null ? "—" : TimeFormatting.HoursMinutes(longest.WorkedDurationSeconds(_now, Policy, GetMode(longest)));
        }
    }

    public string AnalyticsLongestDetail
    {
        get
        {
            var longest = PunchedDaysAscending.MaxBy(d => d.WorkedDurationSeconds(_now, Policy, GetMode(d)));
            return longest is null ? "No records" : TimeFormatting.ShortDate(longest.Date);
        }
    }

    public string AnalyticsEarliestIn
    {
        get
        {
            var earliest = PunchedDaysAscending
                .Where(d => d.InDate is not null)
                .OrderBy(d => (IstTime.ToIst(d.InDate!.Value) - IstTime.StartOfDay(d.InDate.Value)).TotalSeconds)
                .FirstOrDefault();
            return earliest?.InDate is { } dt ? TimeFormatting.TimeOfDay12h(dt) : "—";
        }
    }

    public string AnalyticsEarliestDetail
    {
        get
        {
            var earliest = PunchedDaysAscending
                .Where(d => d.InDate is not null)
                .OrderBy(d => (IstTime.ToIst(d.InDate!.Value) - IstTime.StartOfDay(d.InDate.Value)).TotalSeconds)
                .FirstOrDefault();
            return earliest is null ? "No records" : TimeFormatting.ShortDate(earliest.Date);
        }
    }

    // Log filters
    public AttendanceLogFilter LogFilter
    {
        get => _logFilter;
        set
        {
            if (SetField(ref _logFilter, value)) RebuildDayCollections();
        }
    }

    public string LogSearchText
    {
        get => _logSearchText;
        set
        {
            if (SetField(ref _logSearchText, value)) RebuildDayCollections();
        }
    }

    // Pay Period properties
    public string PayPeriodTitle => _selectedPeriod.DisplayTitle;
    public bool IsCurrentPayPeriod => _selectedPeriod == PayPeriodIdentifier.Current(_now, PayCycleStartDay);
    public string PayCyclePillText => $"Cycle: {_selectedPeriod.CycleRangeDisplay} • Target {(int)_payConfig.TargetPercentage}%";

    public int PayCycleStartDay
    {
        get => PayPeriodIdentifier.SanitizeStartDay(_payConfig.CycleStartDay);
        set => SetPayCycleStartDay(value);
    }

    public IReadOnlyList<int> PayCycleDayOptions { get; } = Enumerable.Range(1, 28).ToArray();
    public string PayCycleRangeDisplay => PayPeriodIdentifier.FormatCycleRange(PayCycleStartDay);
    public string PayCycleSettingsSummary => $"Active cycle: {PayCycleRangeDisplay} ({PayPeriodTitle}). Changes update Pay Period and Widgets immediately.";
    public bool ThreeHalfDaysEqualOneFull
    {
        get => _payConfig.ThreeHalfDaysEqualOneFull;
        set
        {
            if (_payConfig.ThreeHalfDaysEqualOneFull == value) return;
            _payConfig.ThreeHalfDaysEqualOneFull = value;
            SavePayConfigAndRecompute();
            OnPropertyChanged(nameof(ThreeHalfDaysEqualOneFull));
        }
    }
    public bool IsCycle28 => PayCycleStartDay == 28;
    public bool IsCycle21 => PayCycleStartDay == 21;
    public bool IsCycle1 => PayCycleStartDay == 1;
    public string PaySyncedText => _payLastSyncedAt is { } ts ? $"Synced {TimeFormatting.TimeOfDay12h(ts)}" : string.Empty;
    public bool IsPaySyncing { get => _isPaySyncing; private set => SetField(ref _isPaySyncing, value); }
    public string? PayErrorMessage
    {
        get => _payErrorMessage;
        private set
        {
            if (SetField(ref _payErrorMessage, value))
            {
                OnPropertyChanged(nameof(HasPayError));
                OnPropertyChanged(nameof(ShowPayConnectEsproAction));
            }
        }
    }
    public bool HasPayError => !string.IsNullOrWhiteSpace(PayErrorMessage);
    public bool PayUsingFallback { get => _payUsingFallback; private set => SetField(ref _payUsingFallback, value); }
    public string? PayFallbackStatusMessage { get => _payFallbackStatusMessage; private set => SetField(ref _payFallbackStatusMessage, value); }
    public bool PayEsproNeedsReauth { get => _payEsproNeedsReauth; private set { if (SetField(ref _payEsproNeedsReauth, value)) OnPropertyChanged(nameof(ShowPayConnectEsproAction)); } }
    public bool ShowPayConnectEsproAction =>
        !HasEsproBackupSession ||
        PayEsproNeedsReauth ||
        (!string.IsNullOrEmpty(PayErrorMessage) && PayErrorMessage.Contains("ESPro", StringComparison.OrdinalIgnoreCase));
    public bool PayIsSingleSessionConflict => PayErrorMessage?.Contains("another active session", StringComparison.OrdinalIgnoreCase) == true;
    public string PayRetrySubtext => _payNextRetryAt is { } at
        ? $"Retrying automatically in {Math.Max(0, (int)Math.Ceiling((at - _now).TotalSeconds))}s…"
        : string.Empty;

    public int SimFullLeaves
    {
        get => _simFullLeaves;
        set { if (SetField(ref _simFullLeaves, Math.Clamp(value, 0, 25))) NotifyPayPeriodComputed(); }
    }

    public int SimHalfLeaves
    {
        get => _simHalfLeaves;
        set { if (SetField(ref _simHalfLeaves, Math.Clamp(value, 0, 25))) NotifyPayPeriodComputed(); }
    }

    public bool ShowResetSim => _simFullLeaves > 0 || _simHalfLeaves > 0 || _payConfig.PlannedOverrides.Count > 0;

    public PayPeriodDayFilter PayDayFilter
    {
        get => _payDayFilter;
        set { if (SetField(ref _payDayFilter, value)) RebuildPayPeriodLists(); }
    }

    public bool ShowAllCatalogHolidays
    {
        get => _showAllCatalogHolidays;
        set { if (SetField(ref _showAllCatalogHolidays, value)) RebuildPayPeriodLists(); }
    }

    public DateTime NewHolidayDate
    {
        get => _newHolidayDate;
        set => SetField(ref _newHolidayDate, value);
    }

    public string NewHolidayName
    {
        get => _newHolidayName;
        set => SetField(ref _newHolidayName, value);
    }

    private double ExtraSimWeight => _simFullLeaves * 1.0 + _simHalfLeaves * (_payConfig.ThreeHalfDaysEqualOneFull ? (1.0 / 3.0) : 0.5);
    private double? ProjectedAfterSimPct => _payEvaluation.TotalScheduledWeight > 0
        ? (Math.Max(0, _payEvaluation.ProjectedEarnedWeight - ExtraSimWeight) / _payEvaluation.TotalScheduledWeight) * 100.0
        : null;
    private double RemainingAfterSim => _payEvaluation.RemainingLeaveBudgetWeight - _payEvaluation.PlannedFutureLeaveWeight - ExtraSimWeight;
    private bool PayIsSafeAfterSim => (ProjectedAfterSimPct ?? 100.0) + 1e-6 >= _payConfig.TargetPercentage;

    public double PayRingProgress =>
        (_payEvaluation.CurrentPercentage ?? ProjectedAfterSimPct ?? 100.0) / 100.0;

    public Brush PayRingBrush => PayIsSafeAfterSim ? UiPalette.MetGreenBrush : UiPalette.DeficitRedBrush;
    public Brush PayRingBgBrush => UiPalette.Translucent(PayIsSafeAfterSim ? UiPalette.MetGreen : UiPalette.DeficitRed, 24);
    public string PayCurrentPctText => _payEvaluation.CurrentPercentage is { } p ? $"{p:0.0}%" : "—";
    public string WidgetCyclePctText => _payEvaluation.CurrentPercentage is { } p ? $"{p:0.0}%" : "—";
    public Brush WidgetCyclePctBrush => _payEvaluation.CurrentPercentage is { } p
        ? (p + 1e-6 >= _payConfig.TargetPercentage ? UiPalette.MetGreenBrush : UiPalette.DeficitRedBrush)
        : UiPalette.MutedSlateBrush;
    public Brush WidgetCyclePctBgBrush => _payEvaluation.CurrentPercentage is { } p
        ? UiPalette.Translucent(p + 1e-6 >= _payConfig.TargetPercentage ? UiPalette.MetGreen : UiPalette.DeficitRed, 36)
        : UiPalette.Translucent(UiPalette.MutedSlate, 30);
    public string WidgetLeaveBudgetText => _payEvaluation.RemainingLeaveBudgetWeight >= 0
        ? $"{_payEvaluation.RemainingLeaveBudgetWeight:0.0}d leave left"
        : $"Over by {Math.Abs(_payEvaluation.RemainingLeaveBudgetWeight):0.0}d";
    public Brush WidgetLeaveBudgetBrush => _payEvaluation.RemainingLeaveBudgetWeight >= 0
        ? Brushes.White
        : UiPalette.DeficitRedBrush;

    public string PayStandingBadgeText => PayIsSafeAfterSim
        ? $"On Track (≥{(int)_payConfig.TargetPercentage}%)"
        : $"Below {(int)_payConfig.TargetPercentage}% Risk";
    public string PayProjectedText => ProjectedAfterSimPct is { } p
        ? $"Projected End-of-Period: {p:0.0}%"
        : "Projected End-of-Period: —";
    public string PayEarnedSubtitle =>
        $"Earned so far: {FormatWeight(_payEvaluation.EarnedSoFarWeight)} / {FormatWeight(_payEvaluation.ElapsedScheduledWeight)} weighted days";
    public string PayTotalWeightCaption =>
        $"Total period work weight: {FormatWeight(_payEvaluation.TotalScheduledWeight)} days (Weekdays = 1.0, Sat = 0.5)";

    public string PayBufferHeadline => RemainingAfterSim >= 0
        ? $"Leave buffer remaining: {FormatWeight(Math.Max(0, RemainingAfterSim))} weighted days"
        : $"Deficit: {FormatWeight(-RemainingAfterSim)} weighted days short of {(int)_payConfig.TargetPercentage}%";

    public string PayBufferDetail
    {
        get
        {
            if (RemainingAfterSim >= 0)
            {
                var eff = Math.Max(0, RemainingAfterSim);
                int fullDays = (int)Math.Floor(eff + 1e-9);
                int halfDays = (int)Math.Floor((eff / 0.5) + 1e-9);
                return $"You can take up to {fullDays} full weekday(s) or {halfDays} half-day(s) / Saturdays and still stay ≥ {(int)_payConfig.TargetPercentage}%.";
            }
            return $"With current absences/planned leaves, projected attendance drops below {(int)_payConfig.TargetPercentage}%. Reduce planned leaves or check holiday exclusions.";
        }
    }

    public string PayBaseAllowanceCaption => (_payEvaluation.PlannedFutureLeaveWeight > 0 || ExtraSimWeight > 0)
        ? $"Base allowance before planned/sim leaves: {FormatWeight(_payEvaluation.RemainingLeaveBudgetWeight)} days"
        : string.Empty;

    public string PayKpiEarnedValue => $"{FormatWeight(_payEvaluation.EarnedSoFarWeight)} / {FormatWeight(_payEvaluation.ElapsedScheduledWeight)}";
    public string PayKpiEarnedDetail => _payEvaluation.CurrentPercentage is { } p ? $"{p:0.0}% current" : "Period hasn't started";
    public string PayKpiRequiredTitle => $"Required for {(int)_payConfig.TargetPercentage}%";
    public string PayKpiRequiredValue => $"{FormatWeight(_payEvaluation.RequiredTotalEarnedWeight)} days";
    public string PayKpiRequiredDetail => $"Out of {FormatWeight(_payEvaluation.TotalScheduledWeight)} scheduled";
    public string PayKpiAbsencesValue => $"{FormatWeight(_payEvaluation.AbsenceUsedSoFarWeight)} days";
    public string PayKpiAbsencesDetail => $"Max allowed: {FormatWeight(_payEvaluation.MaxTotalAbsenceWeight)} days";
    public Brush PayKpiAbsencesBrush => _payEvaluation.AbsenceUsedSoFarWeight <= _payEvaluation.MaxTotalAbsenceWeight
        ? UiPalette.ActiveAmberBrush
        : UiPalette.DeficitRedBrush;
    public string PayKpiExcludedValue =>
        $"{_payEvaluation.ExcludedSundays + _payEvaluation.ExcludedHolidays + _payEvaluation.ExcludedThirdSaturdays} days";
    public string PayKpiExcludedDetail =>
        $"{_payEvaluation.ExcludedSundays} Sun • {_payEvaluation.ExcludedHolidays} Hol • {_payEvaluation.ExcludedThirdSaturdays} 3rd Sat";

    // Updates / About
    public string InstalledVersionDisplay => AppMetadata.VersionDisplayString;
    public bool IsCheckingUpdates { get => _isCheckingUpdates; private set => SetField(ref _isCheckingUpdates, value); }
    public GitHubReleaseInfo? LatestRelease
    {
        get => _latestRelease;
        private set
        {
            if (SetField(ref _latestRelease, value))
            {
                OnPropertyChanged(nameof(LatestReleaseTag));
                OnPropertyChanged(nameof(LatestReleaseNotes));
                OnPropertyChanged(nameof(HasReleaseNotes));
                OnPropertyChanged(nameof(WindowsDownloadUrl));
                OnPropertyChanged(nameof(HasWindowsDownload));
            }
        }
    }
    public bool HasUpdateAvailable { get => _hasUpdateAvailable; private set { if (SetField(ref _hasUpdateAvailable, value)) { OnPropertyChanged(nameof(LatestReleaseStatusText)); OnPropertyChanged(nameof(LatestReleaseStatusBrush)); OnPropertyChanged(nameof(HasWindowsDownload)); } } }
    public string? UpdateErrorMessage { get => _updateErrorMessage; private set => SetField(ref _updateErrorMessage, value); }
    public string LatestReleaseTag => _latestRelease?.TagName ?? string.Empty;
    public string LatestReleaseNotes => _latestRelease?.Body.Trim() ?? string.Empty;
    public bool HasReleaseNotes => !string.IsNullOrWhiteSpace(_latestRelease?.Body);
    public string? WindowsDownloadUrl => _latestRelease?.WindowsDownloadUrl;
    public bool HasWindowsDownload => HasUpdateAvailable && !string.IsNullOrWhiteSpace(WindowsDownloadUrl);
    public string LatestReleaseStatusText => HasUpdateAvailable ? "• Update Available" : "• Up to date";
    public Brush LatestReleaseStatusBrush => HasUpdateAvailable ? UiPalette.ActiveAmberBrush : UiPalette.MetGreenBrush;

    private EmployeeProfile? CurrentMonthOrSelectedProfile() =>
        _currentMonthSnapshot?.Profile ?? _snapshot?.Profile;

    private void Bootstrap()
    {
        var creds = _secretStore.LoadCredentials();
        if (creds is not null)
        {
            _hasSavedCredentials = true;
            _savedUsername = creds.Username;
        }

        var espro = _secretStore.LoadEsproSession();
        if (espro is not null)
        {
            _hasEsproBackupSession = true;
            _esproUsername = string.IsNullOrEmpty(espro.LoginId) ? espro.UserName : espro.LoginId;
        }

        var cachedCurrent = _dataStore.LoadMonthSnapshot(_now.Year, _now.Month);
        if (cachedCurrent is not null)
        {
            _currentMonthSnapshot = cachedCurrent;
            _snapshot = cachedCurrent;
            _isUsingFallbackData = cachedCurrent.Source == AttendanceDataSource.EsproFallback;
        }

        AbsorbCachedPayPeriodMonths();
        RebuildDayCollections();
        UpdateTrayVisuals();
        _tickTimer.Start();

        if (HasSavedCredentials)
        {
            RestartAutoRefreshTimer();
            _ = RefreshAllAsync();
        }
    }

    public void InitializeWidget() => _widgetController.Attach(this, _dataStore, _settings);

    private void OnTick()
    {
        _now = IstTime.Now;
        OnPropertyChanged(nameof(TodayTimerText));
        OnPropertyChanged(nameof(WidgetTimerText));
        OnPropertyChanged(nameof(TodayProgress));
        OnPropertyChanged(nameof(TodayProgressPercentText));
        OnPropertyChanged(nameof(TodayDeltaHeaderText));
        OnPropertyChanged(nameof(TodayDeltaValueText));
        OnPropertyChanged(nameof(TodayDeltaFooterText));
        OnPropertyChanged(nameof(TodayDeltaValueBrush));
        OnPropertyChanged(nameof(TodayTintBrush));
        OnPropertyChanged(nameof(TodayTintBgBrush));
        OnPropertyChanged(nameof(RetryCountdownSeconds));
        OnPropertyChanged(nameof(RetryBannerSubtext));
        OnPropertyChanged(nameof(PayRetrySubtext));

        if (NotificationsEnabled && TodayRecord is { } today)
        {
            var last = _settings.LastNotifiedDateString;
            if (_notificationService.NotifyTargetReachedIfNeeded(today, Policy, GetMode(today), _now, ref last))
            {
                _settings.LastNotifiedDateString = last;
                _dataStore.SaveSettings(_settings);
            }
        }

        UpdateTrayVisuals();
    }

    private void OnNetworkAvailabilityChanged(object? sender, NetworkAvailabilityEventArgs e)
    {
        var previous = _wasNetworkAvailable;
        _wasNetworkAvailable = e.IsAvailable;
        if (e.IsAvailable && previous == false && HasSavedCredentials && !_authBlocked &&
            (_nextRetryAt is not null || !string.IsNullOrEmpty(ErrorMessage)))
        {
            System.Windows.Application.Current?.Dispatcher.BeginInvoke(async () =>
            {
                await Task.Delay(1000);
                await RefreshAllAsync();
            });
        }
    }

    public async Task<bool> SignInAsync(string username, string password)
    {
        var trimmed = username.Trim();
        if (string.IsNullOrEmpty(trimmed) || string.IsNullOrEmpty(password))
        {
            ErrorMessage = "Please enter both your KnowledgePro username and password.";
            return false;
        }

        IsLoading = true;
        ErrorMessage = null;
        IsSingleSessionConflict = false;
        _authBlocked = false;

        var creds = new PortalCredentials(trimmed, password);
        try
        {
            var bundle = await _kpClient.FetchSyncBundleAsync(
                _selectedYear,
                _selectedMonthIndex,
                creds,
                ReleaseSessionAfterSync);

            _secretStore.SaveCredentials(creds);
            _savedUsername = trimmed;
            OnPropertyChanged(nameof(SavedUsername));
            HasSavedCredentials = true;

            _snapshot = bundle.Selected;
            _currentMonthSnapshot = bundle.Current;
            _dataStore.SaveMonthSnapshot(bundle.Selected);
            _dataStore.SaveMonthSnapshot(bundle.Current);
            IsUsingFallbackData = false;
            FallbackStatusMessage = null;

            AbsorbCachedPayPeriodMonths();
            RebuildDayCollections();
            RestartAutoRefreshTimer();
            IsLoading = false;
            return true;
        }
        catch (KnowledgeProException ex)
        {
            _authBlocked = ex.IsAuthBlocker;
            IsSingleSessionConflict = ex.Kind == KnowledgeProErrorKind.AlreadyLoggedInElsewhere;
            ErrorMessage = ex.Message;
            IsLoading = false;
            return false;
        }
        catch (Exception ex)
        {
            ErrorMessage = ex.Message;
            IsLoading = false;
            return false;
        }
    }

    public async Task SignOutAsync()
    {
        _refreshTimer?.Stop();
        CancelRetry(ref _retryCts, ref _nextRetryAt, ref _autoRetryAttempt);
        CancelRetry(ref _payRetryCts, ref _payNextRetryAt, ref _payRetryAttempt);
        _authBlocked = false;
        IsSingleSessionConflict = false;

        await _kpClient.LogoutFromServerAsync();
        _secretStore.ClearAll();
        _dataStore.ClearAllCaches();
        _payPeriodRecordsByDate.Clear();

        _snapshot = null;
        _currentMonthSnapshot = null;
        SavedUsername = string.Empty;
        HasSavedCredentials = false;
        HasEsproBackupSession = false;
        EsproUsername = string.Empty;
        EsproNeedsReauth = false;
        IsUsingFallbackData = false;
        FallbackStatusMessage = null;
        ErrorMessage = null;
        RecomputePayEvaluation();
        RebuildDayCollections();
        UpdateTrayVisuals();
    }

    public async Task ReleasePortalSessionAsync() => await _kpClient.LogoutFromServerAsync();

    public void PrepareForQuitSynchronously()
    {
        if (_disposed) return;
        _tickTimer.Stop();
        _refreshTimer?.Stop();
        _retryCts?.Cancel();
        _payRetryCts?.Cancel();
        _kpClient.LogoutSynchronouslyOnQuit();
    }

    public async Task SaveEsproSessionAsync(EsproSession session)
    {
        _secretStore.SaveEsproSession(session);
        HasEsproBackupSession = true;
        EsproUsername = string.IsNullOrEmpty(session.LoginId) ? session.UserName : session.LoginId;
        EsproNeedsReauth = false;
        PayEsproNeedsReauth = false;
        if (IsUsingFallbackData || !string.IsNullOrEmpty(ErrorMessage) || _snapshot is null)
        {
            await RefreshAllAsync();
        }
    }

    public void ClearEsproSession()
    {
        _secretStore.ClearEsproSession();
        HasEsproBackupSession = false;
        EsproUsername = string.Empty;
        EsproNeedsReauth = false;
        PayEsproNeedsReauth = false;
        if (IsUsingFallbackData) FallbackStatusMessage = null;
    }

    public async Task RefreshAllAsync()
    {
        var creds = _secretStore.LoadCredentials();
        if (creds is null)
        {
            HasSavedCredentials = false;
            return;
        }
        if (IsLoading) return;

        CancelRetry(ref _retryCts, ref _nextRetryAt, resetAttempt: false);
        IsLoading = true;
        ErrorMessage = null;
        IsSingleSessionConflict = false;
        _authBlocked = false;

        await SyncBundleAsync(_selectedYear, _selectedMonthIndex, creds);
        IsLoading = false;
    }

    public async Task SelectMonthAsync(int year, int monthIndex)
    {
        _selectedYear = year;
        _selectedMonthIndex = monthIndex;
        OnPropertyChanged(nameof(SelectedMonthTitle));
        OnPropertyChanged(nameof(CurrentSectionTitle));
        OnPropertyChanged(nameof(IsViewingCurrentMonth));

        if (_dataStore.LoadMonthSnapshot(year, monthIndex) is { } cached)
        {
            _snapshot = cached;
            RebuildDayCollections();
        }

        var creds = _secretStore.LoadCredentials();
        if (creds is null) return;

        CancelRetry(ref _retryCts, ref _nextRetryAt, resetAttempt: false);
        IsLoading = true;
        ErrorMessage = null;
        IsSingleSessionConflict = false;
        await SyncBundleAsync(year, monthIndex, creds);
        IsLoading = false;
    }

    public async Task StepMonthAsync(int delta)
    {
        var dt = new DateTime(_selectedYear, _selectedMonthIndex, 1).AddMonths(delta);
        await SelectMonthAsync(dt.Year, dt.Month);
    }

    public async Task JumpToCurrentMonthAsync()
    {
        var now = IstTime.Now;
        await SelectMonthAsync(now.Year, now.Month);
    }

    private async Task SyncBundleAsync(int year, int monthIndex, PortalCredentials creds)
    {
        try
        {
            var bundle = await _kpClient.FetchSyncBundleAsync(year, monthIndex, creds, ReleaseSessionAfterSync);
            _snapshot = bundle.Selected;
            _currentMonthSnapshot = bundle.Current;
            _dataStore.SaveMonthSnapshot(bundle.Selected);
            _dataStore.SaveMonthSnapshot(bundle.Current);

            IsUsingFallbackData = false;
            FallbackStatusMessage = null;
            IsSingleSessionConflict = false;
            _authBlocked = false;
            _autoRetryAttempt = 0;
            _nextRetryAt = null;
            ErrorMessage = null;

            AbsorbCachedPayPeriodMonths();
            RebuildDayCollections();
            UpdateTrayVisuals();
        }
        catch (KnowledgeProException ex)
        {
            _authBlocked = ex.IsAuthBlocker;
            IsSingleSessionConflict = ex.Kind == KnowledgeProErrorKind.AlreadyLoggedInElsewhere;
            await HandlePrimaryFailureAsync(ex.Message, ex.IsRetryableNetworkError, year, monthIndex);
        }
        catch (Exception ex)
        {
            _authBlocked = false;
            IsSingleSessionConflict = false;
            await HandlePrimaryFailureAsync(ex.Message, true, year, monthIndex);
        }
    }

    private async Task HandlePrimaryFailureAsync(string kpReason, bool kpRetryable, int year, int monthIndex)
    {
        if (EsproFallbackEnabled && _secretStore.LoadEsproSession() is { } esproSession)
        {
            try
            {
                var bundle = await _esproClient.FetchSyncBundleAsync(
                    year,
                    monthIndex,
                    esproSession,
                    CurrentMonthOrSelectedProfile(),
                    _now);

                if (bundle.UpdatedSession != esproSession)
                {
                    _secretStore.SaveEsproSession(bundle.UpdatedSession);
                    EsproUsername = string.IsNullOrEmpty(bundle.UpdatedSession.LoginId)
                        ? bundle.UpdatedSession.UserName
                        : bundle.UpdatedSession.LoginId;
                }

                _snapshot = bundle.Selected;
                _currentMonthSnapshot = bundle.Current;
                _dataStore.SaveMonthSnapshot(bundle.Selected);
                _dataStore.SaveMonthSnapshot(bundle.Current);
                IsUsingFallbackData = true;
                EsproNeedsReauth = false;
                FallbackStatusMessage = $"Showing ESPro backup ({kpReason}). KnowledgePro remains primary and will retake control when available.";
                ErrorMessage = null;

                AbsorbCachedPayPeriodMonths();
                RebuildDayCollections();
                UpdateTrayVisuals();

                if (kpRetryable) ScheduleAutoRetry();
                else CancelRetry(ref _retryCts, ref _nextRetryAt, ref _autoRetryAttempt);
                return;
            }
            catch (EsproException esproEx)
            {
                if (esproEx.Kind == EsproErrorKind.SessionExpired) EsproNeedsReauth = true;
                IsUsingFallbackData = _snapshot?.Source == AttendanceDataSource.EsproFallback;
                ErrorMessage = $"{kpReason} (ESPro backup unavailable: {esproEx.Message})";
            }
            catch (Exception ex)
            {
                IsUsingFallbackData = _snapshot?.Source == AttendanceDataSource.EsproFallback;
                ErrorMessage = $"{kpReason} (ESPro backup unavailable: {ex.Message})";
            }
        }
        else
        {
            IsUsingFallbackData = _snapshot?.Source == AttendanceDataSource.EsproFallback;
            ErrorMessage = kpReason;
        }

        if (kpRetryable) ScheduleAutoRetry();
        else CancelRetry(ref _retryCts, ref _nextRetryAt, ref _autoRetryAttempt);
    }

    private void ScheduleAutoRetry()
    {
        if (!HasSavedCredentials || _authBlocked) return;
        _retryCts?.Cancel();
        _retryCts?.Dispose();
        _retryCts = new CancellationTokenSource();
        var token = _retryCts.Token;

        int delay = RetryDelaysSeconds[Math.Min(_autoRetryAttempt, RetryDelaysSeconds.Length - 1)];
        _autoRetryAttempt++;
        _nextRetryAt = _now.AddSeconds(delay);
        OnPropertyChanged(nameof(RetryCountdownSeconds));
        OnPropertyChanged(nameof(RetryBannerSubtext));

        _ = Task.Run(async () =>
        {
            try
            {
                await Task.Delay(TimeSpan.FromSeconds(delay), token);
                if (token.IsCancellationRequested) return;
                await System.Windows.Application.Current.Dispatcher.InvokeAsync(async () =>
                {
                    if (_authBlocked || !HasSavedCredentials) return;
                    _nextRetryAt = null;
                    await RefreshAllAsync();
                });
            }
            catch (OperationCanceledException)
            {
            }
        }, token);
    }

    private void RestartAutoRefreshTimer()
    {
        _refreshTimer?.Stop();
        _refreshTimer = null;
        if (!HasSavedCredentials || AutoRefreshMinutes <= 0) return;

        _refreshTimer = new DispatcherTimer
        {
            Interval = TimeSpan.FromMinutes(Math.Max(1, AutoRefreshMinutes))
        };
        _refreshTimer.Tick += async (_, _) =>
        {
            if (!_authBlocked)
            {
                await RefreshAllAsync();
            }
        };
        _refreshTimer.Start();
    }

    public DayScheduleMode GetMode(AttendanceDay day) =>
        Policy.ResolvedMode(_settings.DayModeOverrides.GetValueOrDefault(day.DateString, DayScheduleMode.Standard), day.Date);

    public void SetMode(DayScheduleMode mode, AttendanceDay day)
    {
        var resolved = Policy.ResolvedMode(mode, day.Date);
        if (resolved == DayScheduleMode.Standard)
        {
            _settings.DayModeOverrides.Remove(day.DateString);
        }
        else
        {
            _settings.DayModeOverrides[day.DateString] = resolved;
        }
        if (!day.MeetsTarget(Policy, resolved, _now) && _settings.LastNotifiedDateString == day.DateString)
        {
            _settings.LastNotifiedDateString = null;
        }
        SaveSettingsAndRefresh();
    }

    public void ResetPolicyDefaults()
    {
        var def = SchedulePolicy.Default;
        _settings.WeekdayTargetSeconds = def.WeekdayTargetSeconds;
        _settings.SaturdayTargetSeconds = def.SaturdayTargetSeconds;
        _settings.HalfDayTargetSeconds = def.HalfDayTargetSeconds;
        _settings.EnforceMorningStartFloor = def.EnforceMorningStartFloor;
        _settings.WinterTimingsEnabled = def.WinterTimingsEnabled;
        _settings.MorningStartMinutesFromMidnight = def.MorningStartMinutesFromMidnight;
        _settings.MorningCutoffMinutesFromMidnight = def.MorningCutoffMinutesFromMidnight;
        _settings.AfternoonStartMinutesFromMidnight = def.AfternoonStartMinutesFromMidnight;
        SaveSettingsAndRefresh();
    }

    public void ResetWidgetPosition() => _widgetController.ResetPosition(_settings);

    public string ExportSelectedMonthCsv() =>
        CsvExporter.ExportMonth(_snapshot?.Days ?? [], Policy, GetMode, _now);

    public string DefaultCsvFilename => $"kp-attendance-{_selectedYear:0000}-{_selectedMonthIndex:00}.csv";

    // Pay Period methods
    private Dictionary<string, HolidayEntry> BuildHolidayDictionary() =>
        _payConfig.Holidays.ToDictionary(h => h.DateString, StringComparer.Ordinal);

    private void AbsorbCachedPayPeriodMonths()
    {
        var (sy, sm) = _selectedPeriod.StartYearMonth;
        var sSnap = _dataStore.LoadMonthSnapshot(sy, sm);
        var eSnap = _dataStore.LoadMonthSnapshot(_selectedPeriod.EndYear, _selectedPeriod.EndMonth);
        foreach (var snap in new[] { sSnap, eSnap })
        {
            if (snap is null) continue;
            foreach (var d in snap.Days)
            {
                _payPeriodRecordsByDate[d.DateString] = d;
            }
        }
        RecomputePayEvaluation();
    }

    private async Task EnsurePayPeriodLoadedAsync()
    {
        var (sy, sm) = _selectedPeriod.StartYearMonth;
        bool hasBoth = _dataStore.LoadMonthSnapshot(sy, sm) is not null &&
                       _dataStore.LoadMonthSnapshot(_selectedPeriod.EndYear, _selectedPeriod.EndMonth) is not null;
        if (!hasBoth && HasSavedCredentials)
        {
            await SyncPayPeriodAsync();
        }
    }

    public void StepPayPeriod(int delta)
    {
        _selectedPeriod = _selectedPeriod.Stepped(delta);
        ClampNewHolidayDateToPeriod();
        AbsorbCachedPayPeriodMonths();
    }

    public void JumpToCurrentPayPeriod()
    {
        _selectedPeriod = PayPeriodIdentifier.Current(_now, PayCycleStartDay);
        ClampNewHolidayDateToPeriod();
        AbsorbCachedPayPeriodMonths();
    }

    public void SetPayCycleStartDay(int day)
    {
        int safeDay = PayPeriodIdentifier.SanitizeStartDay(day);
        if (_payConfig.CycleStartDay == safeDay) return;
        _payConfig.CycleStartDay = safeDay;
        _selectedPeriod = PayPeriodIdentifier.Current(_now, safeDay);
        _dataStore.SavePayPeriodConfig(_payConfig);
        ClampNewHolidayDateToPeriod();
        AbsorbCachedPayPeriodMonths();
        OnPropertyChanged(nameof(PayCycleStartDay));
        OnPropertyChanged(nameof(PayCycleRangeDisplay));
        OnPropertyChanged(nameof(PayCycleSettingsSummary));
        OnPropertyChanged(nameof(IsCycle28));
        OnPropertyChanged(nameof(IsCycle21));
        OnPropertyChanged(nameof(IsCycle1));
    }

    private void ClampNewHolidayDateToPeriod()
    {
        var start = _selectedPeriod.StartDate.Date;
        var end = _selectedPeriod.EndDate.Date;
        var current = IstTime.Now.Date;
        if (current < start) NewHolidayDate = start;
        else if (current > end) NewHolidayDate = end;
        else NewHolidayDate = current;
    }

    public async Task SyncPayPeriodAsync()
    {
        var creds = _secretStore.LoadCredentials();
        if (creds is null)
        {
            PayErrorMessage = "Sign in first to sync KnowledgePro records.";
            return;
        }
        if (IsPaySyncing) return;

        CancelRetry(ref _payRetryCts, ref _payNextRetryAt, resetAttempt: false);
        IsPaySyncing = true;
        PayErrorMessage = null;

        var (sy, sm) = _selectedPeriod.StartYearMonth;
        int ey = _selectedPeriod.EndYear;
        int em = _selectedPeriod.EndMonth;

        try
        {
            var snaps = await _kpClient.FetchPayPeriodMonthsAsync(sy, sm, ey, em, creds, ReleaseSessionAfterSync);
            foreach (var s in snaps)
            {
                _dataStore.SaveMonthSnapshot(s);
                foreach (var d in s.Days)
                {
                    _payPeriodRecordsByDate[d.DateString] = d;
                }
            }

            _payLastSyncedAt = IstTime.Now;
            _payRetryAttempt = 0;
            _payNextRetryAt = null;
            PayUsingFallback = false;
            PayFallbackStatusMessage = null;
            PayErrorMessage = null;
            RecomputePayEvaluation();
        }
        catch (KnowledgeProException ex)
        {
            await HandlePayFailureAsync(ex.Message, ex.IsRetryableNetworkError);
        }
        catch (Exception ex)
        {
            await HandlePayFailureAsync(ex.Message, true);
        }

        IsPaySyncing = false;
        OnPropertyChanged(nameof(PaySyncedText));
    }

    private async Task HandlePayFailureAsync(string kpReason, bool kpRetryable)
    {
        if (EsproFallbackEnabled && _secretStore.LoadEsproSession() is { } esproSession)
        {
            try
            {
                var res = await _esproClient.FetchRecentWindowSnapshotsAsync(
                    esproSession,
                    CurrentMonthOrSelectedProfile(),
                    _now);

                if (res.UpdatedSession != esproSession)
                {
                    _secretStore.SaveEsproSession(res.UpdatedSession);
                }
                foreach (var s in res.Snapshots)
                {
                    _dataStore.SaveMonthSnapshot(s);
                    foreach (var d in s.Days) _payPeriodRecordsByDate[d.DateString] = d;
                }

                _payLastSyncedAt = IstTime.Now;
                PayUsingFallback = true;
                PayEsproNeedsReauth = false;
                PayFallbackStatusMessage = $"Pay period updated from ESPro backup ({kpReason}).";
                PayErrorMessage = null;
                RecomputePayEvaluation();

                if (kpRetryable) SchedulePayRetry();
                return;
            }
            catch (EsproException esproEx)
            {
                if (esproEx.Kind == EsproErrorKind.SessionExpired) PayEsproNeedsReauth = true;
                PayErrorMessage = $"{kpReason} (ESPro backup unavailable: {esproEx.Message})";
            }
            catch (Exception ex)
            {
                PayErrorMessage = $"{kpReason} (ESPro backup unavailable: {ex.Message})";
            }
        }
        else
        {
            PayErrorMessage = kpReason;
        }

        if (kpRetryable) SchedulePayRetry();
    }

    private void SchedulePayRetry()
    {
        _payRetryCts?.Cancel();
        _payRetryCts?.Dispose();
        _payRetryCts = new CancellationTokenSource();
        var token = _payRetryCts.Token;

        int delay = RetryDelaysSeconds[Math.Min(_payRetryAttempt, RetryDelaysSeconds.Length - 1)];
        _payRetryAttempt++;
        _payNextRetryAt = _now.AddSeconds(delay);
        OnPropertyChanged(nameof(PayRetrySubtext));

        _ = Task.Run(async () =>
        {
            try
            {
                await Task.Delay(TimeSpan.FromSeconds(delay), token);
                if (token.IsCancellationRequested) return;
                await System.Windows.Application.Current.Dispatcher.InvokeAsync(async () =>
                {
                    _payNextRetryAt = null;
                    await SyncPayPeriodAsync();
                });
            }
            catch (OperationCanceledException)
            {
            }
        }, token);
    }

    public void ToggleHoliday(string dateString)
    {
        int idx = _payConfig.Holidays.FindIndex(h => h.DateString == dateString);
        if (idx < 0 || _payConfig.Holidays[idx].Kind.IsGuaranteed()) return;
        _payConfig.Holidays[idx] = _payConfig.Holidays[idx] with { IsEnabled = !_payConfig.Holidays[idx].IsEnabled };
        SavePayConfigAndRecompute();
    }

    public void AddCustomHoliday(DateTime date, string name)
    {
        var trimmed = name.Trim();
        if (string.IsNullOrEmpty(trimmed)) return;
        var istDate = IstTime.MakeIst(date.Year, date.Month, date.Day);
        var dateStr = TimeFormatting.DdMmYyyy(istDate);

        int idx = _payConfig.Holidays.FindIndex(h => h.DateString == dateStr);
        if (idx >= 0)
        {
            if (_payConfig.Holidays[idx].Kind.IsGuaranteed()) return;
            _payConfig.Holidays[idx] = new HolidayEntry(dateStr, trimmed, HolidayKind.Custom, true);
        }
        else
        {
            _payConfig.Holidays.Add(new HolidayEntry(dateStr, trimmed, HolidayKind.Custom, true));
            AppDataStore.SortHolidays(_payConfig.Holidays);
        }

        NewHolidayName = string.Empty;
        SavePayConfigAndRecompute();
    }

    public void RemoveCustomHoliday(string dateString)
    {
        _payConfig.Holidays.RemoveAll(h => h.DateString == dateString && h.Kind == HolidayKind.Custom);
        SavePayConfigAndRecompute();
    }

    public void ResetHolidaysToGazettedOnly()
    {
        _payConfig.Holidays = HolidayCatalog.DefaultEntries()
            .Select(h => h.Kind.IsGuaranteed() ? h : h with { IsEnabled = false })
            .ToList();
        SavePayConfigAndRecompute();
    }

    public void SetPlannedOverride(PlannedDayOverride plannedOverride, string dateString)
    {
        if (plannedOverride == PlannedDayOverride.None) _payConfig.PlannedOverrides.Remove(dateString);
        else _payConfig.PlannedOverrides[dateString] = plannedOverride;
        SavePayConfigAndRecompute();
    }

    public void ToggleThirdSaturdayWorking(string dateString)
    {
        bool current = _payConfig.ThirdSatOverrides.TryGetValue(dateString, out var val)
            ? val
            : HolidayCatalog.OfficialWorkingThirdSaturdays.Contains(dateString);
        _payConfig.ThirdSatOverrides[dateString] = !current;
        SavePayConfigAndRecompute();
    }

    private HashSet<string> BuildFullDaySaturdaySet() =>
        _settings.DayModeOverrides
            .Where(kv => kv.Value == DayScheduleMode.FullDay)
            .Select(kv => kv.Key)
            .ToHashSet(StringComparer.Ordinal);

    public void ToggleSaturdayFullDay(string dateString)
    {
        bool isCurrentlyFull = _settings.DayModeOverrides.TryGetValue(dateString, out var existingMode)
            && existingMode == DayScheduleMode.FullDay;
        bool nextFull = !isCurrentlyFull;

        if (nextFull)
        {
            _settings.DayModeOverrides[dateString] = DayScheduleMode.FullDay;
            if (_payConfig.ThirdSatOverrides.TryGetValue(dateString, out var thirdOv) && !thirdOv)
            {
                _payConfig.ThirdSatOverrides[dateString] = true;
                _dataStore.SavePayPeriodConfig(_payConfig);
            }
        }
        else
        {
            _settings.DayModeOverrides.Remove(dateString);
            if (_payConfig.HalfDayDates.Remove(dateString))
            {
                _dataStore.SavePayPeriodConfig(_payConfig);
            }
        }

        if (TodayRecord is { } today && today.DateString == dateString)
        {
            var nextMode = nextFull ? DayScheduleMode.FullDay : DayScheduleMode.Standard;
            if (!today.MeetsTarget(Policy, nextMode, _now) && _settings.LastNotifiedDateString == dateString)
            {
                _settings.LastNotifiedDateString = null;
            }
        }
        SaveSettingsAndRefresh();
    }

    public void ToggleHalfDayCredit(string dateString)
    {
        if (!_payConfig.HalfDayDates.Add(dateString))
        {
            _payConfig.HalfDayDates.Remove(dateString);
        }
        SavePayConfigAndRecompute();
    }

    public void ClearPlannedLeaves()
    {
        SimFullLeaves = 0;
        SimHalfLeaves = 0;
        _payConfig.PlannedOverrides.Clear();
        SavePayConfigAndRecompute();
    }

    public void TriggerConnectEspro() => OpenEsproSignInRequested?.Invoke();
    public void TriggerOpenDashboard() => OpenDashboardRequested?.Invoke();
    public void TriggerQuit() => QuitRequested?.Invoke();

    public async Task CheckForUpdatesAsync(bool force)
    {
        if (IsCheckingUpdates) return;
        if (!force && _lastUpdateCheckAt is { } checkedAt && (_now - checkedAt).TotalMinutes < 30 && LatestRelease is not null)
        {
            return;
        }

        IsCheckingUpdates = true;
        UpdateErrorMessage = null;
        var res = await _releaseUpdater.CheckForUpdatesAsync();
        LatestRelease = res.Release;
        HasUpdateAvailable = res.HasUpdateAvailable;
        UpdateErrorMessage = res.ErrorMessage;
        if (res.Release is not null) _lastUpdateCheckAt = _now;
        IsCheckingUpdates = false;
    }

    private void SavePayConfigAndRecompute()
    {
        _dataStore.SavePayPeriodConfig(_payConfig);
        RecomputePayEvaluation();
    }

    private void RecomputePayEvaluation()
    {
        _payEvaluation = PayPeriodCalculator.Evaluate(
            _selectedPeriod,
            _payPeriodRecordsByDate,
            BuildHolidayDictionary(),
            _payConfig.PlannedOverrides,
            _payConfig.ThirdSatOverrides,
            _payConfig.HalfDayDates,
            _payConfig.TargetPercentage / 100.0,
            _now,
            BuildFullDaySaturdaySet(),
            _payConfig.ThreeHalfDaysEqualOneFull);
        RebuildPayPeriodLists();
        NotifyPayPeriodComputed();
    }

    private void SaveSettingsAndRefresh()
    {
        _dataStore.SaveSettings(_settings);
        RecomputePayEvaluation();
        RebuildDayCollections();
        RefreshAllComputed();
        UpdateTrayVisuals();
    }

    private void RebuildDayCollections()
    {
        var days = _snapshot?.Days ?? [];
        RecentEntries.Clear();
        foreach (var d in days.Take(7)) RecentEntries.Add(BuildDayRow(d));

        TrayRecentEntries.Clear();
        var currentDays = _currentMonthSnapshot?.Days ?? days;
        foreach (var d in currentDays.Take(4)) TrayRecentEntries.Add(BuildDayRow(d));

        FilteredLogEntries.Clear();
        var query = LogSearchText.Trim().ToLowerInvariant();
        foreach (var d in days)
        {
            var mode = GetMode(d);
            bool matchesFilter = LogFilter switch
            {
                AttendanceLogFilter.All => true,
                AttendanceLogFilter.Workdays => d.Status.IsWorkdayStatus,
                AttendanceLogFilter.Met => d.InDate is not null && d.MeetsTarget(Policy, mode, _now),
                AttendanceLogFilter.Short => d.InDate is not null && !d.MeetsTarget(Policy, mode, _now),
                AttendanceLogFilter.Issues => d.Status.Kind is AttendanceStatusKind.Absent or AttendanceStatusKind.Partial,
                AttendanceLogFilter.OffDays => d.Status.Kind is AttendanceStatusKind.Sunday or AttendanceStatusKind.Holiday,
                _ => true
            };
            if (!matchesFilter) continue;

            if (!string.IsNullOrEmpty(query))
            {
                var fullDate = TimeFormatting.FullDate(d.Date).ToLowerInvariant();
                if (!d.DateString.ToLowerInvariant().Contains(query) &&
                    !fullDate.Contains(query) &&
                    !d.Status.Label.ToLowerInvariant().Contains(query))
                {
                    continue;
                }
            }
            FilteredLogEntries.Add(BuildDayRow(d));
        }

        RecentHoursBars.Clear();
        foreach (var d in days.Where(x => x.InDate is not null || x.Status.Kind == AttendanceStatusKind.Absent).Take(14).Reverse())
        {
            var mode = GetMode(d);
            double hrs = d.WorkedDurationSeconds(_now, Policy, mode) / 3600.0;
            double tgt = Policy.TargetSeconds(d.Date, mode) / 3600.0;
            var color = UiPalette.BadgeColor(d, Policy, mode, _now);
            RecentHoursBars.Add(new DailyHoursBarItem(
                TimeFormatting.ShortDate(d.Date),
                hrs,
                hrs > 0 ? $"{hrs:0.0}h" : string.Empty,
                tgt,
                UiPalette.FrozenBrush(color)));
        }

        var punchedAsc = PunchedDaysAscending;
        InOutSpans.Clear();
        foreach (var d in punchedAsc.Where(x => x.OutDate is not null || x.Status.Kind == AttendanceStatusKind.InProgress))
        {
            if (d.InDate is not { } inDt) continue;
            var mode = GetMode(d);
            var startIst = IstTime.ToIst(inDt);
            var endIst = IstTime.ToIst(d.OutDate ?? _now);
            double startH = startIst.Hour + startIst.Minute / 60.0;
            double endH = Math.Max(startH + 0.15, endIst.Hour + endIst.Minute / 60.0);
            var color = UiPalette.BadgeColor(d, Policy, mode, _now);
            InOutSpans.Add(new InOutSpanItem(
                TimeFormatting.ShortDate(d.Date),
                startH,
                endH,
                $"{TimeFormatting.ShortDate(d.Date)}: {TimeFormatting.TimeOfDay12h(inDt)} – {(d.OutDate is { } o ? TimeFormatting.TimeOfDay12h(o) : "Active")}",
                UiPalette.Translucent(color, 195)));
        }

        DailyDeltaBars.Clear();
        foreach (var d in punchedAsc)
        {
            var mode = GetMode(d);
            double deltaHours = (d.DeltaSeconds(Policy, mode, _now) ?? 0) / 3600.0;
            var brush = deltaHours >= 0 ? UiPalette.MetGreenBrush : UiPalette.DeficitRedBrush;
            DailyDeltaBars.Add(new DeltaBarItem(
                TimeFormatting.ShortDate(d.Date),
                deltaHours,
                $"{TimeFormatting.ShortDate(d.Date)}: {(deltaHours >= 0 ? "+" : "")}{deltaHours:0.00}h",
                brush));
        }
    }

    private DayRowItem BuildDayRow(AttendanceDay d)
    {
        var mode = GetMode(d);
        var color = UiPalette.BadgeColor(d, Policy, mode, _now);
        var target = Policy.TargetSeconds(d.Date, mode);
        var delta = d.DeltaSeconds(Policy, mode, _now);

        string punchWindow = d.InDate is { } inDt
            ? $"{TimeFormatting.TimeOfDay12h(inDt)}  →  {(d.OutDate is { } outDt ? TimeFormatting.TimeOfDay12h(outDt) : (d.Status.Kind == AttendanceStatusKind.InProgress ? "Active" : d.OutTimeText))}"
            : (d.Status.Kind == AttendanceStatusKind.Absent && d.OutDate is { } missedOut
                ? $"Missed In  →  {TimeFormatting.TimeOfDay12h(missedOut)}"
                : d.Status.Label);

        string reqStr = target > 0 ? $"Min {TimeFormatting.HoursMinutes(target)}" : string.Empty;
        string workedStr = d.InDate is not null ? TimeFormatting.Hms(d.WorkedDurationSeconds(_now, Policy, mode)) : "—";
        string balStr = delta is { } del ? TimeFormatting.SignedHoursMinutes(del) : string.Empty;
        var balBrush = delta is { } d2 && d2 >= 0 ? UiPalette.MetGreenBrush : UiPalette.DeficitRedBrush;
        bool isSat = Policy.IsSaturday(d.Date);
        bool canSelect = !Policy.IsSunday(d.Date);
        string modeChip = isSat
            ? (mode == DayScheduleMode.FullDay
                ? $"Full {TimeFormatting.CompactHoursMinutes(Policy.WeekdayTargetSeconds)}"
                : $"Sat {TimeFormatting.CompactHoursMinutes(Policy.SaturdayTargetSeconds)}")
            : (mode == DayScheduleMode.Standard ? string.Empty : mode.ShortLabel());

        return new DayRowItem(
            d,
            d.DateString,
            TimeFormatting.ShortDate(d.Date),
            TimeFormatting.FullDate(d.Date),
            punchWindow,
            reqStr,
            workedStr,
            balStr,
            d.Status.Label,
            UiPalette.FrozenBrush(color),
            UiPalette.Translucent(color, 34),
            balBrush,
            canSelect,
            isSat,
            mode,
            modeChip,
            isSat && mode == DayScheduleMode.FullDay,
            $"Saturday Default ({TimeFormatting.CompactHoursMinutes(Policy.SaturdayTargetSeconds)})",
            $"Convert to Full Day ({TimeFormatting.CompactHoursMinutes(Policy.WeekdayTargetSeconds)})");
    }

    private void RebuildPayPeriodLists()
    {
        PayPeriodLedgerRows.Clear();
        foreach (var day in _payEvaluation.Days)
        {
            bool include = PayDayFilter switch
            {
                PayPeriodDayFilter.All => true,
                PayPeriodDayFilter.Working => !day.Classification.IsExcluded,
                PayPeriodDayFilter.Absences => day.Classification.Kind switch
                {
                    PayPeriodDayClassificationKind.Absent => true,
                    PayPeriodDayClassificationKind.UpcomingWorkday => day.Classification.PlannedLeave > 0,
                    PayPeriodDayClassificationKind.Present => day.Classification.EarnedWeight < day.Classification.FullWeight,
                    _ => false
                },
                PayPeriodDayFilter.Excluded => day.Classification.IsExcluded,
                _ => true
            };
            if (!include) continue;

            var (label, color) = day.Classification.Kind switch
            {
                PayPeriodDayClassificationKind.Sunday => ("Sunday (Excluded)", UiPalette.OffDayIndigo),
                PayPeriodDayClassificationKind.Holiday => (
                    day.Classification.IsGuaranteedHoliday
                        ? $"{day.Classification.HolidayName} (Gazetted)"
                        : $"{day.Classification.HolidayName} (Holiday)",
                    UiPalette.OffDayIndigo),
                PayPeriodDayClassificationKind.ThirdSaturdayOff => ("3rd Saturday Off (Excluded)", UiPalette.OffDayIndigo),
                PayPeriodDayClassificationKind.Present => (
                    day.Classification.IsLiveToday
                        ? $"Active (+{WeightShort(day.Classification.EarnedWeight)})"
                        : $"Present (+{WeightShort(day.Classification.EarnedWeight)}/{WeightShort(day.Classification.FullWeight)})",
                    day.Classification.EarnedWeight < day.Classification.FullWeight ? UiPalette.ActiveAmber : UiPalette.MetGreen),
                PayPeriodDayClassificationKind.Absent => ($"Absent (-{WeightShort(day.Classification.MissedWeight)})", UiPalette.DeficitRed),
                PayPeriodDayClassificationKind.UpcomingWorkday => day.Classification.PlannedLeave > 0
                    ? ($"Planned Leave (-{WeightShort(day.Classification.PlannedLeave)})", UiPalette.ActiveAmber)
                    : ($"Scheduled ({WeightShort(day.Classification.UpcomingWeight)})", UiPalette.MutedSlate),
                _ => ("—", UiPalette.MutedSlate)
            };

            string punchText = day.Classification.Kind == PayPeriodDayClassificationKind.Present &&
                               day.PortalRecord is { InDate: not null } rec
                ? $"{rec.InTimeText} – {rec.OutTimeText}"
                : string.Empty;

            bool isFullWeightSat = day.IsSaturday && day.IsFullDaySaturday;
            bool isFullWeightDay = !day.IsSaturday || isFullWeightSat;
            string satWeightLabel = isFullWeightSat ? "1.0" : "0.5";
            string subBadgeText = day.IsSaturday
                ? (day.IsThirdSaturday ? $"3rd Sat ({satWeightLabel})" : $"Sat ({satWeightLabel})")
                : (day.IsToday ? "Today" : string.Empty);

            bool canCreditHalf = isFullWeightDay && !day.IsFuture &&
                                 day.PortalRecord?.Status.Kind == AttendanceStatusKind.Present;
            bool isHalf = _payConfig.HalfDayDates.Contains(day.DateString);

            bool isThirdWorking = _payConfig.ThirdSatOverrides.TryGetValue(day.DateString, out var thirdOv)
                ? thirdOv
                : HolidayCatalog.OfficialWorkingThirdSaturdays.Contains(day.DateString);

            var existingHol = _payConfig.Holidays.FirstOrDefault(h => h.DateString == day.DateString);
            bool canToggleHol = existingHol is not null && !existingHol.Kind.IsGuaranteed();

            var subBadgeAccent = isFullWeightSat ? UiPalette.AccentBlue : (day.IsSaturday ? UiPalette.OffDayIndigo : UiPalette.AccentBlue);
            PayPeriodLedgerRows.Add(new PayPeriodDayRowItem(
                DateString: day.DateString,
                Date: day.Date,
                ShortDate: TimeFormatting.ShortDate(day.Date),
                SubBadgeText: subBadgeText,
                SubBadgeBrush: UiPalette.FrozenBrush(subBadgeAccent),
                SubBadgeBgBrush: UiPalette.Translucent(subBadgeAccent, 28),
                IsToday: day.IsToday,
                RowBgBrush: day.IsToday ? UiPalette.TodayRowBg : UiPalette.NeutralRowBg,
                StatusLabel: label,
                StatusBrush: UiPalette.FrozenBrush(color),
                StatusBgBrush: UiPalette.Translucent(color, 34),
                PunchText: punchText,
                CanManageActions: day.Classification.Kind != PayPeriodDayClassificationKind.Sunday,
                IsFutureOrToday: day.IsFuture || day.IsToday,
                IsSaturday: day.IsSaturday,
                CanPlanHalfLeave: (day.IsFuture || day.IsToday) && isFullWeightDay,
                CanToggleHalfDayCredit: canCreditHalf,
                HalfDayCreditLabel: isHalf ? "Credit as Full Day (1.0)" : "Credit as Half-Day (0.5)",
                IsFullDaySaturday: isFullWeightSat,
                FullDaySaturdayToggleLabel: isFullWeightSat ? "Revert Saturday to Half-Day (0.5)" : "Convert Saturday to Full Day (1.0)",
                IsThirdSaturday: day.IsThirdSaturday,
                ThirdSatToggleLabel: isThirdWorking ? "Set 3rd Saturday as Off" : "Mark 3rd Saturday as Working (0.5)",
                CanToggleHoliday: canToggleHol,
                HolidayToggleLabel: existingHol?.IsEnabled == true ? "Remove Holiday" : "Mark as Holiday",
                CanAddCustomHoliday: existingHol is null));
        }

        DisplayedHolidays.Clear();
        var start = _selectedPeriod.StartDate;
        var end = _selectedPeriod.EndDate;
        var sourceHolidays = ShowAllCatalogHolidays
            ? _payConfig.Holidays
            : _payConfig.Holidays.Where(h => IstTime.TryParseDateDdMmYyyy(h.DateString, out var d) && d >= start && d <= end);

        foreach (var h in sourceHolidays)
        {
            DisplayedHolidays.Add(new HolidayRowItem(
                h.DateString,
                h.Name,
                h.Kind.Label(),
                h.Kind.IsGuaranteed(),
                h.Kind == HolidayKind.Custom,
                h.IsEnabled,
                h.Kind.IsGuaranteed() ? UiPalette.MetGreenBrush : UiPalette.MutedSlateBrush));
        }
    }

    private void NotifyPayPeriodComputed()
    {
        OnPropertyChanged(nameof(PayPeriodTitle));
        OnPropertyChanged(nameof(IsCurrentPayPeriod));
        OnPropertyChanged(nameof(PayCyclePillText));
        OnPropertyChanged(nameof(PayCycleSettingsSummary));
        OnPropertyChanged(nameof(ShowResetSim));
        OnPropertyChanged(nameof(PayRingProgress));
        OnPropertyChanged(nameof(PayRingBrush));
        OnPropertyChanged(nameof(PayRingBgBrush));
        OnPropertyChanged(nameof(PayCurrentPctText));
        OnPropertyChanged(nameof(WidgetCyclePctText));
        OnPropertyChanged(nameof(WidgetCyclePctBrush));
        OnPropertyChanged(nameof(WidgetCyclePctBgBrush));
        OnPropertyChanged(nameof(WidgetLeaveBudgetText));
        OnPropertyChanged(nameof(WidgetLeaveBudgetBrush));
        OnPropertyChanged(nameof(PayStandingBadgeText));
        OnPropertyChanged(nameof(PayProjectedText));
        OnPropertyChanged(nameof(PayEarnedSubtitle));
        OnPropertyChanged(nameof(PayTotalWeightCaption));
        OnPropertyChanged(nameof(PayBufferHeadline));
        OnPropertyChanged(nameof(PayBufferDetail));
        OnPropertyChanged(nameof(PayBaseAllowanceCaption));
        OnPropertyChanged(nameof(PayKpiEarnedValue));
        OnPropertyChanged(nameof(PayKpiEarnedDetail));
        OnPropertyChanged(nameof(PayKpiRequiredTitle));
        OnPropertyChanged(nameof(PayKpiRequiredValue));
        OnPropertyChanged(nameof(PayKpiRequiredDetail));
        OnPropertyChanged(nameof(PayKpiAbsencesValue));
        OnPropertyChanged(nameof(PayKpiAbsencesDetail));
        OnPropertyChanged(nameof(PayKpiAbsencesBrush));
        OnPropertyChanged(nameof(PayKpiExcludedValue));
        OnPropertyChanged(nameof(PayKpiExcludedDetail));
    }

    private void UpdateTrayVisuals()
    {
        TrayBadgeState badge;
        string summary;
        if (!HasSavedCredentials)
        {
            badge = TrayBadgeState.Neutral;
            summary = "Sign in to start";
        }
        else if (TodayRecord is not { } today)
        {
            badge = string.IsNullOrEmpty(ErrorMessage) ? TrayBadgeState.Neutral : TrayBadgeState.DeficitRed;
            summary = IsLoading ? "Syncing…" : "No punch today";
        }
        else
        {
            var mode = GetMode(today);
            var worked = today.WorkedDurationSeconds(_now, Policy, mode);
            var target = Policy.TargetSeconds(today.Date, mode);
            var remaining = target - worked;

            badge = today.Status.Kind switch
            {
                AttendanceStatusKind.Sunday or AttendanceStatusKind.Holiday => TrayBadgeState.OffDayIndigo,
                AttendanceStatusKind.Absent => TrayBadgeState.DeficitRed,
                AttendanceStatusKind.Present or AttendanceStatusKind.InProgress =>
                    today.MeetsTarget(Policy, mode, _now) ? TrayBadgeState.MetGreen : TrayBadgeState.ActiveAmber,
                AttendanceStatusKind.Partial =>
                    today.MeetsTarget(Policy, mode, _now) ? TrayBadgeState.MetGreen : TrayBadgeState.DeficitRed,
                _ => TrayBadgeState.Neutral
            };

            summary = today.Status.Kind switch
            {
                AttendanceStatusKind.Sunday => "Sunday",
                AttendanceStatusKind.Holiday => "Holiday",
                AttendanceStatusKind.Absent => "Absent",
                _ => TrayDisplayMode switch
                {
                    TrayDisplayMode.Compact => TimeFormatting.HmColon(worked),
                    TrayDisplayMode.ElapsedOnly => TimeFormatting.Hms(worked),
                    _ => target > 0
                        ? (remaining > 0 ? $"{TimeFormatting.HmColon(worked)} · -{TimeFormatting.HoursMinutes(remaining)}" : $"{TimeFormatting.HmColon(worked)} ✓")
                        : TimeFormatting.HmColon(worked)
                }
            };
        }

        _trayHost.UpdateVisualState(
            badge,
            summary,
            WidgetEnabled,
            WidgetSize,
            WidgetLayer,
            LaunchAtStartup);
    }

    private void RefreshAllComputed()
    {
        OnPropertyChanged(nameof(HasError));
        OnPropertyChanged(nameof(ShowConnectEsproAction));
        OnPropertyChanged(nameof(ConnectEsproButtonLabel));
        OnPropertyChanged(nameof(SelectedMonthTitle));
        OnPropertyChanged(nameof(CurrentSectionTitle));
        OnPropertyChanged(nameof(IsViewingCurrentMonth));
        OnPropertyChanged(nameof(EmployeeDisplayName));
        OnPropertyChanged(nameof(EmployeeSubtitle));
        OnPropertyChanged(nameof(EmployeeInitials));
        OnPropertyChanged(nameof(LastSyncedText));
        OnPropertyChanged(nameof(HasTodayRecord));
        OnPropertyChanged(nameof(IsViewingCurrentMonthAndHasNoToday));
        OnPropertyChanged(nameof(ShowTodayDayModePicker));
        OnPropertyChanged(nameof(ShowTodaySaturdayModePicker));
        OnPropertyChanged(nameof(TodaySatDefaultLabel));
        OnPropertyChanged(nameof(TodaySatFullDayLabel));
        OnPropertyChanged(nameof(TodayMode));
        OnPropertyChanged(nameof(IsTodayModeStandard));
        OnPropertyChanged(nameof(IsTodayModeFullDay));
        OnPropertyChanged(nameof(IsTodayModeForenoon));
        OnPropertyChanged(nameof(IsTodayModeAfternoon));
        OnPropertyChanged(nameof(TodayHeaderDateText));
        OnPropertyChanged(nameof(TodayEmptyStateText));
        OnPropertyChanged(nameof(TodayStatusLabel));
        OnPropertyChanged(nameof(WidgetTodayTitle));
        OnPropertyChanged(nameof(TodayTimerText));
        OnPropertyChanged(nameof(WidgetTimerText));
        OnPropertyChanged(nameof(TodayProgress));
        OnPropertyChanged(nameof(TodayProgressPercentText));
        OnPropertyChanged(nameof(TodayTargetSummaryText));
        OnPropertyChanged(nameof(TodayInDetailsText));
        OnPropertyChanged(nameof(TodayOutOrTargetText));
        OnPropertyChanged(nameof(WidgetBottomLeftText));
        OnPropertyChanged(nameof(ShowTodayDeltaBox));
        OnPropertyChanged(nameof(TodayDeltaHeaderText));
        OnPropertyChanged(nameof(TodayDeltaValueText));
        OnPropertyChanged(nameof(TodayDeltaFooterText));
        OnPropertyChanged(nameof(TodayDeltaValueBrush));
        OnPropertyChanged(nameof(TodayTintBrush));
        OnPropertyChanged(nameof(TodayTintBgBrush));
        OnPropertyChanged(nameof(TodayAfterMorningCutoff));
        OnPropertyChanged(nameof(MorningCutoffPillText));
        OnPropertyChanged(nameof(WinterTimingsEnabled));
        OnPropertyChanged(nameof(EnforceMorningStartFloor));
        OnPropertyChanged(nameof(BaseMorningStartDisplay));
        OnPropertyChanged(nameof(BaseMorningCutoffDisplay));
        OnPropertyChanged(nameof(BaseAfternoonStartDisplay));
        OnPropertyChanged(nameof(WeekdayMinutes));
        OnPropertyChanged(nameof(SaturdayMinutes));
        OnPropertyChanged(nameof(HalfDayMinutes));
        OnPropertyChanged(nameof(WinterToggleLabel));
        OnPropertyChanged(nameof(WinterTrayLabel));
        OnPropertyChanged(nameof(SettingsTimingsCaption));
        OnPropertyChanged(nameof(SettingsMorningFloorToggleLabel));
        OnPropertyChanged(nameof(SettingsMorningFloorCaption));
        OnPropertyChanged(nameof(WeekdayMinDisplay));
        OnPropertyChanged(nameof(SaturdayMinDisplay));
        OnPropertyChanged(nameof(HalfDayMinDisplay));
        OnPropertyChanged(nameof(WeekdayTargetHours));
        OnPropertyChanged(nameof(SaturdayTargetHours));
        OnPropertyChanged(nameof(SignInPolicySummary));
        OnPropertyChanged(nameof(SignInButtonLabel));
        OnPropertyChanged(nameof(RetryButtonLabel));
        OnPropertyChanged(nameof(ChartSubtitle));
        OnPropertyChanged(nameof(KpiTotalWorked));
        OnPropertyChanged(nameof(KpiTotalWorkedSub));
        OnPropertyChanged(nameof(KpiTargetBalance));
        OnPropertyChanged(nameof(KpiTargetBalanceSub));
        OnPropertyChanged(nameof(KpiTargetBalanceBrush));
        OnPropertyChanged(nameof(MonthNetSummary));
        OnPropertyChanged(nameof(KpiAttendancePresent));
        OnPropertyChanged(nameof(KpiAttendanceSub));
        OnPropertyChanged(nameof(KpiTypicalIn));
        OnPropertyChanged(nameof(KpiTypicalOutSub));
        OnPropertyChanged(nameof(AnalyticsWeekdayAvg));
        OnPropertyChanged(nameof(AnalyticsWeekdayDetail));
        OnPropertyChanged(nameof(AnalyticsSaturdayAvg));
        OnPropertyChanged(nameof(AnalyticsSaturdayDetail));
        OnPropertyChanged(nameof(AnalyticsLongestDay));
        OnPropertyChanged(nameof(AnalyticsLongestDetail));
        OnPropertyChanged(nameof(AnalyticsEarliestIn));
        OnPropertyChanged(nameof(AnalyticsEarliestDetail));
        OnPropertyChanged(nameof(RetryCountdownSeconds));
        OnPropertyChanged(nameof(RetryBannerSubtext));
    }

    private static string WeightShort(double v) =>
        Math.Abs(v - Math.Round(v)) < 0.01 ? $"{v:0}" : $"{v:0.0}";

    private static string FormatWeight(double v)
    {
        if (Math.Abs(v - Math.Round(v)) < 0.01) return $"{v:0}";
        if (Math.Abs((v * 2) - Math.Round(v * 2)) < 0.01) return $"{v:0.0}";
        return $"{v:0.00}";
    }

    private static void CancelRetry(ref CancellationTokenSource? cts, ref DateTimeOffset? nextAt, bool resetAttempt = true)
    {
        cts?.Cancel();
        cts?.Dispose();
        cts = null;
        nextAt = null;
        _ = resetAttempt;
    }

    private static void CancelRetry(ref CancellationTokenSource? cts, ref DateTimeOffset? nextAt, ref int attempt)
    {
        cts?.Cancel();
        cts?.Dispose();
        cts = null;
        nextAt = null;
        attempt = 0;
    }

    private bool SetField<T>(ref T field, T value, [CallerMemberName] string? propertyName = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return false;
        field = value;
        OnPropertyChanged(propertyName);
        return true;
    }

    private void OnPropertyChanged([CallerMemberName] string? propertyName = null) =>
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(propertyName));

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        NetworkChange.NetworkAvailabilityChanged -= OnNetworkAvailabilityChanged;
        _tickTimer.Stop();
        _refreshTimer?.Stop();
        _retryCts?.Cancel();
        _retryCts?.Dispose();
        _payRetryCts?.Cancel();
        _payRetryCts?.Dispose();
        _kpClient.Dispose();
        _esproClient.Dispose();
        _releaseUpdater.Dispose();
    }
}
