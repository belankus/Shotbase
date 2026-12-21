using System;
using System.Linq;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.ApplicationModel.DataTransfer;
using Windows.Graphics.Imaging;
using Windows.Storage;
using Windows.Storage.Streams;
using Windows.System;

namespace Shotbase;

public sealed partial class Gallery
{
    int cursor, revision;
    long origin;
    double offset;
    bool detailsOpen;
    bool restoring;

    static ScrollViewer Scroller(DependencyObject node)
    {
        if(node is ScrollViewer sv) return sv;
        for(int i=0;i<VisualTreeHelper.GetChildrenCount(node);i++)
            if(Scroller(VisualTreeHelper.GetChild(node,i)) is ScrollViewer child) return child;
        return null;
    }

    void OpenShot(object sender,ItemClickEventArgs e)
    {
        if(e.ClickedItem is Shot shot)OpenPreview(shot);
    }

    void OpenPreview(Shot shot)
    {
        if(Viewer.Visibility==Visibility.Visible || !ordered.Contains(shot))return;
        origin=shot.Entry.Id;
        offset=Scroller(Shots)?.VerticalOffset??0;
        Viewer.Visibility=Visibility.Visible;
        FadeIn(Viewer);
        LibraryPane.IsHitTestVisible=false;
        LibraryPane.Opacity=0;
        detailsOpen=false;
        LayoutViewer();
        Back.Focus(FocusState.Programmatic);
        Display(ordered.IndexOf(shot));
    }

    void LayoutViewer()
    {
        bool compact=Root.ActualWidth<720;

        Details.Visibility=compact?Visibility.Visible:Visibility.Collapsed;
        Inspector.Visibility=compact&&!detailsOpen?Visibility.Collapsed:Visibility.Visible;
        Inspector.Width=compact?Math.Max(1,Root.ActualWidth-46):264;
        Full.Visibility=compact&&detailsOpen?Visibility.Collapsed:Visibility.Visible;
        Details.Content=detailsOpen?"Show image":"Details";
    }

    async void Display(int index)
    {
        if(index<0 || index>=ordered.Count) return;
        cursor=index;
        int token=++revision;
        var shot=ordered[index];
        ResetOcrPreview();
        ScheduleOcr(30);
        ShowMemberships(shot.Entry.Id);
        Previous.IsEnabled=index>0;
        Next.IsEnabled=index<ordered.Count-1;
        Position.Text=$"{index+1} / {ordered.Count}";
        FileNameText.Text=shot.Name;
        LocationText.Text=DisplayPath(shot.Location);
        LocalDate.Text=shot.Entry.FileTimeUtc>0?shot.Local.ToString("f")+"  "+shot.Local.ToString("zzz"):"Time unavailable";
        SourceText.Text=shot.Entry.FileTimeUtc<=0 ? "No file timestamp" :
            shot.Entry.TimeSource=="created"?"Estimated from file creation time":"Estimated from file modification time";
        Full.Source=null;
        Dimensions.Text="";
        Notice.Text="";
        CopyButton.IsEnabled=false;
        try
        {
            var file=await StorageFile.GetFileFromPathAsync(shot.Location);
            using var stream=await file.OpenReadAsync();
            var decoder=await BitmapDecoder.CreateAsync(stream);
            if(token!=revision)return;
            Dimensions.Text=$"{decoder.PixelWidth} × {decoder.PixelHeight} px";
            stream.Seek(0);
            var bitmap=new BitmapImage { DecodePixelWidth=(int)Math.Min(decoder.PixelWidth,3840u) };
            await bitmap.SetSourceAsync(stream);
            if(token!=revision)return;
            Full.Source=bitmap;
            CopyButton.IsEnabled=true;
        }
        catch(Exception)
        {
            if(token!=revision)return;
            try
            {
                var cached=await ReadThumbnail(shot);
                if(token!=revision)return;
                Full.Source=cached;
            }
            catch(Exception)
            {
                if(token==revision)Notice.Text="Preview unavailable.";
                return;
            }
            Notice.Text="Original unavailable. Showing cached thumbnail.";
            Dimensions.Text="Cached preview";
        }
    }

    void ClosePreview()
    {
        revision++;
        ResetOcrPreview();
        Full.Source=null;
        Viewer.Visibility=Visibility.Collapsed;
        LibraryPane.Opacity=1;
        LibraryPane.IsHitTestVisible=true;
        if(regroup) UpdateTimeline(latest);
        var source=ordered.FirstOrDefault(x=>x.Entry.Id==origin);
        if(source==null){Shots.Focus(FocusState.Programmatic);return;}
        var scroll=Scroller(Shots);
        var savedOffset=offset;
        restoring=true;
        if(Shots.ContainerFromItem(source)==null) Shots.ScrollIntoView(source);
        Shots.UpdateLayout();
        if(Shots.ContainerFromItem(source) is GridViewItem tile)
            tile.Focus(FocusState.Programmatic);
        else Shots.Focus(FocusState.Programmatic);
        // Focus schedules a BringIntoView on the following layout pass. Keep
        // the exact viewport instead of aligning the focused tile to the top.
        DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low,()=>
        {
            scroll?.ChangeView(null,savedOffset,null,true);
            restoring=false;
        });
    }

    void BackClick(object sender,RoutedEventArgs e)=>ClosePreview();
    void PreviousClick(object sender,RoutedEventArgs e)=>Display(cursor-1);
    void NextClick(object sender,RoutedEventArgs e)=>Display(cursor+1);
    void DetailsClick(object sender,RoutedEventArgs e){detailsOpen=!detailsOpen;LayoutViewer();}

    void PreviewKey(KeyboardAccelerator sender,KeyboardAcceleratorInvokedEventArgs args)
    {
        if(Viewer.Visibility!=Visibility.Visible)return;
        if(sender.Key!=VirtualKey.Escape && OcrText.FocusState!=FocusState.Unfocused)return;
        args.Handled=true;
        if(sender.Key==VirtualKey.Escape)ClosePreview();
        else Display(cursor+(sender.Key==VirtualKey.Left?-1:1));
    }

    static void CopyToClipboard(StorageFile file)
    {
        var package=new DataPackage();
        package.SetBitmap(RandomAccessStreamReference.CreateFromFile(file));
        Clipboard.SetContent(package);
        Clipboard.Flush();
    }

    async void CopyClick(object sender,RoutedEventArgs e)
    {
        int token=revision;
        try
        {
            var file=await StorageFile.GetFileFromPathAsync(ordered[cursor].Location);
            if(token!=revision)return;
            CopyToClipboard(file);
            CopyButton.Content="Copied";
            await System.Threading.Tasks.Task.Delay(1200);
        }
        catch(Exception){CopyButton.Content="Copy failed";}
        CopyButton.Content="Copy image";
    }
}
