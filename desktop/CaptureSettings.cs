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

    void InitializeCapture()
    {
        CaptureEnabled.IsChecked=File.Exists(CaptureMarker);
        try{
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
            Directory.CreateDirectory(Agent.Home);
            var temp=CaptureDestination+".new";
            File.WriteAllText(temp,folder.Path);
            File.Move(temp,CaptureDestination,true);
            CapturePath.Text=folder.Path;
        }catch(Exception ex){ReportError("Could not set the capture folder. "+ex.Message);}
    }
    void ResetCaptureFolder(object sender,RoutedEventArgs e)
    {
        try{
            var path=DefaultCapturePath();
            File.Delete(CaptureDestination);
            CapturePath.Text=path;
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
