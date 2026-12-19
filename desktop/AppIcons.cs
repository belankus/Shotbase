using System;
using System.Collections.Generic;
using System.IO;
using System.Threading.Tasks;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.Win32;
using Windows.Storage;
using Windows.Storage.FileProperties;

namespace Shotbase;

public sealed partial class Gallery
{
    readonly Dictionary<string,Task<BitmapImage>> icons=new(StringComparer.OrdinalIgnoreCase);

    void BadgeLoaded(object sender,RoutedEventArgs e)
    {
        if(sender is Grid {DataContext: Shot shot} badge)SetBadge(badge,shot.SourceName);
    }
    void BadgeChanged(FrameworkElement sender,DataContextChangedEventArgs e)
    {
        if(sender.IsLoaded && e.NewValue is Shot shot)SetBadge((Grid)sender,shot.SourceName);
    }
    async void SetBadge(Grid badge,string name)
    {
        badge.Children.Clear();
        badge.Tag=name;
        var initial=name=="Unknown"?"?":System.Globalization.StringInfo.GetNextTextElement(name);
        badge.Children.Add(new Border {
            CornerRadius=new CornerRadius(4),
            Background=(Microsoft.UI.Xaml.Media.Brush)Root.Resources["BadgeBrush"],
            Child=new TextBlock {Text=initial.ToUpperInvariant(),FontSize=11,
                HorizontalAlignment=HorizontalAlignment.Center,VerticalAlignment=VerticalAlignment.Center}
        });
        if(name=="Unknown")return;
        if(!icons.TryGetValue(name,out var task)){
            if(icons.Count>=256)icons.Clear();
            icons[name]=task=LoadIcon(name);
        }
        var icon=await task;
        if(icon==null || (string)badge.Tag!=name)return;
        badge.Children.Clear();
        badge.Children.Add(new Image {Source=icon});
    }

    // Source labels can be entered manually. Only resolve local registered executables.
    static string LocalProgram(string name)
    {
        var local=Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        var roaming=Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
        return name.ToLowerInvariant() switch {
            "spotify"=>Path.Combine(roaming,@"Spotify\Spotify.exe"),
            "notion"=>Path.Combine(local,@"Programs\Notion\Notion.exe"),
            "vs code" or "visual studio code"=>Path.Combine(local,@"Programs\Microsoft VS Code\Code.exe"),
            "figma"=>Path.Combine(local,@"Figma\Figma.exe"),
            "slack"=>Path.Combine(local,@"slack\slack.exe"),
            "explorer" or "file explorer" or "windows explorer"=>Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows),"explorer.exe"),
            "notepad" or "calculator" or "calc"=>Path.Combine(Environment.SystemDirectory,name.Equals("notepad",StringComparison.OrdinalIgnoreCase)?"notepad.exe":"calc.exe"),
            _=>null
        };
    }

    static async Task<BitmapImage> LoadIcon(string name)
    {
        try{
            var exe=name.ToLowerInvariant() switch{
                "vs code" or "visual studio code"=>"Code",
                "microsoft edge"=>"msedge",
                "google chrome"=>"chrome",
                "microsoft excel"=>"excel",
                "microsoft word"=>"winword",
                "microsoft powerpoint"=>"powerpnt",
                "adobe photoshop"=>"photoshop",
                "mozilla firefox"=>"firefox",
                _=>Path.GetFileNameWithoutExtension(name)
            };
            if(name.IndexOfAny(Path.GetInvalidFileNameChars())>=0)return null;
            var key=@"\Software\Microsoft\Windows\CurrentVersion\App Paths\"+exe+".exe";
            var path=await Task.Run(()=> (Registry.GetValue("HKEY_CURRENT_USER"+key,"",null)
                ?? Registry.GetValue("HKEY_LOCAL_MACHINE"+key,"",null)) as string);
            path=path?.Trim('"')??LocalProgram(name);
            if(string.IsNullOrEmpty(path) || !Path.IsPathFullyQualified(path) || path.StartsWith('\\')
                || !path.EndsWith(".exe",StringComparison.OrdinalIgnoreCase)
                || new DriveInfo(Path.GetPathRoot(path)).DriveType!=DriveType.Fixed)return null;
            var file=await StorageFile.GetFileFromPathAsync(path);
            using var thumbnail=await file.GetThumbnailAsync(ThumbnailMode.SingleItem,32);
            if(thumbnail==null)return null;
            var image=new BitmapImage();
            await image.SetSourceAsync(thumbnail);
            return image;
        }catch(Exception){return null;}
    }
}
