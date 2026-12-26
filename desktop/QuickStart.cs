using System;
using System.IO;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace Shotbase;

public sealed partial class Gallery
{
    static string QuickStartPending => Path.Combine(Agent.Home,"quick-start.pending");
    static string QuickStartSeen => Path.Combine(Agent.Home,"quick-start.seen");
    bool quickStartOpen;
    bool quickStartCaptureDisabled;

    internal static void PrepareQuickStart()
    {
        // Record a new profile before tray startup can create its library.
        try {
            if(File.Exists(QuickStartPending) || File.Exists(QuickStartSeen) ||
                File.Exists(Path.Combine(Agent.Home,"library.db")))return;
            Directory.CreateDirectory(Agent.Home);
            using var pending=File.Open(QuickStartPending,FileMode.OpenOrCreate,FileAccess.Write);
        }
        catch(IOException) { }
        catch(UnauthorizedAccessException) { }
    }

    internal void QueueQuickStart()
    {
        if(File.Exists(QuickStartSeen) || !File.Exists(QuickStartPending))return;
        Root.Loaded+=OnQuickStartLoaded;
    }

    void OnQuickStartLoaded(object sender,RoutedEventArgs e)
    {
        Root.Loaded-=OnQuickStartLoaded;
        DispatcherQueue.TryEnqueue(()=> {
            if(!closing && !InSettings && Viewer.Visibility!=Visibility.Visible)OpenQuickStart(true);
        });
    }

    void ShowQuickStart(object sender,RoutedEventArgs e)
    {
        LeaveSettings();
        OpenQuickStart(false);
    }

    async void OpenQuickStart(bool firstRun)
    {
        if(quickStartOpen || Root.XamlRoot==null)return;
        CaptureQuickTip.IsOpen=false;
        quickStartOpen=true;
        try {
            var welcome=new ContentDialog {
                XamlRoot=Root.XamlRoot,
                Title="Welcome to Shotbase",
                Content=new TextBlock {
                    Text="Take a screenshot or add a folder to browse screenshots you already have.",
                    TextWrapping=TextWrapping.Wrap
                },
                PrimaryButtonText="Try capture",
                SecondaryButtonText="Add folder",
                CloseButtonText="Not now",
                DefaultButton=ContentDialogButton.Primary
            };
            var result=await welcome.ShowAsync();
            if(closing)return;
            if(firstRun) {
                try {
                    File.WriteAllText(QuickStartSeen,"1");
                    File.Delete(QuickStartPending);
                }
                catch(Exception ex) when(ex is IOException or UnauthorizedAccessException) {
                    ReportError("Could not save quick start progress. "+ex.Message);
                }
            }
            if(result==ContentDialogResult.Primary)DispatcherQueue.TryEnqueue(ShowCaptureTip);
            if(result==ContentDialogResult.Secondary)AddFolder(GalleryAdd,null);
        }
        finally { quickStartOpen=false; }
    }

    void ShowCaptureTip()
    {
        if(closing || InSettings || Viewer.Visibility==Visibility.Visible)return;
        var state=CaptureEnabled.IsChecked==true?Agent.RefreshCapture():0;
        bool canCapture=state>0;
        quickStartCaptureDisabled=state==0;
        CaptureQuickTip.Subtitle=state switch {
            3=>$"Press Ctrl+Shift+{(CaptureShortcut.SelectedIndex==1?"5":"4")} to select an area. Then select Save.",
            1=>"You can also select Take screenshot from the Shotbase tray menu.",
            2=>"The shortcut is unavailable. Start capture here or from the Shotbase tray menu.",
            0=>"Enable screenshot capture in Settings to get started.",
            _=>"Shotbase capture is starting. Try again from the Shotbase tray menu."
        };
        CaptureQuickTip.Target=GalleryTools;
        CaptureQuickTip.ActionButtonContent=canCapture?"Take screenshot":state==0?"Open settings":null;
        CaptureQuickTip.IsOpen=true;
    }

    void CaptureTipAction(TeachingTip sender,object args)
    {
        sender.IsOpen=false;
        if(quickStartCaptureDisabled)Settings();
        else if(!Agent.TakeScreenshot())ReportError("Could not start capture. Try again from the Shotbase tray menu.");
    }
}
