using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using KPAttendance.Core.Formatting;
using KPAttendance.Core.Models;
using KPAttendance.Core.PayPeriod;

namespace KPAttendance.Core.Storage;

public sealed record PortalCredentials(string Username, string Password);

public sealed record EsproSession(
    string Token,
    string RefreshToken,
    string CampusIds = "2",
    string LoginId = "",
    string UserName = "",
    DateTimeOffset? CapturedAt = null);

public interface ISecretProtector
{
    byte[] Protect(byte[] plaintext);
    byte[] Unprotect(byte[] ciphertext);
}

public sealed class PlaintextTestProtector : ISecretProtector
{
    public byte[] Protect(byte[] plaintext) => [.. plaintext];
    public byte[] Unprotect(byte[] ciphertext) => [.. ciphertext];
}

internal sealed class SecretsEnvelope
{
    public PortalCredentials? Credentials { get; set; }
    public EsproSession? EsproSession { get; set; }
}

public sealed class SecretStore
{
    private readonly string _secretsFilePath;
    private readonly ISecretProtector _protector;
    private readonly object _lock = new();

    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        WriteIndented = false
    };

    public SecretStore(string appDataDirectory, ISecretProtector protector)
    {
        Directory.CreateDirectory(appDataDirectory);
        _secretsFilePath = Path.Combine(appDataDirectory, "secrets.dat");
        _protector = protector;
    }

    public void SaveCredentials(PortalCredentials credentials)
    {
        lock (_lock)
        {
            var env = LoadEnvelopeUnsafe();
            env.Credentials = credentials;
            SaveEnvelopeUnsafe(env);
        }
    }

    public PortalCredentials? LoadCredentials()
    {
        lock (_lock)
        {
            return LoadEnvelopeUnsafe().Credentials;
        }
    }

    public void ClearCredentials()
    {
        lock (_lock)
        {
            var env = LoadEnvelopeUnsafe();
            env.Credentials = null;
            SaveEnvelopeUnsafe(env);
        }
    }

    public void SaveEsproSession(EsproSession session)
    {
        lock (_lock)
        {
            var env = LoadEnvelopeUnsafe();
            env.EsproSession = session;
            SaveEnvelopeUnsafe(env);
        }
    }

    public EsproSession? LoadEsproSession()
    {
        lock (_lock)
        {
            return LoadEnvelopeUnsafe().EsproSession;
        }
    }

    public void ClearEsproSession()
    {
        lock (_lock)
        {
            var env = LoadEnvelopeUnsafe();
            env.EsproSession = null;
            SaveEnvelopeUnsafe(env);
        }
    }

    public void ClearAll()
    {
        lock (_lock)
        {
            if (File.Exists(_secretsFilePath))
            {
                File.Delete(_secretsFilePath);
            }
        }
    }

    private SecretsEnvelope LoadEnvelopeUnsafe()
    {
        if (!File.Exists(_secretsFilePath)) return new SecretsEnvelope();
        try
        {
            var protectedBytes = File.ReadAllBytes(_secretsFilePath);
            var plainBytes = _protector.Unprotect(protectedBytes);
            var json = Encoding.UTF8.GetString(plainBytes);
            return JsonSerializer.Deserialize<SecretsEnvelope>(json, JsonOptions) ?? new SecretsEnvelope();
        }
        catch
        {
            return new SecretsEnvelope();
        }
    }

    private void SaveEnvelopeUnsafe(SecretsEnvelope envelope)
    {
        if (envelope.Credentials is null && envelope.EsproSession is null)
        {
            if (File.Exists(_secretsFilePath))
            {
                File.Delete(_secretsFilePath);
            }
            return;
        }

        var json = JsonSerializer.Serialize(envelope, JsonOptions);
        var plainBytes = Encoding.UTF8.GetBytes(json);
        var protectedBytes = _protector.Protect(plainBytes);
        File.WriteAllBytes(_secretsFilePath, protectedBytes);
    }
}

public enum DesktopWidgetSize
{
    Compact,
    Standard
}

public enum DesktopWidgetLayer
{
    Desktop,
    Floating
}

public sealed class AppSettingsData
{
    public double WeekdayTargetSeconds { get; set; } = 7 * 3600;
    public double SaturdayTargetSeconds { get; set; } = 4 * 3600;
    public double HalfDayTargetSeconds { get; set; } = 4 * 3600;
    public bool EnforceMorningStartFloor { get; set; } = true;
    public bool WinterTimingsEnabled { get; set; } = false;
    public int MorningStartMinutesFromMidnight { get; set; } = 7 * 60 + 45;
    public int MorningCutoffMinutesFromMidnight { get; set; } = 9 * 60 + 15;
    public int AfternoonStartMinutesFromMidnight { get; set; } = 12 * 60 + 15;
    public int AutoRefreshMinutes { get; set; } = 10;
    public bool NotificationsEnabled { get; set; } = true;
    public TrayDisplayMode TrayDisplayMode { get; set; } = TrayDisplayMode.ElapsedAndRemaining;
    public bool ReleaseSessionAfterSync { get; set; } = true;
    public bool EsproFallbackEnabled { get; set; } = true;
    public Dictionary<string, DayScheduleMode> DayModeOverrides { get; set; } = new();
    public string? LastNotifiedDateString { get; set; }

    // Desktop widget configuration
    public bool WidgetEnabled { get; set; } = true;
    public DesktopWidgetSize WidgetSize { get; set; } = DesktopWidgetSize.Standard;
    public DesktopWidgetLayer WidgetLayer { get; set; } = DesktopWidgetLayer.Desktop;
    public double? WidgetLeft { get; set; }
    public double? WidgetTop { get; set; }

    [JsonIgnore]
    public SchedulePolicy Policy
    {
        get
        {
            int morningStart = Math.Clamp(MorningStartMinutesFromMidnight, 300, 720);
            int morningCutoff = Math.Clamp(MorningCutoffMinutesFromMidnight, morningStart, 840);
            int afternoonStart = Math.Clamp(AfternoonStartMinutesFromMidnight, 600, 1080);
            return new SchedulePolicy(
                WeekdayTargetSeconds: WeekdayTargetSeconds,
                SaturdayTargetSeconds: SaturdayTargetSeconds,
                HalfDayTargetSeconds: HalfDayTargetSeconds,
                EnforceMorningStartFloor: EnforceMorningStartFloor,
                WinterTimingsEnabled: WinterTimingsEnabled,
                MorningStartMinutesFromMidnight: morningStart,
                MorningCutoffMinutesFromMidnight: morningCutoff,
                AfternoonStartMinutesFromMidnight: afternoonStart);
        }
    }
}

public sealed class PayPeriodConfigData
{
    public List<HolidayEntry> Holidays { get; set; } = [];
    public Dictionary<string, PlannedDayOverride> PlannedOverrides { get; set; } = new();
    public Dictionary<string, bool> ThirdSatOverrides { get; set; } = new();
    public HashSet<string> HalfDayDates { get; set; } = new();
    public double TargetPercentage { get; set; } = 85.0;
    public int CycleStartDay { get; set; } = PayPeriodIdentifier.DefaultCycleStartDay;
    public bool ThreeHalfDaysEqualOneFull { get; set; } = false;
}

public sealed class AppDataStore
{
    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        WriteIndented = true,
        PropertyNameCaseInsensitive = true
    };

    private readonly string _monthsDir;
    private readonly string _settingsFile;
    private readonly string _payPeriodFile;
    private readonly object _ioLock = new();

    public string RootDirectory { get; }

    public AppDataStore(string? rootDirectory = null)
    {
        RootDirectory = rootDirectory ?? Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "KPAttendance");

        Directory.CreateDirectory(RootDirectory);
        _monthsDir = Path.Combine(RootDirectory, "cache", "months");
        Directory.CreateDirectory(_monthsDir);
        _settingsFile = Path.Combine(RootDirectory, "settings.json");
        _payPeriodFile = Path.Combine(RootDirectory, "payperiod.json");
    }

    public AppSettingsData LoadSettings()
    {
        lock (_ioLock)
        {
            if (!File.Exists(_settingsFile)) return new AppSettingsData();
            try
            {
                var json = File.ReadAllText(_settingsFile, Encoding.UTF8);
                return JsonSerializer.Deserialize<AppSettingsData>(json, JsonOptions) ?? new AppSettingsData();
            }
            catch
            {
                return new AppSettingsData();
            }
        }
    }

    public void SaveSettings(AppSettingsData settings)
    {
        lock (_ioLock)
        {
            var json = JsonSerializer.Serialize(settings, JsonOptions);
            File.WriteAllText(_settingsFile, json, Encoding.UTF8);
        }
    }

    public PayPeriodConfigData LoadPayPeriodConfig()
    {
        lock (_ioLock)
        {
            var defaults = HolidayCatalog.DefaultEntries();
            if (!File.Exists(_payPeriodFile))
            {
                return new PayPeriodConfigData { Holidays = defaults };
            }

            try
            {
                var json = File.ReadAllText(_payPeriodFile, Encoding.UTF8);
                var cfg = JsonSerializer.Deserialize<PayPeriodConfigData>(json, JsonOptions) ?? new PayPeriodConfigData();

                var merged = defaults.ToDictionary(e => e.DateString, StringComparer.Ordinal);
                foreach (var saved in cfg.Holidays)
                {
                    if (merged.TryGetValue(saved.DateString, out var existing) && existing.Kind.IsGuaranteed())
                    {
                        continue;
                    }
                    merged[saved.DateString] = saved;
                }

                cfg.Holidays = [.. merged.Values];
                SortHolidays(cfg.Holidays);
                if (cfg.TargetPercentage is < 50 or > 100) cfg.TargetPercentage = 85.0;
                if (cfg.CycleStartDay is < 1 or > 28) cfg.CycleStartDay = PayPeriodIdentifier.DefaultCycleStartDay;
                return cfg;
            }
            catch
            {
                return new PayPeriodConfigData { Holidays = defaults };
            }
        }
    }

    public void SavePayPeriodConfig(PayPeriodConfigData cfg)
    {
        lock (_ioLock)
        {
            var json = JsonSerializer.Serialize(cfg, JsonOptions);
            File.WriteAllText(_payPeriodFile, json, Encoding.UTF8);
        }
    }

    public static void SortHolidays(List<HolidayEntry> list)
    {
        list.Sort((a, b) =>
        {
            var da = IstTime.TryParseDateDdMmYyyy(a.DateString, out var parsedA) ? parsedA : DateTimeOffset.MaxValue;
            var db = IstTime.TryParseDateDdMmYyyy(b.DateString, out var parsedB) ? parsedB : DateTimeOffset.MaxValue;
            return da.CompareTo(db);
        });
    }

    public void SaveMonthSnapshot(AttendanceSnapshot snapshot)
    {
        lock (_ioLock)
        {
            var path = MonthPath(snapshot.Year, snapshot.MonthIndex);
            var json = JsonSerializer.Serialize(snapshot, JsonOptions);
            File.WriteAllText(path, json, Encoding.UTF8);
        }
    }

    public AttendanceSnapshot? LoadMonthSnapshot(int year, int monthIndex)
    {
        lock (_ioLock)
        {
            var path = MonthPath(year, monthIndex);
            if (!File.Exists(path)) return null;
            try
            {
                var json = File.ReadAllText(path, Encoding.UTF8);
                return JsonSerializer.Deserialize<AttendanceSnapshot>(json, JsonOptions);
            }
            catch
            {
                return null;
            }
        }
    }

    public void ClearAllCaches()
    {
        lock (_ioLock)
        {
            if (Directory.Exists(_monthsDir))
            {
                foreach (var file in Directory.GetFiles(_monthsDir, "*.json"))
                {
                    File.Delete(file);
                }
            }
        }
    }

    private string MonthPath(int year, int monthIndex) =>
        Path.Combine(_monthsDir, $"{year:0000}-{monthIndex:00}.json");
}
