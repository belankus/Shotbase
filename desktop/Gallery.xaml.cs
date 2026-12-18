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
        AppWindow.SetIcon(Path.Combine(AppContext.BaseDirectory, "Assets", "shotbase.ico"));
        AppWindow.Resize(new Windows.Graphics.SizeInt32(980,720));
        Root.Loaded += Refresh;
#if DEBUG
        ConfigureTestDisplay();
#endif
    }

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
            var data=await Task.Run(Agent.ListAsync);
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
        }
        catch(Exception ex)
        {
            Status.Text="Gallery unavailable. Reconnect to retry. "+ex.Message;
            Reload.Content="Reconnect";
        }
        finally { Reload.IsEnabled=true; }
    }
}
