using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using KPAttendance.Core.PayPeriod;
using KPAttendance.Windows.ViewModels;

namespace KPAttendance.Windows.Views;

public partial class PayPeriodView : UserControl
{
    public PayPeriodView()
    {
        InitializeComponent();
    }

    private void OnPrevPeriodClick(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) vm.StepPayPeriod(-1);
    }

    private void OnNextPeriodClick(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) vm.StepPayPeriod(1);
    }

    private void OnJumpCurrentPeriodClick(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) vm.JumpToCurrentPayPeriod();
    }

    private async void OnSyncPayPeriodClick(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) await vm.SyncPayPeriodAsync();
    }

    private void OnConnectEsproClick(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) vm.TriggerConnectEspro();
    }

    private void OnLogoutBrowserClick(object sender, RoutedEventArgs e)
    {
        Process.Start(new ProcessStartInfo("https://kp.christuniversity.in/KnowledgePro/LogoutAction.do?method=logout")
        {
            UseShellExecute = true
        });
    }

    private void OnResetSimClick(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) vm.ClearPlannedLeaves();
    }

    private void OnSimFullMinus(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) vm.SimFullLeaves--;
    }

    private void OnSimFullPlus(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) vm.SimFullLeaves++;
    }

    private void OnSimHalfMinus(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) vm.SimHalfLeaves--;
    }

    private void OnSimHalfPlus(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm) vm.SimHalfLeaves++;
    }

    private void OnRowMenuButtonClick(object sender, RoutedEventArgs e)
    {
        if (DataContext is not MainViewModel vm) return;
        if (sender is not FrameworkElement btn || btn.DataContext is not PayPeriodDayRowItem row) return;

        var menu = new ContextMenu();
        bool needSep = false;

        if (row.IsFutureOrToday)
        {
            var clearItem = new MenuItem { Header = "Clear Planned Leave" };
            clearItem.Click += (_, _) => vm.SetPlannedOverride(PlannedDayOverride.None, row.DateString);
            menu.Items.Add(clearItem);

            var fullLeaveItem = new MenuItem
            {
                Header = $"Plan Full Leave (-{(!row.IsSaturday || row.IsFullDaySaturday ? "1.0" : "0.5")})"
            };
            fullLeaveItem.Click += (_, _) => vm.SetPlannedOverride(PlannedDayOverride.PlannedFullLeave, row.DateString);
            menu.Items.Add(fullLeaveItem);

            if (row.CanPlanHalfLeave)
            {
                var halfLeaveItem = new MenuItem { Header = "Plan Half-Day Leave (-0.5)" };
                halfLeaveItem.Click += (_, _) => vm.SetPlannedOverride(PlannedDayOverride.PlannedHalfLeave, row.DateString);
                menu.Items.Add(halfLeaveItem);
            }
            needSep = true;
        }

        if (row.CanToggleHalfDayCredit)
        {
            if (needSep) menu.Items.Add(new Separator());
            var halfCredit = new MenuItem { Header = row.HalfDayCreditLabel };
            halfCredit.Click += (_, _) => vm.ToggleHalfDayCredit(row.DateString);
            menu.Items.Add(halfCredit);
            needSep = true;
        }

        if (row.IsSaturday)
        {
            if (needSep) menu.Items.Add(new Separator());
            var satFullItem = new MenuItem { Header = row.FullDaySaturdayToggleLabel };
            satFullItem.Click += (_, _) => vm.ToggleSaturdayFullDay(row.DateString);
            menu.Items.Add(satFullItem);
            needSep = true;
        }

        if (row.IsThirdSaturday)
        {
            if (needSep) menu.Items.Add(new Separator());
            var satItem = new MenuItem { Header = row.ThirdSatToggleLabel };
            satItem.Click += (_, _) => vm.ToggleThirdSaturdayWorking(row.DateString);
            menu.Items.Add(satItem);
            needSep = true;
        }

        if (row.CanToggleHoliday)
        {
            if (needSep) menu.Items.Add(new Separator());
            var holItem = new MenuItem { Header = row.HolidayToggleLabel };
            holItem.Click += (_, _) => vm.ToggleHoliday(row.DateString);
            menu.Items.Add(holItem);
        }
        else if (row.CanAddCustomHoliday)
        {
            if (needSep) menu.Items.Add(new Separator());
            var addHol = new MenuItem { Header = "Mark as Campus / Local Holiday" };
            addHol.Click += (_, _) => vm.AddCustomHoliday(row.Date.Date, "Campus / Local Holiday");
            menu.Items.Add(addHol);
        }

        menu.PlacementTarget = btn;
        menu.IsOpen = true;
    }

    private void OnToggleHolidayClick(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm && sender is FrameworkElement el && el.Tag is string dateStr)
        {
            vm.ToggleHoliday(dateStr);
        }
    }

    private void OnRemoveCustomHolidayClick(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm && sender is FrameworkElement el && el.Tag is string dateStr)
        {
            vm.RemoveCustomHoliday(dateStr);
        }
    }

    private void OnAddCustomHolidayClick(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm)
        {
            vm.AddCustomHoliday(vm.NewHolidayDate, vm.NewHolidayName);
        }
    }

    private void OnResetHolidaysClick(object sender, RoutedEventArgs e)
    {
        if (DataContext is MainViewModel vm)
        {
            vm.ResetHolidaysToGazettedOnly();
        }
    }
}
