using System;
using System.IO;
using System.Threading.Tasks;
using Microsoft.Windows.AppNotifications;
using Microsoft.Windows.AppNotifications.Builder;
using Microsoft.Windows.AppLifecycle;

namespace Shotbase;

public partial class App
{
    const string CaptureNotificationPath="capturePath";
    enum NotificationResult { Sent, Failed, Suppressed }

    bool HandleCaptureNotification(string[] args)
    {
        int send=Array.IndexOf(args,"--notify-screenshot");
        if(send>=0) {
            Environment.ExitCode=(int)(send+1<args.Length?ShowCaptureNotification(args[send+1]):NotificationResult.Failed);
            Exit();
            return true;
        }
#if DEBUG
        int verify=Array.IndexOf(args,"--verify-screenshot-notification");
        if(verify>=0) {
            VerifyCaptureNotification(verify+1<args.Length?args[verify+1]:null);
            return true;
        }
#endif
        if(!Array.Exists(args,arg=>arg.StartsWith("----AppNotificationActivated:",StringComparison.Ordinal)))return false;
        OpenCaptureNotification();
        return true;
    }

    static bool IsCapturePath(string path) =>
        !string.IsNullOrEmpty(path) && Path.IsPathFullyQualified(path) &&
        string.Equals(Path.GetExtension(path),".png",StringComparison.OrdinalIgnoreCase);

    static void RegisterNotifications(AppNotificationManager manager)
    {
        if(Startup.Packaged)manager.Register();
        else manager.Register("Shotbase",new Uri(Path.Combine(AppContext.BaseDirectory,"Assets","shotbase.png")));
    }

    static string CaptureTag(string path) =>
        Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(path)))[..16];

    static NotificationResult ShowCaptureNotification(string path)
    {
        if(!IsCapturePath(path) || !File.Exists(path))return NotificationResult.Failed;
        try {
            if(!AppNotificationManager.IsSupported())return NotificationResult.Failed;
            var manager=AppNotificationManager.Default;
            RegisterNotifications(manager);
            try {
                var setting=manager.Setting;
                if(setting==AppNotificationSetting.Unsupported)return NotificationResult.Failed;
                if(setting!=AppNotificationSetting.Enabled)return NotificationResult.Suppressed;
                var toast=new AppNotificationBuilder()
                    .AddArgument(CaptureNotificationPath,path)
                    .AddText("Screenshot saved")
                    .AddText(Path.GetFileName(path))
                    .SetInlineImage(new Uri(path),AppNotificationImageCrop.Default,"Saved screenshot preview")
                    .AddButton(new AppNotificationButton("Open in Shotbase").AddArgument(CaptureNotificationPath,path))
                    .MuteAudio()
                    .BuildNotification();
                toast.Tag=CaptureTag(path);
                manager.Show(toast);
                return toast.Id!=0?NotificationResult.Sent:NotificationResult.Failed;
            }
            finally { manager.Unregister(); }
        }
        catch(Exception ex) {
            System.Diagnostics.Trace.TraceWarning("Could not show screenshot notification: {0}",ex.Message);
            return NotificationResult.Failed;
        }
    }

#if DEBUG
    async void VerifyCaptureNotification(string path)
    {
        Environment.ExitCode=1;
        try {
            if(!IsCapturePath(path) || !AppNotificationManager.IsSupported())return;
            var manager=AppNotificationManager.Default;
            RegisterNotifications(manager);
            try {
                var tag=CaptureTag(path);
                for(int attempt=0;attempt<20;attempt++){
                    foreach(var notification in await manager.GetAllAsync()){
                        if(notification.Tag==tag){Environment.ExitCode=0;return;}
                    }
                    await Task.Delay(100);
                }
            }
            finally { manager.Unregister(); }
        }
        catch(Exception ex) {
            System.Diagnostics.Trace.TraceWarning("Could not verify screenshot notification: {0}",ex.Message);
        }
        finally { Exit(); }
    }
#endif

    async void OpenCaptureNotification()
    {
        try {
            var manager=AppNotificationManager.Default;
            RegisterNotifications(manager);
            try {
                // The first COM activation is delivered as startup data rather than an event.
                var launch=AppInstance.GetCurrent().GetActivatedEventArgs();
                if(launch.Kind==ExtendedActivationKind.AppNotification &&
                    launch.Data is AppNotificationActivatedEventArgs notification &&
                    notification.Arguments.TryGetValue(CaptureNotificationPath,out var path) &&
                    IsCapturePath(path))
                    await Agent.OpenCaptureNotification(path);
            }
            finally { manager.Unregister(); }
        }
        catch(Exception ex) {
            System.Diagnostics.Trace.TraceWarning("Could not open screenshot notification: {0}",ex.Message);
        }
        finally { Exit(); }
    }
}
