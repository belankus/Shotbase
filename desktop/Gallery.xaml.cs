using System;
using System.IO;
using System.Collections.Generic;
using System.Threading.Tasks;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.Storage;

namespace Shotbase;
public sealed record Shot(string Name, BitmapImage Preview);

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

    internal void Settings() => Preferences.Visibility=Visibility.Visible;
    void ToggleSettings(object sender,RoutedEventArgs e) =>
        Preferences.Visibility=Preferences.Visibility==Visibility.Visible ? Visibility.Collapsed : Visibility.Visible;

    internal void Rescan() => Refresh(this,null);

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

    async void Refresh(object sender, RoutedEventArgs e)
    {
        if (!Reload.IsEnabled) return;
        Reload.IsEnabled=false;
        Status.Text="Reading inbox…";
        try
        {
            var (data,pid)=await Task.Run(Agent.ListAsync);
            var shots=new List<Shot>();
            foreach (var item in data.Items)
            {
                var file=await StorageFile.GetFileFromPathAsync(Path.Combine(Agent.Home,"cache",item.Id+".png"));
                using var stream=await file.OpenReadAsync();
                var bitmap=new BitmapImage();
                await bitmap.SetSourceAsync(stream);
                shots.Add(new Shot(item.Name,bitmap));
            }
            Shots.ItemsSource=shots;
            Status.Text=shots.Count switch {0=>"Add PNG or JPEG files to the inbox, then refresh.",1=>"1 screenshot",_=>$"{shots.Count} screenshots"};
            if(data.Failed.Length>0) Status.Text+=" · Could not read: "+string.Join(", ",data.Failed);
            Reload.Content="Refresh";
            WatchAgent(pid);
        }
        catch(Exception ex)
        {
            Status.Text="Gallery unavailable. Reconnect to retry. "+ex.Message;
            Reload.Content="Reconnect";
        }
        finally { Reload.IsEnabled=true; }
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
