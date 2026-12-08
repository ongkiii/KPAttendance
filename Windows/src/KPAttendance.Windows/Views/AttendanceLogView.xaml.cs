using System.Windows;
using System.Windows.Controls;
using KPAttendance.Windows.ViewModels;

namespace KPAttendance.Windows.Views;

public partial class AttendanceLogView : UserControl
{
    public AttendanceLogView()
    {
        InitializeComponent();
    }

    private void OnClearSearchClick(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm)
        {
            vm.LogSearchText = string.Empty;
        }
    }
}
