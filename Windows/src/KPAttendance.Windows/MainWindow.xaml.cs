using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using KPAttendance.Windows.ViewModels;
using KPAttendance.Windows.Views;
using Microsoft.Win32;

namespace KPAttendance.Windows;

public partial class MainWindow : Window
{
    private static readonly string[] MonthSymbols =
    [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December"
    ];

    private readonly MainViewModel _viewModel;
    private readonly Func<bool> _shouldAllowClose;

    public MainWindow(MainViewModel viewModel, Func<bool> shouldAllowClose)
    {
        _viewModel = viewModel;
        _shouldAllowClose = shouldAllowClose;
        DataContext = viewModel;
        InitializeComponent();

        PreviewKeyDown += OnPreviewKeyDown;
    }

    protected override void OnClosing(CancelEventArgs e)
    {
        if (!_shouldAllowClose())
        {
            e.Cancel = true;
            Hide();
            return;
        }
        base.OnClosing(e);
    }

    private async void OnPreviewKeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.R && Keyboard.Modifiers == ModifierKeys.Control && _viewModel.HasSavedCredentials)
        {
            e.Handled = true;
            await _viewModel.RefreshAllAsync();
        }
    }

    private async void OnPrevMonthClick(object sender, RoutedEventArgs e) =>
        await _viewModel.StepMonthAsync(-1);

    private async void OnNextMonthClick(object sender, RoutedEventArgs e) =>
        await _viewModel.StepMonthAsync(1);

    private async void OnTodayMonthClick(object sender, RoutedEventArgs e) =>
        await _viewModel.JumpToCurrentMonthAsync();

    private void OnMonthMenuClick(object sender, RoutedEventArgs e)
    {
        var menu = new ContextMenu();
        for (int year = 2027; year >= 2020; year--)
        {
            int y = year;
            var yearItem = new MenuItem { Header = y.ToString() };
            for (int month = 1; month <= 12; month++)
            {
                int m = month;
                var monthItem = new MenuItem { Header = MonthSymbols[m - 1] };
                monthItem.Click += async (_, _) => await _viewModel.SelectMonthAsync(y, m);
                yearItem.Items.Add(monthItem);
            }
            menu.Items.Add(yearItem);
        }

        menu.PlacementTarget = MonthPickerBtn;
        menu.IsOpen = true;
    }

    private void OnAttendanceInfoClick(object sender, RoutedEventArgs e)
    {
        var win = new AttendanceRulesWindow(_viewModel) { Owner = this };
        win.ShowDialog();
    }

    private void OnExportCsvClick(object sender, RoutedEventArgs e)
    {
        var dlg = new SaveFileDialog
        {
            Filter = "CSV files (*.csv)|*.csv|All files (*.*)|*.*",
            DefaultExt = ".csv",
            FileName = _viewModel.DefaultCsvFilename
        };
        if (dlg.ShowDialog(this) == true)
        {
            File.WriteAllText(dlg.FileName, _viewModel.ExportSelectedMonthCsv());
        }
    }

    private void OnOpenPortalClick(object sender, RoutedEventArgs e)
    {
        Process.Start(new ProcessStartInfo(
            "https://kp.christuniversity.in/KnowledgePro/empViewMyAttendance.do?method=viewMyAttendance&viewEmpAttendance=false&menuName=View%20My%20Attendance&menuId=502&flag=false&otpRequired=null&otpInstance=null")
        {
            UseShellExecute = true
        });
    }

    private async void OnRefreshClick(object sender, RoutedEventArgs e) =>
        await _viewModel.RefreshAllAsync();
}
