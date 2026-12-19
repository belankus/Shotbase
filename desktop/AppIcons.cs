using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Diagnostics;
using Microsoft.UI.Xaml.Automation;
using Windows.Storage.Streams;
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
    readonly Dictionary<string,Task<BitmapImage>> icons=new(AppCatalog.Compare);
    readonly Dictionary<Grid,string> badges=new();
    readonly DispatcherTimer catalogTimer=new(){Interval=TimeSpan.FromMinutes(30)};
    AppCatalog catalog=new(new CatalogState([],[]));
    InstalledApps installed=new();
    bool catalogBusy,catalogStarted,closing;
    readonly HashSet<string> refreshKeys=new();
    event Action CatalogChanged;

    void StartCatalog()
    {
        if(catalogStarted)return;
        catalogStarted=true;
        Closed+=(_,_)=>{closing=true;catalogTimer.Stop();};
        catalogTimer.Tick+=(_,_)=>RefreshCatalog(false);
        catalogTimer.Start();
        RefreshCatalog(false);
    }

    void RefreshIcons(object sender,RoutedEventArgs e)=>RefreshCatalog(true);

    async Task<CatalogState> CatalogRequest(string method,object parameters=null)
        =>(await Task.Run(()=>Agent.RequestAsync<CatalogState>(method,parameters))).Data;

    async void RefreshCatalog(bool force)
    {
        if(catalogBusy || closing)return;
        catalogBusy=true;
        RefreshIconsButton.IsEnabled=false;
        CatalogStatus.Text="Reading installed apps…";
        try{
            if(catalog.Apps.Length==0){
                var saved=await CatalogRequest("catalog.get");
                if(saved.Apps.Length>0)ApplyCatalog(saved);
            }
            var clock=Stopwatch.StartNew();
            var scan=await Task.Run(InstalledApps.Scan);
            clock.Stop();
            if(closing)return;
            var keep=latest.Select(x=>x.App).Where(x=>x!=null).Distinct(AppCatalog.Compare)
                .Select(label=>catalog.Resolve(label,out _)?.Id).Where(id=>id!=null).ToArray();
            var state=await CatalogRequest("catalog.sync",new {apps=scan.Apps.Select(a=>new {id=a.Id,name=a.Name,exe=a.Exe}),keep});
            if(closing)return;
            installed=scan;
            if(force){
                refreshKeys.Clear();
                foreach(var app in scan.Apps)foreach(int size in IconStore.Sizes)
                    refreshKeys.Add(app.Id+"|"+size);
            }
            ApplyCatalog(state);
            await Task.Run(()=>IconStore.Prune(state.Apps));
            CatalogStatus.Text=$"{scan.Apps.Count} apps · Updated {DateTime.Now:t}";
            AutomationProperties.SetHelpText(CatalogStatus,$"Scan {clock.ElapsedMilliseconds} ms");
        }catch(Exception ex){
            CatalogStatus.Text="Could not refresh apps. Saved icons remain available.";
            Debug.WriteLine(ex);
#if DEBUG
            if(Environment.GetEnvironmentVariable("SHOTBASE_HOME")!=null)
                AutomationProperties.SetHelpText(CatalogStatus,ex.GetType().Name+" "+ex.Message);
#endif
        }finally{
            catalogBusy=false;
            if(!closing)RefreshIconsButton.IsEnabled=true;
        }
    }

    void ApplyCatalog(CatalogState state)
    {
        if(closing)return;
        catalog=new AppCatalog(state);
        icons.Clear();
        foreach(var pair in badges.ToArray())SetBadge(pair.Key,pair.Value);
        CatalogChanged?.Invoke();
    }

    void BadgeLoaded(object sender,RoutedEventArgs e)
    {
        if(sender is Grid {DataContext: Shot shot} badge)SetBadge(badge,shot.SourceName);
    }
    void BadgeChanged(FrameworkElement sender,DataContextChangedEventArgs e)
    {
        if(sender.IsLoaded && e.NewValue is Shot shot)SetBadge((Grid)sender,shot.SourceName);
    }

    void ForgetBadge(object sender,RoutedEventArgs e)
    {
        var badge=(Grid)sender;
        badges.Remove(badge);
        badge.Tag=null;
        badge.Unloaded-=ForgetBadge;
    }

    async void SetBadge(Grid badge,string name,CatalogApp choice=null)
    {
        if(choice==null){
            if(!badges.ContainsKey(badge))badge.Unloaded+=ForgetBadge;
            badges[badge]=name;
        }
        badge.Children.Clear();
        object token=new();
        badge.Tag=token;
        var initial=name=="Unknown"?"?":System.Globalization.StringInfo.GetNextTextElement(name);
        badge.Children.Add(new Border {
            CornerRadius=new CornerRadius(4),
            Background=(Microsoft.UI.Xaml.Media.Brush)Root.Resources["BadgeBrush"],
            Child=new TextBlock {Text=initial.ToUpperInvariant(),FontSize=11,
                HorizontalAlignment=HorizontalAlignment.Center,VerticalAlignment=VerticalAlignment.Center}
        });
        if(name=="Unknown")return;
        var app=catalog.Resolve(name,out var ambiguous);
        if(choice!=null)app=choice;
        else if(ambiguous)return;
        double pixels=badge.Width*(Root.XamlRoot?.RasterizationScale??1);
        int size=IconStore.Sizes.FirstOrDefault(n=>n>=pixels,48);
        string key=app==null?"legacy:"+name:app.Id+"|"+size;
        if(!icons.TryGetValue(key,out var task)){
            if(icons.Count>=256)icons.Clear();
            icons[key]=task=app==null?LoadIcon(name):CatalogIcon(app,size,refreshKeys.Remove(key));
        }
        var icon=await task;
        if(closing || icon==null || !ReferenceEquals(badge.Tag,token))return;
        badge.Children.Clear();
        var image=new Image {Source=icon};
        AutomationProperties.SetName(image,"App icon: "+name);
        badge.Children.Add(image);
    }

    async Task<BitmapImage> CatalogIcon(CatalogApp app,int size,bool force)
    {
        installed.Sources.TryGetValue(app.Id,out var source);
        try{
            var bytes=await Task.Run(()=>IconStore.Read(app,source,size,force));
            if(bytes!=null){
                using var stream=new InMemoryRandomAccessStream();
                using var writer=new DataWriter(stream);
                writer.WriteBytes(bytes);
                await writer.StoreAsync();
                writer.DetachStream();
                stream.Seek(0);
                var image=new BitmapImage();
                await image.SetSourceAsync(stream);
                return image;
            }
        }catch(Exception ex){Debug.WriteLine(ex);}
        return await LoadIcon(app.Name);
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
            var exe=AppCatalog.Executable(name);
            if(name.IndexOfAny(Path.GetInvalidFileNameChars())>=0)return null;
            var key=@"\Software\Microsoft\Windows\CurrentVersion\App Paths\"+exe+".exe";
            var path=await Task.Run(()=> (Registry.GetValue("HKEY_CURRENT_USER"+key,"",null)
                ?? Registry.GetValue("HKEY_LOCAL_MACHINE"+key,"",null)) as string);
            path=path?.Trim('"')??LocalProgram(name);
            if(!InstalledApps.LocalExe(path))return null;
            var file=await StorageFile.GetFileFromPathAsync(path);
            using var thumbnail=await file.GetThumbnailAsync(ThumbnailMode.SingleItem,32);
            if(thumbnail==null)return null;
            var image=new BitmapImage();
            await image.SetSourceAsync(thumbnail);
            return image;
        }catch(Exception){return null;}
    }
}
