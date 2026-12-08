using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using KPAttendance.Windows.ViewModels;

namespace KPAttendance.Windows.Views;

public partial class OverviewView : UserControl
{
    public OverviewView()
    {
        InitializeComponent();
    }

    private async void OnRetryClick(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm)
        {
            await vm.RefreshAllAsync();
        }
    }

    private void OnConnectEsproClick(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm)
        {
            vm.TriggerConnectEspro();
        }
    }

    private void OnLogoutBrowserClick(object sender, RoutedEventArgs e)
    {
        Process.Start(new ProcessStartInfo("https://kp.christuniversity.in/KnowledgePro/LogoutAction.do?method=logout")
        {
            UseShellExecute = true
        });
    }
}
