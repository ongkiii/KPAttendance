using System.Threading;
using System.Windows;
using KPAttendance.Windows.Services;
using KPAttendance.Windows.ViewModels;
using KPAttendance.Windows.Views;

namespace KPAttendance.Windows;

public partial class App : Application
{
    private readonly bool _startInBackground;
    private readonly EventWaitHandle? _activateEvent;
    private CancellationTokenSource? _activationCts;
    private TrayIconHost? _trayHost;
    private DesktopWidgetController? _widgetController;
    private MainViewModel? _viewModel;
    private MainWindow? _mainWindow;
    private TrayFlyoutWindow? _flyoutWindow;
    private bool _isQuitting;

    public App()
    {
    }

    public App(bool startInBackground, EventWaitHandle activateEvent)
    {
        _startInBackground = startInBackground;
        _activateEvent = activateEvent;
    }

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);

        _trayHost = new TrayIconHost();
        _widgetController = new DesktopWidgetController();
        _viewModel = new MainViewModel(_trayHost, _widgetController);

        _viewModel.OpenDashboardRequested += OpenDashboard;
        _viewModel.ToggleFlyoutRequested += ToggleFlyout;
        _viewModel.OpenEsproSignInRequested += OpenEsproSignIn;
        _viewModel.QuitRequested += QuitCompletely;

        _mainWindow = new MainWindow(_viewModel, ShouldAllowClose);
        MainWindow = _mainWindow;

        _viewModel.InitializeWidget();
        ListenForSecondInstanceActivation();

        if (!_startInBackground)
        {
            OpenDashboard();
        }
    }

    private bool ShouldAllowClose() => _isQuitting;

    public void OpenDashboard()
    {
        if (_mainWindow is null) return;
        _flyoutWindow?.Hide();

        if (!_mainWindow.IsVisible)
        {
            _mainWindow.Show();
        }
        if (_mainWindow.WindowState == WindowState.Minimized)
        {
            _mainWindow.WindowState = WindowState.Normal;
        }
        _mainWindow.Activate();
    }

    private void ToggleFlyout()
    {
        if (_viewModel is null) return;
        if (_flyoutWindow is null)
        {
            _flyoutWindow = new TrayFlyoutWindow(_viewModel);
        }

        if (_flyoutWindow.IsVisible)
        {
            _flyoutWindow.Hide();
            return;
        }

        var work = SystemParameters.WorkArea;
        _flyoutWindow.Left = Math.Max(work.Left + 8, work.Right - _flyoutWindow.Width - 12);
        _flyoutWindow.Top = Math.Max(work.Top + 8, work.Bottom - _flyoutWindow.Height - 12);
        _flyoutWindow.Show();
        _flyoutWindow.Activate();
    }

    private void OpenEsproSignIn()
    {
        if (_viewModel is null) return;
        var owner = _mainWindow is { IsVisible: true } ? _mainWindow : null;
        var win = new EsproWebSignInWindow(_viewModel)
        {
            Owner = owner
        };
        win.ShowDialog();
    }

    private void ListenForSecondInstanceActivation()
    {
        if (_activateEvent is null) return;
        _activationCts = new CancellationTokenSource();
        var token = _activationCts.Token;

        _ = Task.Run(() =>
        {
            while (!token.IsCancellationRequested)
            {
                if (_activateEvent.WaitOne(TimeSpan.FromMilliseconds(400)))
                {
                    if (token.IsCancellationRequested) break;
                    Dispatcher.BeginInvoke(OpenDashboard);
                }
            }
        }, token);
    }

    public void QuitCompletely()
    {
        if (_isQuitting) return;
        _isQuitting = true;

        _activationCts?.Cancel();
        _widgetController?.CloseAll();
        _flyoutWindow?.Close();
        _mainWindow?.Close();
        _viewModel?.PrepareForQuitSynchronously();
        _trayHost?.Dispose();
        _viewModel?.Dispose();
        Shutdown();
    }

    protected override void OnSessionEnding(SessionEndingCancelEventArgs e)
    {
        QuitCompletely();
        base.OnSessionEnding(e);
    }
}
