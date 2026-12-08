using System.Windows;
using KPAttendance.Core.Storage;
using KPAttendance.Windows.ViewModels;
using KPAttendance.Windows.Views;

namespace KPAttendance.Windows.Services;

public sealed class DesktopWidgetController
{
    private DesktopWidgetWindow? _window;
    private MainViewModel? _viewModel;
    private AppDataStore? _dataStore;
    private AppSettingsData? _settings;

    public void Attach(MainViewModel viewModel, AppDataStore dataStore, AppSettingsData settings)
    {
        _viewModel = viewModel;
        _dataStore = dataStore;
        _settings = settings;
        ApplySettings(settings);
    }

    public void ApplySettings(AppSettingsData settings)
    {
        _settings = settings;
        if (_viewModel is null) return;

        if (!settings.WidgetEnabled)
        {
            _window?.Hide();
            return;
        }

        EnsureCreated();
        if (_window is null) return;

        var (w, h) = Dimensions(settings.WidgetSize);
        _window.Width = w;
        _window.Height = h;

        var (left, top) = ResolveInitialOrClampedOrigin(settings, w, h);
        _window.Left = left;
        _window.Top = top;
        _window.SetLayerMode(settings.WidgetLayer);

        if (!_window.IsVisible)
        {
            _window.Show();
            _window.SetLayerMode(settings.WidgetLayer);
        }
    }

    public void ResetPosition(AppSettingsData settings)
    {
        settings.WidgetLeft = null;
        settings.WidgetTop = null;
        _dataStore?.SaveSettings(settings);

        if (_window is not null)
        {
            var (w, h) = Dimensions(settings.WidgetSize);
            var (left, top) = DefaultOrigin(w, h);
            _window.Left = left;
            _window.Top = top;
            SaveOrigin(left, top);
        }
    }

    public void CloseAll()
    {
        _window?.Close();
        _window = null;
    }

    private void EnsureCreated()
    {
        if (_window is not null || _viewModel is null || _settings is null) return;

        _window = new DesktopWidgetWindow(_viewModel, OnOriginDragged);
        var (w, h) = Dimensions(_settings.WidgetSize);
        _window.Width = w;
        _window.Height = h;
    }

    private void OnOriginDragged(double rawLeft, double rawTop)
    {
        if (_settings is null || _window is null) return;
        var (clampedLeft, clampedTop) = ClampToVirtualScreen(rawLeft, rawTop, _window.Width, _window.Height);
        if (Math.Abs(clampedLeft - rawLeft) > 0.5) _window.Left = clampedLeft;
        if (Math.Abs(clampedTop - rawTop) > 0.5) _window.Top = clampedTop;
        SaveOrigin(clampedLeft, clampedTop);
    }

    private void SaveOrigin(double left, double top)
    {
        if (_settings is null || _dataStore is null) return;
        _settings.WidgetLeft = left;
        _settings.WidgetTop = top;
        _dataStore.SaveSettings(_settings);
    }

    private static (double Width, double Height) Dimensions(DesktopWidgetSize size) => size switch
    {
        DesktopWidgetSize.Compact => (238, 138),
        DesktopWidgetSize.Standard => (362, 154),
        _ => (362, 154)
    };

    private static (double Left, double Top) ResolveInitialOrClampedOrigin(AppSettingsData settings, double w, double h)
    {
        if (settings.WidgetLeft is { } l && settings.WidgetTop is { } t)
        {
            return ClampToVirtualScreen(l, t, w, h);
        }
        return DefaultOrigin(w, h);
    }

    private static (double Left, double Top) DefaultOrigin(double w, double h)
    {
        var work = SystemParameters.WorkArea;
        double left = Math.Max(work.Left + 16, work.Right - w - 20);
        double top = work.Top + 20;
        return ClampToVirtualScreen(left, top, w, h);
    }

    private static (double Left, double Top) ClampToVirtualScreen(double left, double top, double w, double h)
    {
        double minX = SystemParameters.VirtualScreenLeft + 8;
        double minY = SystemParameters.VirtualScreenTop + 8;
        double maxX = Math.Max(minX, SystemParameters.VirtualScreenLeft + SystemParameters.VirtualScreenWidth - w - 8);
        double maxY = Math.Max(minY, SystemParameters.VirtualScreenTop + SystemParameters.VirtualScreenHeight - h - 8);
        return (Math.Clamp(left, minX, maxX), Math.Clamp(top, minY, maxY));
    }
}
