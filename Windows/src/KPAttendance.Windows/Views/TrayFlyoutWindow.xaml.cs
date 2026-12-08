using System.Windows;
using KPAttendance.Windows.ViewModels;

namespace KPAttendance.Windows.Views;

public partial class TrayFlyoutWindow : Window
{
    private readonly MainViewModel _viewModel;

    public TrayFlyoutWindow(MainViewModel viewModel)
    {
        _viewModel = viewModel;
        DataContext = viewModel;
        InitializeComponent();
    }

    private void OnWindowDeactivated(object? sender, EventArgs e)
    {
        if (IsVisible)
        {
            Hide();
        }
    }

    private async void OnSyncClick(object sender, RoutedEventArgs e) =>
        await _viewModel.RefreshAllAsync();

    private void OnOpenDashboardClick(object sender, RoutedEventArgs e)
    {
        Hide();
        _viewModel.TriggerOpenDashboard();
    }

    private void OnOpenSettingsClick(object sender, RoutedEventArgs e)
    {
        Hide();
        _viewModel.SelectedSection = DashboardSection.Settings;
        _viewModel.TriggerOpenDashboard();
    }

    private void OnQuitClick(object sender, RoutedEventArgs e)
    {
        Hide();
        _viewModel.TriggerQuit();
    }
}
