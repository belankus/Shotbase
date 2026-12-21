using System;
using System.Linq;
using System.Threading.Tasks;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Automation;

namespace Shotbase;

public sealed partial class Gallery
{
    string scanFolder;
    bool scanVisible, scanFailed, scanRunning, addingFolder, pauseRequested;
    ulong lastProgress;
    int scanGeneration;

    bool IsPending(string path)=>string.Equals(scanFolder,path,StringComparison.OrdinalIgnoreCase);

    void InitializeScanProgress()
    {
        var timer=new DispatcherTimer {Interval=TimeSpan.FromMilliseconds(350)};
        bool reading=false;
        timer.Tick+=async (_,_)=>{
            if(reading || scanFailed || pauseRequested)return;
            reading=true;
            int generation=scanGeneration;
            try {
                var sample=await Task.Run(Agent.ScanProgress);
                if(generation!=scanGeneration || pauseRequested || sample is not ulong value)return;
                if(value!=0){
                    if(!scanVisible || value!=lastProgress)ShowScan(value);
                }else if(!scanRunning && scanVisible)ClearScan();
            }
            finally {reading=false;}
        };
        Closed+=(_,_)=>{timer.Stop();scanGeneration++;};
        timer.Start();
    }

    async Task IndexFolder(string path,bool add,bool resume=false)
    {
        if(scanRunning)return;
        scanGeneration++;
        scanRunning=true;
        scanFailed=false;
        pauseRequested=false;
        addingFolder=add;
        scanFolder=path;
        GalleryAdd.IsEnabled=SettingsAdd.IsEnabled=false;
        ShowScan(ulong.MaxValue);
        if(InSettings)PendingFolder.StartBringIntoView();
        bool ok=resume?await Load("indexing.pause",new {paused=false,path})
            :await Load(add?"roots.add":"roots.scan",new {path});
        if(!ok)await Load("library.snapshot");
        scanGeneration++;
        scanRunning=false;
        GalleryAdd.IsEnabled=SettingsAdd.IsEnabled=true;
        if(ok && pauseRequested){ShowScan(lastProgress);return;}
        if(ok && !folderState.Offline.Any(IsPending)){ClearScan();return;}
        // Registration can commit before preview generation fails.
        pauseRequested=false;
        if(folderState?.Roots.Any(IsPending)==true)addingFolder=false;
        scanFailed=true;
        ShowScan(0);
    }

    void SetFolderVisibility()
    {
        foreach(var item in Folders.Children.OfType<FrameworkElement>())
            item.Visibility=scanFolder!=null && IsPending(item.Tag as string)?Visibility.Collapsed:Visibility.Visible;
    }

    void ShowScan(ulong value)
    {
        scanVisible=true;
        lastProgress=value;
        bool known=value!=ulong.MaxValue && value!=0;
        uint total=(uint)(value>>32), done=(uint)(value & uint.MaxValue);
        string label=pauseRequested?"Paused":scanFailed?"Failed":known?"Indexing":"Scanning";
        string count=known?$"{done:N0} / {total:N0}":"";
        var busy=scanFailed?Visibility.Collapsed:Visibility.Visible;
        Monitoring.Text=label;
        MonitorDot.Visibility=Visibility.Collapsed;
        MonitorRing.Visibility=PendingRing.Visibility=pauseRequested?Visibility.Collapsed:busy;
        MonitorRing.IsActive=PendingRing.IsActive=!scanFailed && !pauseRequested;
        PauseButton.IsEnabled=true;
        AutomationProperties.SetName(PauseButton,label+" details");
        ToolTipService.SetToolTip(PauseButton,label+" details");
        ScanTitle.Text=pauseRequested?"Indexing paused":scanFailed?"Indexing failed":label+" screenshots";
        ScanName.Text=PendingName.Text=scanFolder==null?"Screenshot folders":Leaf(scanFolder);
        ScanPath.Text=PendingPath.Text=scanFolder==null?"":DisplayPath(scanFolder);
        ScanCount.Text=scanFailed?"Could not index this folder.":known?$"{count} files · {(double)done/total:P0}":"Counting files…";
        PendingStatus.Text=scanFailed?"Failed":label+"… "+count;
        PendingFolder.Visibility=scanFolder==null?Visibility.Collapsed:Visibility.Visible;
        RetryFolder.Visibility=DismissFolder.Visibility=scanFailed?Visibility.Visible:Visibility.Collapsed;
        ScanAction.Content=pauseRequested?"Resume":scanFailed?"Retry":"Pause";
        ScanAction.IsEnabled=!pauseRequested || !scanRunning;
        foreach(var bar in new[]{ScanBar,PendingBar}){
            bar.Visibility=pauseRequested && !known?Visibility.Collapsed:busy;
            bar.IsIndeterminate=!known && !scanFailed && !pauseRequested;
            bar.Maximum=known?total:1;
            bar.Value=known?done:0;
        }
        SetFolderVisibility();
    }

    void ClearScan()
    {
        ScanFlyout.Hide();
        scanVisible=scanFailed=pauseRequested=false;
        scanFolder=null;
        PendingFolder.Visibility=MonitorRing.Visibility=Visibility.Collapsed;
        MonitorRing.IsActive=PendingRing.IsActive=false;
        MonitorDot.Visibility=Visibility.Visible;
        SetFolderVisibility();
        RestoreMonitoring();
    }

    void DismissScan(object sender,RoutedEventArgs e)=>ClearScan();

    async void ScanCommand(object sender,RoutedEventArgs e)
    {
        if(pauseRequested)await IndexFolder(scanFolder,false,true);
        else if(scanFailed)await IndexFolder(scanFolder,addingFolder);
        else {
            pauseRequested=true;
            ShowScan(lastProgress);
            Agent.InterruptScan();
            // Persist pause and read an authoritative snapshot after the worker unwinds.
            if(!await Load("indexing.pause",new {paused=true}))ClearScan();
            else if(pauseRequested)ShowScan(lastProgress);
        }
    }
}
