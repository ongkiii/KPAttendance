using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;
using KPAttendance.Core.Storage;
using KPAttendance.Windows.Interop;

namespace KPAttendance.Windows.Services;

public enum TrayBadgeState
{
    Neutral,
    MetGreen,
    ActiveAmber,
    DeficitRed,
    OffDayIndigo
}

public sealed class TrayIconHost : IDisposable
{
    private readonly NotifyIcon _notifyIcon;
    private readonly ToolStripMenuItem _statusHeaderItem;
    private readonly ToolStripMenuItem _widgetEnabledItem;
    private readonly ToolStripMenuItem _widgetCompactItem;
    private readonly ToolStripMenuItem _widgetStandardItem;
    private readonly ToolStripMenuItem _widgetDesktopLayerItem;
    private readonly ToolStripMenuItem _widgetFloatingLayerItem;
    private readonly ToolStripMenuItem _startupItem;
    private readonly Dictionary<TrayBadgeState, Icon> _iconCache = new();
    private TrayBadgeState? _currentState;
    private bool _disposed;

    public event Action? LeftClicked;
    public event Action? OpenDashboardRequested;
    public event Action? SyncRequested;
    public event Action<bool>? ToggleWidgetRequested;
    public event Action<DesktopWidgetSize>? WidgetSizeRequested;
    public event Action<DesktopWidgetLayer>? WidgetLayerRequested;
    public event Action? ResetWidgetPositionRequested;
    public event Action<bool>? ToggleStartupRequested;
    public event Action? OpenSettingsRequested;
    public event Action? QuitRequested;

    public TrayIconHost()
    {
        _statusHeaderItem = new ToolStripMenuItem("KP Attendance") { Enabled = false };
        var openItem = new ToolStripMenuItem("Open Dashboard");
        openItem.Font = new Font(openItem.Font, FontStyle.Bold);
        openItem.Click += (_, _) => OpenDashboardRequested?.Invoke();

        var syncItem = new ToolStripMenuItem("Sync KnowledgePro Now");
        syncItem.Click += (_, _) => SyncRequested?.Invoke();

        _widgetEnabledItem = new ToolStripMenuItem("Show Desktop Widget") { CheckOnClick = false };
        _widgetEnabledItem.Click += (_, _) => ToggleWidgetRequested?.Invoke(!_widgetEnabledItem.Checked);

        _widgetCompactItem = new ToolStripMenuItem("Compact Size");
        _widgetCompactItem.Click += (_, _) => WidgetSizeRequested?.Invoke(DesktopWidgetSize.Compact);

        _widgetStandardItem = new ToolStripMenuItem("Standard Size");
        _widgetStandardItem.Click += (_, _) => WidgetSizeRequested?.Invoke(DesktopWidgetSize.Standard);

        _widgetDesktopLayerItem = new ToolStripMenuItem("Pin to Desktop");
        _widgetDesktopLayerItem.Click += (_, _) => WidgetLayerRequested?.Invoke(DesktopWidgetLayer.Desktop);

        _widgetFloatingLayerItem = new ToolStripMenuItem("Float Above Windows");
        _widgetFloatingLayerItem.Click += (_, _) => WidgetLayerRequested?.Invoke(DesktopWidgetLayer.Floating);

        var resetPosItem = new ToolStripMenuItem("Reset Widget Position");
        resetPosItem.Click += (_, _) => ResetWidgetPositionRequested?.Invoke();

        var widgetMenu = new ToolStripMenuItem("Desktop Widget");
        widgetMenu.DropDownItems.AddRange(
        [
            _widgetEnabledItem,
            new ToolStripSeparator(),
            _widgetCompactItem,
            _widgetStandardItem,
            new ToolStripSeparator(),
            _widgetDesktopLayerItem,
            _widgetFloatingLayerItem,
            new ToolStripSeparator(),
            resetPosItem
        ]);

        _startupItem = new ToolStripMenuItem("Launch at Windows Startup");
        _startupItem.Click += (_, _) => ToggleStartupRequested?.Invoke(!_startupItem.Checked);

        var settingsItem = new ToolStripMenuItem("Settings…");
        settingsItem.Click += (_, _) => OpenSettingsRequested?.Invoke();

        var quitItem = new ToolStripMenuItem("Quit KP Attendance");
        quitItem.Click += (_, _) => QuitRequested?.Invoke();

        var menu = new ContextMenuStrip();
        menu.Items.AddRange(
        [
            _statusHeaderItem,
            new ToolStripSeparator(),
            openItem,
            syncItem,
            widgetMenu,
            _startupItem,
            settingsItem,
            new ToolStripSeparator(),
            quitItem
        ]);

        _notifyIcon = new NotifyIcon
        {
            Text = "KP Attendance",
            ContextMenuStrip = menu,
            Visible = true
        };

        UpdateVisualState(
            TrayBadgeState.Neutral,
            "KP Attendance",
            widgetEnabled: true,
            widgetSize: DesktopWidgetSize.Standard,
            widgetLayer: DesktopWidgetLayer.Desktop,
            launchAtStartup: false);

        _notifyIcon.MouseClick += (_, e) =>
        {
            if (e.Button == MouseButtons.Left)
            {
                LeftClicked?.Invoke();
            }
        };
        _notifyIcon.MouseDoubleClick += (_, e) =>
        {
            if (e.Button == MouseButtons.Left)
            {
                OpenDashboardRequested?.Invoke();
            }
        };
    }

    public void UpdateVisualState(
        TrayBadgeState badgeState,
        string statusSummary,
        bool widgetEnabled,
        DesktopWidgetSize widgetSize,
        DesktopWidgetLayer widgetLayer,
        bool launchAtStartup)
    {
        if (_disposed) return;

        if (_currentState != badgeState)
        {
            _currentState = badgeState;
            _notifyIcon.Icon = GetOrCreateBadgeIcon(badgeState);
        }

        var tooltip = string.IsNullOrWhiteSpace(statusSummary) ? "KP Attendance" : $"KP · {statusSummary}";
        if (tooltip.Length > 60)
        {
            tooltip = tooltip[..59] + "…";
        }
        if (_notifyIcon.Text != tooltip)
        {
            _notifyIcon.Text = tooltip;
        }

        _statusHeaderItem.Text = statusSummary.Length > 48 ? statusSummary[..47] + "…" : statusSummary;
        _widgetEnabledItem.Checked = widgetEnabled;
        _widgetCompactItem.Checked = widgetSize == DesktopWidgetSize.Compact;
        _widgetStandardItem.Checked = widgetSize == DesktopWidgetSize.Standard;
        _widgetDesktopLayerItem.Checked = widgetLayer == DesktopWidgetLayer.Desktop;
        _widgetFloatingLayerItem.Checked = widgetLayer == DesktopWidgetLayer.Floating;
        _startupItem.Checked = launchAtStartup;
    }

    public void ShowBalloonFallback(string title, string message)
    {
        if (_disposed) return;
        _notifyIcon.BalloonTipTitle = title;
        _notifyIcon.BalloonTipText = message;
        _notifyIcon.BalloonTipIcon = ToolTipIcon.Info;
        _notifyIcon.ShowBalloonTip(5000);
    }

    private Icon GetOrCreateBadgeIcon(TrayBadgeState state)
    {
        if (_iconCache.TryGetValue(state, out var cached)) return cached;

        Color accent = state switch
        {
            TrayBadgeState.MetGreen => Color.FromArgb(41, 184, 115),
            TrayBadgeState.ActiveAmber => Color.FromArgb(242, 148, 31),
            TrayBadgeState.DeficitRed => Color.FromArgb(230, 77, 82),
            TrayBadgeState.OffDayIndigo => Color.FromArgb(115, 133, 199),
            _ => Color.FromArgb(31, 143, 245)
        };

        using var bmp = new Bitmap(32, 32);
        using (var g = Graphics.FromImage(bmp))
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.Clear(Color.Transparent);

            using var bgBrush = new LinearGradientBrush(
                new Rectangle(2, 2, 28, 28),
                Color.FromArgb(24, 34, 52),
                accent,
                LinearGradientMode.ForwardDiagonal);
            g.FillEllipse(bgBrush, 2, 2, 28, 28);

            using var ringPen = new Pen(Color.FromArgb(235, 255, 255, 255), 3f)
            {
                StartCap = LineCap.Round,
                EndCap = LineCap.Round
            };
            g.DrawArc(ringPen, 6, 6, 20, 20, -90, 270);

            using var handPen = new Pen(Color.White, 2.8f)
            {
                StartCap = LineCap.Round,
                EndCap = LineCap.Round
            };
            g.DrawLine(handPen, 16, 16, 16, 10);
            g.DrawLine(handPen, 16, 16, 21, 18);
        }

        var hIcon = bmp.GetHicon();
        try
        {
            using var temp = Icon.FromHandle(hIcon);
            var owned = (Icon)temp.Clone();
            _iconCache[state] = owned;
            return owned;
        }
        finally
        {
            NativeMethods.DestroyIcon(hIcon);
        }
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        _notifyIcon.Visible = false;
        _notifyIcon.Dispose();
        foreach (var icon in _iconCache.Values)
        {
            icon.Dispose();
        }
        _iconCache.Clear();
    }
}
