using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Data;
using Microsoft.UI.Xaml.Media.Imaging;
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Globalization;

namespace Shotbase;

public sealed class Shot
{
    internal Entry Entry { get; }
    internal DateTimeOffset Local { get; }
    public string Name => Entry.Name;
    public string SourceName => Entry.App??"Unknown";
    public string FavoriteAction => Entry.Favorite?"Unfavorite":"Favorite";
    public string StarIcon => Entry.Favorite?"\uE735":"\uE734";
    public string Location => Entry.Path;
    public Visibility Star => Entry.Favorite ? Visibility.Visible : Visibility.Collapsed;
    public string Clock => Entry.FileTimeUtc > 0 ? Local.ToString("HH:mm") : "—";
    internal string Cache => Path.Combine(Agent.Home,"cache",Entry.Id+".png");

    internal Shot(Entry entry, TimeZoneInfo zone)
    {
        Entry=entry;
        Local=TimeZoneInfo.ConvertTime(DateTimeOffset.FromFileTime(entry.FileTimeUtc),zone);
    }
    public override string ToString() => Name;
}

public sealed class DayGroup
{
    public string Label { get; init; }
    public List<Shot> Items { get; init; }
    public string CountText => Items.Count.ToString();
    public override string ToString() => Label;
}

public sealed partial class Gallery
{
    Entry[] latest=Array.Empty<Entry>();
    List<Shot> ordered=new();
    readonly DispatcherTimer clockTimer=new() { Interval=TimeSpan.FromSeconds(15) };
    string clockKey;
    bool regroup;

    void InitializeTimeline()
    {
        clockTimer.Tick+=(_,_)=>CheckClock();
        clockTimer.Start();
        Activated+=(_,_)=>CheckClock();
        Closed+=(_,_)=>clockTimer.Stop();
        Root.SizeChanged+=(_,_)=>LayoutViewer();
        Shots.BringIntoViewRequested+=(_,args)=>{ if(restoring) args.Handled=true; };
    }

    static (TimeZoneInfo Zone, DateTime Today) Clock()
    {
        var zone=TimeZoneInfo.Local;
        var now=DateTimeOffset.UtcNow;
#if DEBUG
        // Deterministic calendar tests without touching the machine clock.
        if (Environment.GetEnvironmentVariable("SHOTBASE_TEST_ZONE") is string id && id.Length>0)
            zone=TimeZoneInfo.FindSystemTimeZoneById(id);
        if (DateTimeOffset.TryParse(Environment.GetEnvironmentVariable("SHOTBASE_TEST_NOW"),out var fixedTime))
            now=fixedTime;
#endif
        return (zone,TimeZoneInfo.ConvertTime(now,zone).Date);
    }

    void CheckClock()
    {
        TimeZoneInfo.ClearCachedData();
        var (zone,today)=Clock();
        if (clockKey!=zone.Id+today.Ticks) UpdateTimeline(latest);
    }

    void UpdateTimeline(Entry[] entries)
    {
        var (zone,today)=Clock();
        var key=zone.Id+today.Ticks;
        if (!regroup && clockKey==key && entries.SequenceEqual(latest)) return;
        latest=entries;
        if (Viewer.Visibility==Visibility.Visible)
        {
            // Freeze navigation while inspecting a screenshot. Drop removed items immediately.
            regroup=true;
            var byId=entries.ToDictionary(e=>e.Id);
            if (ordered.Any(s=>!byId.TryGetValue(s.Entry.Id,out var entry)||entry.Path!=s.Entry.Path||entry.Stamp!=s.Entry.Stamp)) ClosePreview();
            else ShowMemberships(ordered[cursor].Entry.Id);
            return;
        }
        clockKey=key;
        localToday=today;
        regroup=false;
        ordered=Filtered(entries).OrderByDescending(e=>e.FileTimeUtc).ThenByDescending(e=>e.Id)
            .Select(e=>new Shot(e,zone)).ToList();
        RenderPage();
    }

    void RenderPage()
    {
        UpdateStatus();
        ScheduleOcr();
        var groups=ordered.Skip(page*PageSize).Take(PageSize).GroupBy(s=>s.Entry.FileTimeUtc>0?s.Local.Date:DateTime.MinValue)
            .Select(g=>new DayGroup{
                Label=g.Key==localToday?"Today":g.Key==localToday.AddDays(-1)?"Yesterday":
                    g.Key==DateTime.MinValue?"Unknown date":g.Key.ToString("D",CultureInfo.CurrentCulture),
                Items=g.ToList()
            }).ToList();
        ((CollectionViewSource)Root.Resources["TimelineView"]).Source=groups;
        SizeTiles();
    }

    void ResizeGallery(object sender, SizeChangedEventArgs e) => SizeTiles();
    void SizeTiles()
    {
        if (Shots.ItemsPanelRoot is not ItemsWrapGrid panel || Shots.ActualWidth<1) return;
        var width=Math.Max(1,Shots.ActualWidth-12);
        // Keep the default density near three columns on wide desktops.
        var target=Zoom.Value*Math.Clamp(width/780,1,1.65);
        int columns=Math.Max(1,(int)(width/target));
        panel.MaximumRowsOrColumns=columns;
        panel.ItemWidth=Math.Floor(width/columns);
        panel.ItemHeight=Math.Round((panel.ItemWidth-14)*9/16)+44;
    }

    // Only realized grid containers request bitmaps. A recycled tile gets a new source.
    void ThumbnailChanged(FrameworkElement sender,DataContextChangedEventArgs e)
    {
        if(sender.IsLoaded) BindThumbnail((Image)sender);
    }
    void LoadThumbnail(object sender,RoutedEventArgs e) => BindThumbnail((Image)sender);
    void ReleaseThumbnail(object sender,RoutedEventArgs e) => ((Image)sender).Source=null;
    void ThumbnailOpened(object sender,RoutedEventArgs e)
    {
        if(sender is Image {Source: BitmapImage bitmap} image)
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetHelpText(image,$"Preview {bitmap.PixelWidth} × {bitmap.PixelHeight}");
    }
    static async System.Threading.Tasks.Task<BitmapImage> ReadThumbnail(Shot shot)
    {
        // Keep exclusion and rename possible even while a visible tile is decoding.
        using var file=new FileStream(shot.Cache,FileMode.Open,FileAccess.Read,
            FileShare.ReadWrite | FileShare.Delete,4096,FileOptions.Asynchronous);
        using var stream=file.AsRandomAccessStream();
        var bitmap=new BitmapImage();
        await bitmap.SetSourceAsync(stream);
        return bitmap;
    }

    async void BindThumbnail(Image image)
    {
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetHelpText(image,"");
        image.Source=null;
        if(image.DataContext is not Shot shot)return;
        try
        {
            var bitmap=await ReadThumbnail(shot);
            if(image.IsLoaded && ReferenceEquals(image.DataContext,shot))
            {
                image.Source=bitmap;
                // A stream-backed bitmap may already be decoded when attached.
                if(bitmap.PixelWidth>0 && bitmap.PixelHeight>0) ThumbnailOpened(image,null);
            }
        }
        catch(Exception) when (!image.IsLoaded || !ReferenceEquals(image.DataContext,shot)) { }
        catch(Exception ex) { Microsoft.UI.Xaml.Automation.AutomationProperties.SetHelpText(image,"Preview unavailable: "+ex.Message); }
    }
}
