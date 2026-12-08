using System.Diagnostics;
using System.IO;
using System.Text.Json;
using System.Windows;
using System.Windows.Threading;
using KPAttendance.Core.Formatting;
using KPAttendance.Core.Network;
using KPAttendance.Core.Storage;
using KPAttendance.Windows.ViewModels;
using Microsoft.Web.WebView2.Core;

namespace KPAttendance.Windows.Views;

public partial class EsproWebSignInWindow : Window
{
    private const string InspectionJs = """
        (() => {
          try {
            const clean = (v) => (!v || v === 'null' || v === 'undefined') ? '' : String(v).trim();
            const token = clean(localStorage.getItem('token') || sessionStorage.getItem('token'));
            const refreshToken = clean(localStorage.getItem('refreshToken') || sessionStorage.getItem('refreshToken'));
            const isLoggedIn = clean(sessionStorage.getItem('isLoggedIn')) === 'true';
            const campusIds = clean(localStorage.getItem('campusIds') || sessionStorage.getItem('campusIds')) || '2';
            const loginId = clean(localStorage.getItem('loginId') || sessionStorage.getItem('loginId'));
            const userName = clean(localStorage.getItem('userName'));
            if (token.length > 20 && refreshToken.length > 10 && (isLoggedIn || userName.length > 0 || loginId.length > 0)) {
              return JSON.stringify({ token, refreshToken, campusIds, loginId, userName });
            }
          } catch (e) {}
          return '';
        })();
        """;

    private readonly MainViewModel _viewModel;
    private readonly DispatcherTimer _pollTimer;
    private bool _captured;

    public EsproWebSignInWindow(MainViewModel viewModel)
    {
        _viewModel = viewModel;
        InitializeComponent();

        _pollTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(700) };
        _pollTimer.Tick += async (_, _) => await PollSessionAsync();

        Loaded += async (_, _) => await InitializeWebViewAsync();
        Closed += (_, _) => _pollTimer.Stop();
    }

    private async Task InitializeWebViewAsync()
    {
        try
        {
            var userDataDir = Path.Combine(Path.GetTempPath(), "KPAttendance-ESPro-WebView2");
            Directory.CreateDirectory(userDataDir);
            var env = await CoreWebView2Environment.CreateAsync(null, userDataDir);
            await EsproWebView.EnsureCoreWebView2Async(env);

            EsproWebView.CoreWebView2.CookieManager.DeleteAllCookies();
            EsproWebView.CoreWebView2.NavigationStarting += (_, _) =>
                Dispatcher.Invoke(() => LoadingBadge.Visibility = Visibility.Visible);
            EsproWebView.CoreWebView2.NavigationCompleted += (_, _) =>
                Dispatcher.Invoke(() => LoadingBadge.Visibility = Visibility.Collapsed);

            EsproWebView.Source = new Uri(EsproClient.PortalUrl);
            _pollTimer.Start();
        }
        catch (Exception ex)
        {
            LoadingBadge.Visibility = Visibility.Collapsed;
            EsproWebView.Visibility = Visibility.Collapsed;
            RuntimeErrorDetail.Text =
                $"Could not initialize Edge WebView2 ({ex.Message}). Install Microsoft Edge WebView2 Evergreen Runtime to sign in interactively.";
            RuntimeErrorOverlay.Visibility = Visibility.Visible;
        }
    }

    private async Task PollSessionAsync()
    {
        if (_captured || EsproWebView.CoreWebView2 is null) return;

        try
        {
            var rawResult = await EsproWebView.ExecuteScriptAsync(InspectionJs);
            if (string.IsNullOrWhiteSpace(rawResult) || rawResult is "null" or "\"\"") return;

            var jsonString = JsonSerializer.Deserialize<string>(rawResult);
            if (string.IsNullOrWhiteSpace(jsonString)) return;

            using var doc = JsonDocument.Parse(jsonString);
            var root = doc.RootElement;

            var token = root.TryGetProperty("token", out var tProp) ? tProp.GetString()?.Trim() : null;
            var refreshToken = root.TryGetProperty("refreshToken", out var rtProp) ? rtProp.GetString()?.Trim() : null;
            if (string.IsNullOrEmpty(token) || string.IsNullOrEmpty(refreshToken)) return;

            _captured = true;
            _pollTimer.Stop();
            StatusTextBlock.Text = "ESPro session captured. Encrypting and saving…";

            var campusIds = root.TryGetProperty("campusIds", out var cProp) ? cProp.GetString()?.Trim() : "2";
            var loginId = root.TryGetProperty("loginId", out var lProp) ? lProp.GetString()?.Trim() : string.Empty;
            var userName = root.TryGetProperty("userName", out var uProp) ? uProp.GetString()?.Trim() : string.Empty;

            var session = new EsproSession(
                Token: token,
                RefreshToken: refreshToken,
                CampusIds: string.IsNullOrEmpty(campusIds) ? "2" : campusIds,
                LoginId: loginId ?? string.Empty,
                UserName: userName ?? string.Empty,
                CapturedAt: IstTime.Now);

            await _viewModel.SaveEsproSessionAsync(session);
            Close();
        }
        catch
        {
        }
    }

    private void OnCancelClick(object sender, RoutedEventArgs e) => Close();

    private void OnDownloadWebView2Click(object sender, RoutedEventArgs e)
    {
        Process.Start(new ProcessStartInfo("https://developer.microsoft.com/en-us/microsoft-edge/webview2/#download-section")
        {
            UseShellExecute = true
        });
    }
}
