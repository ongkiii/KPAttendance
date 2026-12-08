using System.Windows;
using KPAttendance.Windows.ViewModels;

namespace KPAttendance.Windows.Views;

public partial class AttendanceRulesWindow : Window
{
    private readonly MainViewModel _viewModel;

    public AttendanceRulesWindow(MainViewModel viewModel)
    {
        _viewModel = viewModel;
        DataContext = viewModel;
        InitializeComponent();
        RefreshDetails();
        _viewModel.PropertyChanged += OnViewModelPropertyChanged;
        Closed += (_, _) => _viewModel.PropertyChanged -= OnViewModelPropertyChanged;
    }

    private void OnViewModelPropertyChanged(object? sender, System.ComponentModel.PropertyChangedEventArgs e)
    {
        if (e.PropertyName is nameof(MainViewModel.WinterTimingsEnabled) or null)
        {
            RefreshDetails();
        }
    }

    private void RefreshDetails()
    {
        if (_viewModel.WinterTimingsEnabled)
        {
            FullDayDetail.Text = "07:00:00 hours on campus. Winter Sign-In: 08:45 AM – 10:15 AM, Sign-Out: 03:45 PM – 05:15 PM (counting starts at 08:45 AM).";
            ForenoonDetail.Text = "Sign-in window 08:45 AM – 10:15 AM (counting starts at 08:45 AM). Requires 04:00:00 hours on campus.";
            AfternoonDetail.Text = "Sign in before 13:15 (1:15 PM) and log 04:00:00 hours. Afternoon working hours begin counting at 1:15 PM.";
            SaturdayDetail.Text = "Winter Sign-In: 08:45 AM – 10:15 AM (counting starts at 08:45 AM) and complete 04:00:00 hours.";
        }
        else
        {
            FullDayDetail.Text = "07:00:00 hours on campus. Regular Sign-In: 07:45 AM – 09:15 AM, Sign-Out: 02:45 PM – 04:15 PM (counting starts at 07:45 AM).";
            ForenoonDetail.Text = "Sign-in window 07:45 AM – 09:15 AM (counting starts at 07:45 AM). Requires 04:00:00 hours on campus.";
            AfternoonDetail.Text = "Sign in before 12:15 PM and log 04:00:00 hours. Afternoon working hours begin counting at 12:15 PM.";
            SaturdayDetail.Text = "Regular Sign-In before 09:15 AM (counting starts at 07:45 AM) and complete 04:00:00 hours.";
        }
    }

    private void OnDoneClick(object sender, RoutedEventArgs e) => Close();
}
