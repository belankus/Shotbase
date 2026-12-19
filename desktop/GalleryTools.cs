using System;
using System.IO;
using System.Linq;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Input;
using Windows.Storage;
using Windows.System;

namespace Shotbase;

public sealed partial class Gallery
{
    string[] ranked=Array.Empty<string>();
    bool expandedApps;
    string[] visibleApps=Array.Empty<string>();
    static string ZoomFile=>Path.Combine(Agent.Home,"thumbnail-size.txt");

    void InitializeGalleryTools()
    {
        try{
            if(File.Exists(ZoomFile) && int.TryParse(File.ReadAllText(ZoomFile),out int size)
                && size>=Zoom.Minimum && size<=Zoom.Maximum)Zoom.Value=size;
        }catch(Exception ex){ReportError(ex.Message);}
        Zoom.ValueChanged+=(_,_)=>{
            SizeTiles();
            try{
                Directory.CreateDirectory(Agent.Home);
                File.WriteAllText(ZoomFile,((int)Zoom.Value).ToString());
            }catch(Exception ex){ReportError("Could not save thumbnail size. "+ex.Message);}
        };
        GalleryTools.SizeChanged+=(_,_)=>{
            double width=GalleryTools.ActualWidth;
            bool roomy=width>=865;
            AppFilter.Width=width<475?105:164;
            Search.PlaceholderText=width<475?"Search":"Search filenames and apps";
            GalleryHeader.Width=width>1120?Math.Min(654,width*.53):double.NaN;
            GalleryHeader.HorizontalAlignment=width>1120?HorizontalAlignment.Right:HorizontalAlignment.Stretch;
            Grid.SetRow(GalleryHeader,roomy?0:1);
            Grid.SetColumn(GalleryHeader,roomy?1:0);
            Grid.SetColumnSpan(GalleryHeader,roomy?1:3);
            LibraryTitle.MaxWidth=Math.Max(60,roomy?width*.27:width-173);
            LibraryTitle.FontSize=width<445?17:width>1000?29:25;
            Zoom.Width=Math.Clamp(width*.19,72,224);
        };
        Shots.GotFocus+=FocusTile;
        Shots.LostFocus+=FocusTile;
        Shots.KeyDown+=TileKey;
    }

    void ToggleSection(object sender,RoutedEventArgs e)
    {
        bool apps=ReferenceEquals(sender,AppsToggle);
        var section=apps?AppsSection:CollectionsSection;
        bool show=section.Visibility!=Visibility.Visible;
        section.Visibility=show?Visibility.Visible:Visibility.Collapsed;
        var toggle=(Button)sender;
        (apps?AppsArrow:CollectionsArrow).Glyph=show?"\uE70D":"\uE76C";
        AutomationProperties.SetItemStatus(toggle,show?"Expanded":"Collapsed");
    }

    void RankApps(Entry[] items)
    {
        ranked=items.Where(x=>!string.IsNullOrWhiteSpace(x.App))
            .GroupBy(x=>x.App,StringComparer.OrdinalIgnoreCase)
            .OrderByDescending(g=>g.Count()).ThenBy(g=>g.Key,StringComparer.OrdinalIgnoreCase)
            .Select(g=>g.Key).ToArray();
    }

    void ShowMoreApps(object sender,RoutedEventArgs e)
    {
        expandedApps=!expandedApps;
        RenderApps();
    }

    void RenderApps()
    {
        NoApps.Visibility=ranked.Length==0?Visibility.Visible:Visibility.Collapsed;
        ShowApps.Visibility=ranked.Length>5?Visibility.Visible:Visibility.Collapsed;
        ShowApps.Content=expandedApps?"Show less":"Show all";
        var names=expandedApps?ranked:ranked.Take(5).ToArray();
        if(!names.SequenceEqual(visibleApps)){
            visibleApps=names;
            AppLinks.Children.Clear();
            foreach(var name in names){
                var row=new StackPanel {Orientation=Orientation.Horizontal,Spacing=10};
                var badge=new Grid {Width=18,Height=18};
                SetBadge(badge,name);
                row.Children.Add(badge);
                row.Children.Add(new TextBlock {Text=name,MaxWidth=127,TextTrimming=TextTrimming.CharacterEllipsis});
                var button=new Button {Content=row,Tag=name};
                AutomationProperties.SetName(button,"Filter by "+name);
                ToolTipService.SetToolTip(button,name);
                button.Click+=(_,_)=>{
                    LeaveSettings(false);
                    AppFilter.SelectedIndex=Array.IndexOf(appChoices,name);
                    if(wide==false)Navigation.IsPaneOpen=false;
                };
                AppLinks.Children.Add(button);
            }
        }
        HighlightApp();
    }

    void HighlightApp()
    {
        foreach(Button link in AppLinks.Children)
            link.Style=(Style)Root.Resources[!InSettings && (string)link.Tag==selectedApp?"ActiveNav":"NavButton"];
    }

    Grid hoveredTile,focusedTile;
    static void ShowQuick(Grid tile,bool visible)
    {
        if(tile?.FindName("Quick") is not Grid quick)return;
        var next=visible?Visibility.Visible:Visibility.Collapsed;
        if(quick.Visibility==next)return;
        quick.Visibility=next;
        if(visible)FadeIn(quick);
    }

    void TileReady(object sender,RoutedEventArgs e)
    {
        ShowQuick((Grid)sender,ReferenceEquals(sender,focusedTile));
        if(((Grid)sender).DataContext is Shot shot && shot.Entry.Id==restoreQuickId){
            restoreQuickId=0;
            DispatcherQueue.TryEnqueue(()=>{
                if(!InSettings && Viewer.Visibility!=Visibility.Visible && Shots.ContainerFromItem(shot) is GridViewItem item){
                    item.Focus(FocusState.Programmatic);
                    FocusTile(null,null);
                }
            });
        }
    }
    long restoreQuickId;
    void TileGone(object sender,RoutedEventArgs e)
    {
        if(ReferenceEquals(sender,hoveredTile))hoveredTile=null;
        if(ReferenceEquals(sender,focusedTile))focusedTile=null;
    }
    void TileEnter(object sender,PointerRoutedEventArgs e)
    {
        hoveredTile=(Grid)sender;
        ShowQuick(hoveredTile,true);
    }
    void TileExit(object sender,PointerRoutedEventArgs e)
    {
        if(ReferenceEquals(sender,hoveredTile))hoveredTile=null;
        if(!ReferenceEquals(sender,focusedTile))ShowQuick((Grid)sender,false);
    }

    void FocusTile(object sender,RoutedEventArgs e)
    {
        if(Root.XamlRoot==null)return;
        var node=FocusManager.GetFocusedElement(Root.XamlRoot) as DependencyObject;
        while(node!=null && node is not GridViewItem)node=VisualTreeHelper.GetParent(node);
        var tile=(node as GridViewItem)?.ContentTemplateRoot as Grid;
        if(focusedTile!=hoveredTile && focusedTile!=tile)ShowQuick(focusedTile,false);
        focusedTile=tile;
        ShowQuick(tile,true);
    }

    void TileKey(object sender,KeyRoutedEventArgs args)
    {
        if(focusedTile?.DataContext is not Shot shot || args.Key!=VirtualKey.F10)return;
        args.Handled=true;
        ShowActions(focusedTile,shot);
    }

    async void QuickStar(object sender,RoutedEventArgs e)
    {
        if(((FrameworkElement)sender).DataContext is Shot shot)await ToggleStar(shot);
    }
    async System.Threading.Tasks.Task ToggleStar(Shot shot)
    {
        var scroll=Scroller(Shots);
        double top=scroll?.VerticalOffset??0;
        restoreQuickId=ReferenceEquals(focusedTile?.DataContext,shot)?shot.Entry.Id:0;
        await Load("shots.favorite",new {shotId=shot.Entry.Id,enabled=!shot.Entry.Favorite});
        if(InSettings || Viewer.Visibility==Visibility.Visible)return;
        Shots.UpdateLayout();
        scroll?.ChangeView(null,top,null,true);
        DispatcherQueue.TryEnqueue(()=>{restoreQuickId=0;FocusTile(null,null);});
    }
    void QuickCopy(object sender,RoutedEventArgs e)
    {
        if(((FrameworkElement)sender).DataContext is Shot shot)CopyShot(shot);
    }
    async void CopyShot(Shot shot)
    {
        try{
            CopyToClipboard(await StorageFile.GetFileFromPathAsync(shot.Location));
            Status.Text="Image copied";
            await System.Threading.Tasks.Task.Delay(1300);
            if(Status.Text=="Image copied")UpdateStatus();
        }catch(Exception){ReportError("Could not copy image. Check the source file.");}
    }
    void MoreActions(object sender,RoutedEventArgs e)
    {
        var anchor=(FrameworkElement)sender;
        if(anchor.DataContext is Shot shot)ShowActions(anchor,shot);
    }

    void ShowActions(FrameworkElement anchor,Shot shot)
    {
        var menu=new MenuFlyout();
        void Add(string text,RoutedEventHandler action)
        {
            var item=new MenuFlyoutItem {Text=text};
            item.Click+=action;
            menu.Items.Add(item);
        }
        Add("Open preview",(_,_)=>OpenPreview(shot));
        Add(shot.FavoriteAction,async (_,_)=>await ToggleStar(shot));
        Add("Copy image",(_,_)=>CopyShot(shot));
        Add("Show in folder",async (_,_)=>{
            try{
                var file=await StorageFile.GetFileFromPathAsync(shot.Location);
                var options=new FolderLauncherOptions();
                options.ItemsToSelect.Add(file);
                if(!await Launcher.LaunchFolderAsync(await file.GetParentAsync(),options))
                    ReportError("Could not open folder.");
            }catch(Exception){ReportError("Could not open folder.");}
        });
        menu.ShowAt(anchor);
    }
}
