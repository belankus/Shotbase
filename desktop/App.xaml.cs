using Microsoft.UI.Xaml;
using System;
using System.Threading;
using System.Runtime.InteropServices;
namespace Shotbase;

public partial class App : Application
{
    Gallery window;
    [DllImport("user32.dll")]
    static extern bool SetForegroundWindow(IntPtr hwnd);
    public App() => InitializeComponent();
    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        if(Array.IndexOf(Environment.GetCommandLineArgs(),"--tray")>=0 ||
            (Startup.UseTask && Microsoft.Windows.AppLifecycle.AppInstance.GetCurrent().GetActivatedEventArgs()?.Kind
                == Microsoft.Windows.AppLifecycle.ExtendedActivationKind.StartupTask))
        {
            Agent.StartTray();
            Exit();
            return;
        }
        // The activation event also claims the single UI slot for this profile.
        var open = new EventWaitHandle(false, EventResetMode.AutoReset, Agent.Pipe+"-open", out bool first);
        if (!first)
        {
            if(Array.IndexOf(Environment.GetCommandLineArgs(),"saved")>=0){
                using var saved=Signal("saved");
                saved.Set();
            }else open.Set();
            open.Dispose();
            Exit();
            return;
        }
        var commands = new[] {open, Signal("settings"), Signal("refresh"), Signal("quit"), Signal("quick"), Signal("saved")};
        window = new Gallery();
        var queue = window.DispatcherQueue;
        var listener = new Thread(() =>
        {
            while (true)
            {
                int command = WaitHandle.WaitAny(commands);
                if (!queue.TryEnqueue(() => Handle(command)) || command == 3) break;
            }
        }) {IsBackground=true, Name="Shotbase tray events"};
        listener.Start();
        window.Activate();
        if (Array.IndexOf(Environment.GetCommandLineArgs(),"settings") >= 0)
            window.Settings();
        if(Array.IndexOf(Environment.GetCommandLineArgs(),"quick")>=0)window.QuickSearch();
        if(Array.IndexOf(Environment.GetCommandLineArgs(),"saved")>=0)window.OpenSaved();
    }

    static EventWaitHandle Signal(string name) =>
        new(false,EventResetMode.AutoReset,Agent.Pipe+"-"+name);

    void Handle(int command)
    {
        if (command == 3) { window.Close(); return; }
        if (command == 2) { window.Rescan(); return; }
        if (window.AppWindow.Presenter is Microsoft.UI.Windowing.OverlappedPresenter p
            && p.State == Microsoft.UI.Windowing.OverlappedPresenterState.Minimized)
            p.Restore();
        window.Activate();
        SetForegroundWindow(WinRT.Interop.WindowNative.GetWindowHandle(window));
        if (command == 1) window.Settings();
        if (command == 4) window.QuickSearch();
        if (command == 5) window.OpenSaved();
    }
}
