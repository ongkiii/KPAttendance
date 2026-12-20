using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using KPAttendance.Core.Models;
using KPAttendance.Core.Network;
using KPAttendance.Core.PayPeriod;
using KPAttendance.Windows.ViewModels;

namespace KPAttendance.Windows.Views;

public partial class SettingsView : UserControl
{
    public sealed record TrayOption(TrayDisplayMode Mode, string Label);
    public sealed record RefreshOption(int Minutes, string Label);
    public sealed record PayCycleOption(int Day, string Label);

    public SettingsView()
    {
        InitializeComponent();

        TrayDisplayCombo.ItemsSource = new TrayOption[]
        {
            new(TrayDisplayMode.ElapsedAndRemaining, TrayDisplayMode.ElapsedAndRemaining.Title()),
            new(TrayDisplayMode.ElapsedOnly, TrayDisplayMode.ElapsedOnly.Title()),
            new(TrayDisplayMode.Compact, TrayDisplayMode.Compact.Title())
        };

        RefreshIntervalCombo.ItemsSource = new RefreshOption[]
        {
            new(5, "Every 5 minutes"),
            new(10, "Every 10 minutes"),
            new(15, "Every 15 minutes"),
            new(30, "Every 30 minutes"),
            new(0, "Manual only")
        };

        PayCycleCombo.ItemsSource = Enumerable.Range(1, 28)
            .Select(day =>
            {
                string range = PayPeriodIdentifier.FormatCycleRange(day);
                string tag = day switch
                {
                    28 => " • Default (Christ NCR)",
                    21 => " • Bangalore (BGR)",
                    1 => " • Calendar Month",
                    _ => string.Empty
                };
                return new PayCycleOption(day, $"{range}{tag}");
            })
            .ToArray();
    }

    private void OnWeekdayMinus(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) vm.WeekdayMinutes -= 15;
    }

    private void OnWeekdayPlus(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) vm.WeekdayMinutes += 15;
    }

    private void OnSaturdayMinus(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) vm.SaturdayMinutes -= 15;
    }

    private void OnSaturdayPlus(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) vm.SaturdayMinutes += 15;
    }

    private void OnHalfDayMinus(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) vm.HalfDayMinutes -= 15;
    }

    private void OnHalfDayPlus(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) vm.HalfDayMinutes += 15;
    }

    private void OnMorningStartMinus(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) vm.AdjustMorningStartMinutes(-15);
    }

    private void OnMorningStartPlus(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) vm.AdjustMorningStartMinutes(15);
    }

    private void OnMorningCutoffMinus(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) vm.AdjustMorningCutoffMinutes(-15);
    }

    private void OnMorningCutoffPlus(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) vm.AdjustMorningCutoffMinutes(15);
    }

    private void OnAfternoonStartMinus(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) vm.AdjustAfternoonStartMinutes(-15);
    }

    private void OnAfternoonStartPlus(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) vm.AdjustAfternoonStartMinutes(15);
    }

    private void OnTimeBoxKeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Enter && sender is TextBox tb)
        {
            tb.GetBindingExpression(TextBox.TextProperty)?.UpdateSource();
        }
    }

    private void OnResetPolicyClick(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) vm.ResetPolicyDefaults();
    }

    private void OnCyclePreset28Click(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) vm.SetPayCycleStartDay(28);
    }

    private void OnCyclePreset21Click(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) vm.SetPayCycleStartDay(21);
    }

    private void OnCyclePreset1Click(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) vm.SetPayCycleStartDay(1);
    }

    private void OnResetWidgetPosClick(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) vm.ResetWidgetPosition();
    }

    private async void OnReleaseSessionClick(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) await vm.ReleasePortalSessionAsync();
    }

    private async void OnSignOutClick(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) await vm.SignOutAsync();
    }

    private void OnConnectEsproClick(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) vm.TriggerConnectEspro();
    }

    private void OnDisconnectEsproClick(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) vm.ClearEsproSession();
    }

    private async void OnCheckUpdatesClick(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) await vm.CheckForUpdatesAsync(force: true);
    }

    private void OnDownloadInstallerClick(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm && !string.IsNullOrWhiteSpace(vm.WindowsDownloadUrl))
        {
            OpenUrl(vm.WindowsDownloadUrl);
        }
    }

    private void OnOpenReleasesClick(object sender, RoutedEventArgs e) => OpenUrl(AppMetadata.ReleasesUrl);
    private void OnOpenRepoClick(object sender, RoutedEventArgs e) => OpenUrl(AppMetadata.RepoUrl);

    private static void OpenUrl(string url)
    {
        Process.Start(new ProcessStartInfo(url) { UseShellExecute = true });
    }
}
