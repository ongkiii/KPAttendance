using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using KPAttendance.Core.Models;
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

    private void OnToggleSaturdayChipClick(object sender, RoutedEventArgs e)
    {
        if (DataContext is not MainViewModel vm) return;
        if (sender is not FrameworkElement el || el.DataContext is not DayRowItem row || !row.IsSaturday) return;

        var next = row.CurrentMode == DayScheduleMode.FullDay ? DayScheduleMode.Standard : DayScheduleMode.FullDay;
        vm.SetMode(next, row.SourceDay);
    }

    private void OnRowModeMenuClick(object sender, RoutedEventArgs e)
    {
        if (DataContext is not MainViewModel vm) return;
        if (sender is not FrameworkElement btn || btn.DataContext is not DayRowItem row || !row.CanSelectMode) return;

        var menu = new ContextMenu();
        if (row.IsSaturday)
        {
            AddModeItem(menu, row.SatDefaultMenuLabel, DayScheduleMode.Standard, row, vm);
            AddModeItem(menu, row.SatFullDayMenuLabel, DayScheduleMode.FullDay, row, vm);
        }
        else
        {
            AddModeItem(menu, "Full Day", DayScheduleMode.Standard, row, vm);
            AddModeItem(menu, "Forenoon (4h)", DayScheduleMode.ForenoonHalfDay, row, vm);
            AddModeItem(menu, "Afternoon (4h)", DayScheduleMode.AfternoonHalfDay, row, vm);
        }

        menu.PlacementTarget = btn;
        menu.Placement = PlacementMode.Bottom;
        menu.IsOpen = true;
    }

    private static void AddModeItem(
        ContextMenu menu,
        string header,
        DayScheduleMode targetMode,
        DayRowItem row,
        MainViewModel vm)
    {
        var item = new MenuItem
        {
            Header = header,
            IsCheckable = true,
            IsChecked = row.CurrentMode == targetMode
        };
        item.Click += (_, _) => vm.SetMode(targetMode, row.SourceDay);
        menu.Items.Add(item);
    }
}
