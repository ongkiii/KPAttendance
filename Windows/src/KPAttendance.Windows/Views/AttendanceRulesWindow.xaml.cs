using System.Windows;
using KPAttendance.Core.Formatting;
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
        if (e.PropertyName is
            nameof(MainViewModel.WinterTimingsEnabled) or
            nameof(MainViewModel.SettingsTimingsCaption) or
            nameof(MainViewModel.WeekdayMinutes) or
            nameof(MainViewModel.SaturdayMinutes) or
            nameof(MainViewModel.HalfDayMinutes) or
            null)
        {
            RefreshDetails();
        }
    }

    private void RefreshDetails()
    {
        var p = _viewModel.Policy;
        var fullDur = TimeFormatting.Hms(p.WeekdayTargetSeconds);
        var halfDur = TimeFormatting.Hms(p.HalfDayTargetSeconds);
        var satDur = TimeFormatting.Hms(p.SaturdayTargetSeconds);

        FullDayDetail.Text = $"{fullDur} hours on campus. Sign-In: {p.MorningStartDisplay} – {p.MorningCutoffDisplay}, Sign-Out: {p.FullDayOutWindowDisplay} (counting starts at {p.MorningStartDisplay}).";
        ForenoonDetail.Text = $"Sign-in window {p.MorningStartDisplay} – {p.MorningCutoffDisplay} (counting starts at {p.MorningStartDisplay}). Requires {halfDur} hours on campus.";
        AfternoonDetail.Text = $"Sign in before {p.AfternoonStartDisplay} and log {halfDur} hours. Afternoon working hours begin counting at {p.AfternoonStartDisplay}.";
        SaturdayDetail.Text = $"Sign-In before {p.MorningCutoffDisplay} (counting starts at {p.MorningStartDisplay}) and complete {satDur} hours (or switch to Full Day in Logs).";
    }

    private void OnDoneClick(object sender, RoutedEventArgs e) => Close();
}
