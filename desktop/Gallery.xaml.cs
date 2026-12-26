using System;
using System.IO;
using System.Threading.Tasks;
using Microsoft.UI.Xaml;
using Windows.Storage;
using Windows.ApplicationModel;

namespace Shotbase;

public sealed partial class Gallery : Window
{
    public Gallery()
    {
        InitializeComponent();
        try
        {
            if (File.Exists(ThemeFile) && Enum.TryParse<ElementTheme>(File.ReadAllText(ThemeFile),out var theme)
                && Enum.IsDefined(theme)) Root.RequestedTheme=theme;
        }
        catch(IOException) { }
        InitializeSettings();
        InitializeScanProgress();
        InitializeOcr();
        if(Startup.UseTask) UpdateStartup(false);
        else StartupChoice.IsChecked=Startup.Enabled;
        ThemeChoice.SelectedIndex=(int)Root.RequestedTheme;
        AppWindow.SetIcon(Path.Combine(AppContext.BaseDirectory, "Assets", "shotbase.ico"));
        InitializeChrome();
        Root.Loaded += Refresh;
        InitializeTimeline();
        InitializeOrganizer();
#if DEBUG
        ConfigureTestDisplay();
#endif
    }

    async void UpdateStartup(bool change)
    {
        StartupChoice.IsEnabled=false;
        try {
            var task=await StartupTask.GetAsync("ShotbaseTray");
            if(change) {
                if(StartupChoice.IsChecked==true) await task.RequestEnableAsync();
                else task.Disable();
            }
            StartupChoice.IsChecked=task.State is StartupTaskState.Enabled or StartupTaskState.EnabledByPolicy;
            StartupChoice.IsEnabled=task.State is StartupTaskState.Enabled or StartupTaskState.Disabled;
        } catch(Exception ex) { ReportError(ex.Message); }
    }

    void StartupChanged(object sender, RoutedEventArgs e)
    {
        if(Startup.UseTask) { UpdateStartup(true); return; }
        try { Startup.Enabled=StartupChoice.IsChecked==true; }
        catch(Exception ex) {
            StartupChoice.IsChecked=Startup.Enabled;
            ReportError("Could not change login startup. "+ex.Message);
        }
    }

    static string ThemeFile => Path.Combine(Agent.Home,"theme.txt");
    void ThemeChanged(object sender, Microsoft.UI.Xaml.Controls.SelectionChangedEventArgs e)
    {
        if(ThemeChoice.SelectedIndex<0 || ThemeChoice.SelectedIndex==(int)Root.RequestedTheme) return;
        Root.RequestedTheme=(ElementTheme)ThemeChoice.SelectedIndex;
        try
        {
            Directory.CreateDirectory(Agent.Home);
            File.WriteAllText(ThemeFile,Root.RequestedTheme.ToString());
        }
        catch(Exception ex) { ReportError("Could not save theme. "+ex.Message); }
    }

    internal void Rescan() => _ = Load("library.snapshot");

    async void OpenScreenshotFolder(object sender, RoutedEventArgs e)
    {
        try
        {
            var path=Environment.GetEnvironmentVariable("SHOTBASE_HOME")==null
                ? DefaultCapturePath() : Path.Combine(Agent.Home,"Inbox");
            Directory.CreateDirectory(path);
            if(!await Windows.System.Launcher.LaunchFolderAsync(await StorageFolder.GetFolderFromPathAsync(path)))
                ReportError("Could not open the screenshot folder.");
        }
        catch(Exception ex) { ReportError("Could not open the screenshot folder. "+ex.Message); }
    }

    void ReloadState(string label)
    {
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(Reload,label);
        Microsoft.UI.Xaml.Controls.ToolTipService.SetToolTip(Reload,label);
        Reload.Content=label=="Refresh"?new Microsoft.UI.Xaml.Controls.FontIcon {Glyph="\uE72C",FontSize=16}:label;
    }

    void RefreshKey(Microsoft.UI.Xaml.Input.KeyboardAccelerator sender,
        Microsoft.UI.Xaml.Input.KeyboardAcceleratorInvokedEventArgs args)
    {
        args.Handled=true;
        Refresh(this,null);
    }

    void Refresh(object sender, RoutedEventArgs e) => _ = Load("shots.list");

    bool paused, pending;
    readonly System.Threading.SemaphoreSlim requests = new(1);
    async Task<bool> Load(string method, object parameters=null)
    {
        if (method=="library.snapshot" && requests.CurrentCount==0) { pending=true; return false; }
        await requests.WaitAsync();
        Reload.IsEnabled=false;
        Progress.Visibility=Visibility.Visible;
        if(method!="library.snapshot") Status.Text="Reading library…";
        try
        {
            var (data,pid)=await Task.Run(()=>Agent.RequestAsync(method,parameters));
            SettingsMessage.Visibility=Visibility.Collapsed;
            ShowFolders(data);
            SetOcrCapability(data.OcrSupported);
            SetLibrary(data);
#if BENCHMARK
            BeginBenchmark();
#endif
            ReloadState(data.Offline.Length==0?"Refresh":"Retry");
            WatchAgent(pid);
            SearchLibraryReady();
            return true;
        }
        catch(LibraryException ex)
        {
            ReportError(ex.Message);
            if (Viewer.Visibility==Visibility.Visible) Notice.Text=ex.Message;
        }
        catch(Exception ex)
        {
            ReportError("Gallery unavailable. Reconnect to retry. "+ex.Message);
            ReloadState("Reconnect");
        }
        finally {
            Progress.Visibility=Visibility.Collapsed;
            Reload.IsEnabled=true;
            requests.Release();
            if(pending && requests.CurrentCount>0) {pending=false; Rescan();}
        }
        return false;
    }

    System.Diagnostics.Process agent;
    void WatchAgent(int pid)
    {
        if(agent?.Id==pid) return;
        agent?.Dispose();
        agent=System.Diagnostics.Process.GetProcessById(pid);
        var queue=DispatcherQueue;
        agent.Exited += (source,_) => queue.TryEnqueue(() =>
        {
            if (source!=agent || !Reload.IsEnabled) return;
            ReportError("Agent disconnected. Reconnect to resume.");
            ReloadState("Reconnect");
        });
        agent.EnableRaisingEvents=true;
    }
}
