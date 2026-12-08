using System.Threading;
using KPAttendance.Core.Network;
using KPAttendance.Windows.Interop;

namespace KPAttendance.Windows;

internal static class Program
{
    private const string MutexName = "KPAttendance_Windows_SingleInstance_Mutex";
    private const string ActivateEventName = "KPAttendance_Windows_ActivateDashboard_Event";

    [STAThread]
    private static void Main(string[] args)
    {
        using var mutex = new Mutex(initiallyOwned: true, MutexName, out bool isFirstInstance);
        using var activateEvent = new EventWaitHandle(
            initialState: false,
            mode: EventResetMode.AutoReset,
            ActivateEventName);

        if (!isFirstInstance)
        {
            activateEvent.Set();
            return;
        }

        try
        {
            _ = NativeMethods.SetCurrentProcessExplicitAppUserModelID(AppMetadata.AppUserModelId);
        }
        catch
        {
        }

        bool startInBackground = args.Any(a =>
            string.Equals(a, "--background", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(a, "-background", StringComparison.OrdinalIgnoreCase));

        var app = new App(startInBackground, activateEvent);
        app.InitializeComponent();
        app.Run();
    }
}
