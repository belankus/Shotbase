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
    [DllImport("user32.dll",CharSet=CharSet.Unicode)]
    static extern bool SetProp(IntPtr hwnd,string name,IntPtr value);
    public App() => InitializeComponent();
    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        if(HandleCaptureNotification(Environment.GetCommandLineArgs()))return;
        Gallery.PrepareQuickStart();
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
        // The tray uses the profile-specific marker to identify the existing UI.
        SetProp(WinRT.Interop.WindowNative.GetWindowHandle(window),Agent.Pipe,new IntPtr(1));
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
        var argv=Environment.GetCommandLineArgs();
        int command=Array.IndexOf(argv,"saved")>=0?5:Array.IndexOf(argv,"quick")>=0?4:
            Array.IndexOf(argv,"settings")>=0?1:0;
        if(command==0)window.QueueQuickStart();
        Handle(command);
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
