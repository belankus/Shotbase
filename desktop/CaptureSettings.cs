using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Windows.Storage.Pickers;

namespace Shotbase;

public sealed partial class Gallery
{
    bool captureReady;
    static string CaptureMarker=>Path.Combine(Agent.Home,"capture-preview.enabled");
    static string CaptureDestination=>Path.Combine(Agent.Home,"capture-folder.txt");
    static string ShortcutPath=>Path.Combine(Agent.Home,"capture-shortcut.txt");

    [DllImport("shell32.dll")]
    static extern int SHGetKnownFolderPath(in Guid id,uint flags,IntPtr token,out IntPtr value);
    static string DefaultCapturePath()
    {
        var id=new Guid("b7bede81-df94-4682-a7d8-57a52620b86f");
        Marshal.ThrowExceptionForHR(SHGetKnownFolderPath(in id,0x4000,IntPtr.Zero,out var ptr));
        try {return Path.Combine(Marshal.PtrToStringUni(ptr),"Shotbase");}
        finally { Marshal.FreeCoTaskMem(ptr); }
    }

    static string LayoutPath=>Path.Combine(Agent.Home,"capture-toolbar.txt");
    void ChangeToolbarLayout(object sender,SelectionChangedEventArgs e)
    {
        if(!captureReady || ToolbarLayout.SelectedIndex<0)return;
        try{
            Directory.CreateDirectory(Agent.Home);
            File.WriteAllText(LayoutPath,ToolbarLayout.SelectedIndex==1?"1":"0");
        }catch(Exception ex){ReportError(ex.Message);}
    }

    void InitializeCapture()
    {
        // Older builds wrote the shortcut and removed the marker on explicit opt-out.
        CaptureEnabled.IsChecked=File.Exists(CaptureMarker) ||
            (!File.Exists(ShortcutPath) && Environment.GetEnvironmentVariable("SHOTBASE_HOME")==null);
        try{
            ToolbarLayout.SelectedIndex=File.Exists(LayoutPath) && File.ReadAllText(LayoutPath).Trim()=="1"?1:0;
            var key=File.Exists(ShortcutPath)?File.ReadAllText(ShortcutPath).Trim():"4";
            CaptureShortcut.SelectedIndex=key switch {"5"=>1,"off"=>2,_=>0};
            CapturePath.Text=File.Exists(CaptureDestination)?File.ReadAllText(CaptureDestination):DefaultCapturePath();
            CaptureHint.Text="Use the shortcut or tray menu while Shotbase is running.";
        }catch(Exception ex){CaptureHint.Text="Review your capture settings. "+ex.Message;}
        captureReady=true;
    }

    void ChangeCaptureShortcut(object sender,SelectionChangedEventArgs e)
    {
        if(captureReady) ChangeCapture(sender,e);
    }
    void ChangeCapture(object sender,RoutedEventArgs e)
    {
        if(!captureReady)return;
        try{
            Directory.CreateDirectory(Agent.Home);
            File.WriteAllText(ShortcutPath,CaptureShortcut.SelectedIndex switch{1=>"5",2=>"off",_=>"4"});
            if(CaptureEnabled.IsChecked==true)File.WriteAllText(CaptureMarker,"1");
            else File.Delete(CaptureMarker);
            CaptureHint.Text=Agent.RefreshCapture() switch{
                0=>"Capture is off.",
                1=>"Capture is available from the tray.",
                2=>"Shortcut unavailable. Choose another shortcut or use the tray.",
                _=>"Restart Shotbase to apply the new shortcut."
            };
        }catch(Exception ex){captureReady=false;InitializeCapture();ReportError(ex.Message);}
    }

    async void ChooseCaptureFolder(object sender,RoutedEventArgs e)
    {
        try{
            var picker=new FolderPicker {SuggestedStartLocation=PickerLocationId.PicturesLibrary};
            picker.FileTypeFilter.Add("*");
            WinRT.Interop.InitializeWithWindow.Initialize(picker,WinRT.Interop.WindowNative.GetWindowHandle(this));
            var folder=await picker.PickSingleFolderAsync();
            if(folder==null)return;
            if(!Path.IsPathFullyQualified(folder.Path) || !Directory.Exists(folder.Path))
                throw new IOException("Choose a local folder.");
            var confirm=new ContentDialog {
                XamlRoot=Root.XamlRoot,Title="Use this capture folder?",
                Content=folder.Path+"\n\nShotbase will monitor this folder and index existing images and subfolders. The previous folder stays monitored until you remove it.",
                PrimaryButtonText="Use folder",CloseButtonText="Cancel"
            };
            if(await confirm.ShowAsync()==ContentDialogResult.Primary)
                await SetCaptureFolder(folder.Path);
        }catch(Exception ex){ReportError("Could not set the capture folder. "+ex.Message);}
    }
    async System.Threading.Tasks.Task SetCaptureFolder(string path)
    {
        await Load("capture.destination",new {path});
        CapturePath.Text=File.Exists(CaptureDestination)?File.ReadAllText(CaptureDestination):DefaultCapturePath();
        if(folderState!=null)RenderFolders();
    }
    async void ResetCaptureFolder(object sender,RoutedEventArgs e)
    {
        try{
            await SetCaptureFolder("");
        }catch(Exception ex){ReportError("Choose a Screenshots folder. "+ex.Message);}
    }
    void OpenCaptureFolder(object sender,RoutedEventArgs e)
    {
        try{
            if(!Directory.Exists(CapturePath.Text)){
                ReportError("The default folder is created on first save. Check your selected folder or choose another.");
                return;
            }
            Process.Start(new ProcessStartInfo(CapturePath.Text){UseShellExecute=true,Verb="open"});
        }catch(Exception ex){ReportError(ex.Message);}
    }
}
