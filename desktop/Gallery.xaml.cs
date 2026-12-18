using System;
using System.IO;
using System.Threading.Tasks;
using Microsoft.UI.Xaml;
using Windows.Storage;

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
        ThemeChoice.SelectedIndex=(int)Root.RequestedTheme;
        AppWindow.SetIcon(Path.Combine(AppContext.BaseDirectory, "Assets", "shotbase.ico"));
        AppWindow.Resize(new Windows.Graphics.SizeInt32(980,720));
        Root.Loaded += Refresh;
        InitializeTimeline();
#if DEBUG
        ConfigureTestDisplay();
#endif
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
        catch(Exception ex) { Status.Text="Could not save theme. "+ex.Message; }
    }

    internal void Settings()
    {
        if (Viewer.Visibility==Visibility.Visible) ClosePreview();
        Preferences.Visibility=Visibility.Visible;
    }
    void ToggleSettings(object sender,RoutedEventArgs e) =>
        Preferences.Visibility=Preferences.Visibility==Visibility.Visible ? Visibility.Collapsed : Visibility.Visible;

    internal void Rescan() => _ = Load("library.snapshot");

    async void Inbox(object sender, RoutedEventArgs e)
    {
        try
        {
            Directory.CreateDirectory(Agent.Inbox);
            await Windows.System.Launcher.LaunchFolderAsync(await StorageFolder.GetFolderFromPathAsync(Agent.Inbox));
        }
        catch { Status.Text="Could not open inbox."; }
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
    async Task Load(string method, object parameters=null)
    {
        if (method=="library.snapshot" && requests.CurrentCount==0) { pending=true; return; }
        await requests.WaitAsync();
        Reload.IsEnabled=false;
        Progress.Visibility=Visibility.Visible;
        if(method!="library.snapshot") Status.Text="Reading library…";
        try
        {
            var (data,pid)=await Task.Run(()=>Agent.RequestAsync(method,parameters));
            ShowFolders(data);
            UpdateTimeline(data.Items);
            Status.Text=data.Items.Length switch {0=>"Add a folder or copy screenshots into the inbox.",1=>"1 screenshot",_=>$"{data.Items.Length} screenshots"};
            if(data.Failed.Length>0) Status.Text+=" · Could not read: "+string.Join(", ",data.Failed);
            Reload.Content=data.Offline.Length==0?"Refresh":"Retry";
            WatchAgent(pid);
        }
        catch(LibraryException ex) { Status.Text=ex.Message; }
        catch(Exception ex)
        {
            Status.Text="Gallery unavailable. Reconnect to retry. "+ex.Message;
            Reload.Content="Reconnect";
        }
        finally {
            Progress.Visibility=Visibility.Collapsed;
            Reload.IsEnabled=true;
            requests.Release();
            if(pending && requests.CurrentCount>0) {pending=false; Rescan();}
        }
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
            Status.Text="Agent disconnected. Reconnect to resume.";
            Reload.Content="Reconnect";
        });
        agent.EnableRaisingEvents=true;
    }
}
