using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using KPAttendance.Core.Storage;
using KPAttendance.Windows.Interop;
using KPAttendance.Windows.ViewModels;

namespace KPAttendance.Windows.Views;

public partial class DesktopWidgetWindow : Window
{
    private readonly MainViewModel _viewModel;
    private readonly Action<double, double> _onDragged;
    private DesktopWidgetLayer _layerMode = DesktopWidgetLayer.Desktop;

    public DesktopWidgetWindow(MainViewModel viewModel, Action<double, double> onDragged)
    {
        _viewModel = viewModel;
        _onDragged = onDragged;
        DataContext = viewModel;
        InitializeComponent();
    }

    protected override void OnSourceInitialized(EventArgs e)
    {
        base.OnSourceInitialized(e);

        var hwnd = new WindowInteropHelper(this).Handle;
        var currentStyle = NativeMethods.GetWindowLongPtr(hwnd, NativeMethods.GwlExStyle).ToInt64();
        var updated = new IntPtr(currentStyle | NativeMethods.WsExToolWindow | NativeMethods.WsExNoActivate);
        NativeMethods.SetWindowLongPtr(hwnd, NativeMethods.GwlExStyle, updated);

        HwndSource.FromHwnd(hwnd)?.AddHook(WndProc);
        ApplyNativeZOrder();
    }

    public void SetLayerMode(DesktopWidgetLayer layer)
    {
        _layerMode = layer;
        ApplyNativeZOrder();
    }

    private void ApplyNativeZOrder()
    {
        var hwnd = new WindowInteropHelper(this).Handle;
        if (hwnd == IntPtr.Zero) return;

        if (_layerMode == DesktopWidgetLayer.Floating)
        {
            Topmost = true;
            NativeMethods.SetWindowPos(
                hwnd,
                NativeMethods.HwndTopMost,
                0, 0, 0, 0,
                NativeMethods.SwpNoMove | NativeMethods.SwpNoSize | NativeMethods.SwpNoActivate);
        }
        else
        {
            Topmost = false;
            NativeMethods.SetWindowPos(
                hwnd,
                NativeMethods.HwndBottom,
                0, 0, 0, 0,
                NativeMethods.SwpNoMove | NativeMethods.SwpNoSize | NativeMethods.SwpNoActivate);
        }
    }

    private IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (msg == NativeMethods.WmWindowPosChanging && _layerMode == DesktopWidgetLayer.Desktop)
        {
            var pos = Marshal.PtrToStructure<NativeMethods.WindowPos>(lParam);
            if ((pos.flags & NativeMethods.SwpNoZOrder) == 0)
            {
                pos.hwndInsertAfter = NativeMethods.HwndBottom;
                Marshal.StructureToPtr(pos, lParam, fDeleteOld: false);
            }
        }
        return IntPtr.Zero;
    }

    private void OnRootPreviewMouseLeftButtonDown(object sender, MouseButtonEventArgs e)
    {
        if (FindAncestorButton(e.OriginalSource as DependencyObject) is not null)
        {
            return;
        }

        if (e.ClickCount >= 2)
        {
            _viewModel.TriggerOpenDashboard();
            e.Handled = true;
            return;
        }

        if (e.LeftButton == MouseButtonState.Pressed)
        {
            try
            {
                DragMove();
                _onDragged(Left, Top);
            }
            catch
            {
            }
            ApplyNativeZOrder();
        }
    }

    private static ButtonBase? FindAncestorButton(DependencyObject? current)
    {
        while (current is not null)
        {
            if (current is ButtonBase btn) return btn;
            current = VisualTreeHelper.GetParent(current);
        }
        return null;
    }

    private void OnCardMouseEnter(object sender, MouseEventArgs e) =>
        HoverToolbar.Visibility = Visibility.Visible;

    private void OnCardMouseLeave(object sender, MouseEventArgs e) =>
        HoverToolbar.Visibility = Visibility.Collapsed;

    private async void OnSyncClick(object sender, RoutedEventArgs e) =>
        await _viewModel.RefreshAllAsync();

    private void OnToggleSizeClick(object sender, RoutedEventArgs e) =>
        _viewModel.WidgetSize = _viewModel.WidgetSize == DesktopWidgetSize.Compact
            ? DesktopWidgetSize.Standard
            : DesktopWidgetSize.Compact;

    private void OnOpenDashboardClick(object sender, RoutedEventArgs e) =>
        _viewModel.TriggerOpenDashboard();

    private void OnHideWidgetClick(object sender, RoutedEventArgs e) =>
        _viewModel.WidgetEnabled = false;

    private void OnSelectCompactClick(object sender, RoutedEventArgs e) =>
        _viewModel.WidgetSize = DesktopWidgetSize.Compact;

    private void OnSelectStandardClick(object sender, RoutedEventArgs e) =>
        _viewModel.WidgetSize = DesktopWidgetSize.Standard;

    private void OnSelectDesktopLayerClick(object sender, RoutedEventArgs e) =>
        _viewModel.WidgetLayer = DesktopWidgetLayer.Desktop;

    private void OnSelectFloatingLayerClick(object sender, RoutedEventArgs e) =>
        _viewModel.WidgetLayer = DesktopWidgetLayer.Floating;

    private void OnResetPositionClick(object sender, RoutedEventArgs e) =>
        _viewModel.ResetWidgetPosition();
}
