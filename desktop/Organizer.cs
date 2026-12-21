using System;
using System.Collections.Generic;
using System.Linq;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;

namespace Shotbase;

public sealed partial class Gallery
{
    const int PageSize=60;
    int page;
    DateTime localToday;
    Album[] albums=Array.Empty<Album>();
    string[] failures=Array.Empty<string>();
    // Positive values are persistent collection IDs.
    const long All=0, Stars=-1;
    long filter;
    bool? wide;
    bool resetting;

    void InitializeOrganizer()
    {
        InitializeGalleryTools();
        Root.SizeChanged+=(_,_)=>{
            bool inline=Root.ActualWidth>=740;
            if(wide==inline)return;
            wide=inline;
            SettingsMenu.Visibility=inline?Visibility.Collapsed:Visibility.Visible;
            Preferences.Padding=new Thickness(inline?20:10,12,0,0);
            if(InSettings)restorePane=inline;
            Navigation.DisplayMode=inline?SplitViewDisplayMode.Inline:SplitViewDisplayMode.Overlay;
            Navigation.IsPaneOpen=inline;
        };
    }

    void ToggleSidebar(object sender,RoutedEventArgs e) => Navigation.IsPaneOpen=!Navigation.IsPaneOpen;
    void SearchKey(KeyboardAccelerator sender,KeyboardAcceleratorInvokedEventArgs args)
    {
        if(InSettings || Viewer.Visibility==Visibility.Visible)return;
        args.Handled=true;
        Search.Focus(FocusState.Keyboard);
        Search.SelectAll();
    }

    bool contextEnabled;
    string excludedApps,selectedApp;
    string[] appChoices=Array.Empty<string>();

    void AppChanged(object sender,SelectionChangedEventArgs args)
    {
        if(resetting || Shots==null)return;
        LeaveSettings(false);
        selectedApp=AppFilter.SelectedIndex>0?(string)AppFilter.SelectedItem:null;
        HighlightApp();
        Refilter();
    }

    async void ContextSettings(object sender,RoutedEventArgs args)
    {
        var enabled=new CheckBox { Content="Estimate source apps",IsChecked=contextEnabled };
        var apps=new TextBox { Header="Excluded apps (comma-separated)",PlaceholderText="chrome.exe, Teams",Text=excludedApps,MaxLength=1024 };
        var panel=new StackPanel { Spacing=12 };
        panel.Children.Add(new TextBlock {TextWrapping=TextWrapping.Wrap,
            Text="If enabled, Shotbase checks the active app and the window under the pointer every 150 ms and detects Win + Shift + S and Snipping Tool overlays to estimate the source. Without a capture signal it uses the last 5 seconds. Evidence stays in memory for up to 30 seconds. Labels are saved locally. Pause clears the buffer. No window titles are collected."});
        panel.Children.Add(enabled);
        panel.Children.Add(apps);
        panel.Children.Add(new TextBlock {TextWrapping=TextWrapping.Wrap,
            Text="Excluded apps still have their screenshots indexed without estimates. Use Exclude subfolder to keep images out of the library."});
        var dialog=new ContentDialog { XamlRoot=Root.XamlRoot,Title="Application context · Experimental",
            Content=panel,PrimaryButtonText="Save",CloseButtonText="Cancel" };
        if(await dialog.ShowAsync()==ContentDialogResult.Primary)
            await Load("context.configure",new { enabled=enabled.IsChecked==true,excludedApps=apps.Text });
    }

    async void EditApp(object sender,RoutedEventArgs args)
    {
        var id=ordered[cursor].Entry.Id;
        var input=new TextBox { Text=latest.First(e=>e.Id==id).App??"",MaxLength=80,Header="Application name" };
        AutomationProperties.SetName(input,"Application name");
        var rows=new StackPanel {Spacing=3};
        var hint=new TextBlock {TextWrapping=TextWrapping.Wrap,FontSize=12};
        var reset=new Button {Content="Use automatic icon"};
        var panel=new StackPanel {Spacing=8};
        panel.Children.Add(input);
        var source=latest.First(e=>e.Id==id).DetectedApp;
        var scope=new ComboBox { Header="Apply name to", HorizontalAlignment=HorizontalAlignment.Stretch };
        if(!string.IsNullOrEmpty(source)){
            scope.Header=new TextBlock { Text=$"Apply name to ({source}.exe)",TextWrapping=TextWrapping.Wrap };
            scope.Items.Add("This and future screenshots");
            scope.Items.Add("This screenshot only");
            scope.Items.Add("This one and forget the saved name");
            scope.SelectedIndex=0;
            panel.Children.Add(scope);
        }
        panel.Children.Add(hint);
        panel.Children.Add(reset);
        panel.Children.Add(new ScrollViewer {Content=rows,MaxHeight=Math.Clamp(Root.ActualHeight-(scope.Items.Count>0?480:400),100,300)});
        var dialog=new ContentDialog { XamlRoot=Root.XamlRoot,Title="Edit app",Content=panel,
            PrimaryButtonText="Save",CloseButtonText="Cancel" };
        CatalogApp selected=null;
        bool automatic=false;
        void Update(){
            string label=input.Text.Trim();
            dialog.IsPrimaryButtonEnabled=label.Length>0 &&
                !new[]{"Unknown","All apps"}.Contains(label,StringComparer.OrdinalIgnoreCase);
            var mapped=catalog.Mappings.ContainsKey(label);
            reset.Visibility=selected!=null || (mapped && !automatic)?Visibility.Visible:Visibility.Collapsed;
            hint.Text=selected!=null?$"Use the {selected.Name} icon for every screenshot with this label. You can rename the label.":
                mapped && !automatic?$"Saved icon for this label: {catalog.Resolve(label,out _)?.Name}":
                "Search by name or executable, or enter a custom label. Select an app to use its icon.";
            rows.Children.Clear();
            foreach(var app in catalog.Search(label).Take(12)){
                var icon=new Grid {Width=24,Height=24};
                SetBadge(icon,app.Name,app);
                var row=new StackPanel {Orientation=Orientation.Horizontal,Spacing=10};
                row.Children.Add(icon);
                var lines=new StackPanel {Width=210};
                lines.Children.Add(new TextBlock {Text=app.Name,TextTrimming=TextTrimming.CharacterEllipsis});
                lines.Children.Add(new TextBlock {Text=app.Exe.Length>0?app.Exe:app.Id,FontSize=11,Opacity=.75,TextTrimming=TextTrimming.CharacterEllipsis});
                row.Children.Add(lines);
                var button=new Button {Content=row,HorizontalAlignment=HorizontalAlignment.Stretch};
                AutomationProperties.SetName(button,"Choose "+app.Name);
                ToolTipService.SetToolTip(button,app.Id);
                button.Click+=(_,_)=>{selected=app;automatic=false;input.Text=app.Name;Update();};
                rows.Children.Add(button);
            }
        }
        reset.Click+=(_,_)=>{selected=null;automatic=true;Update();};
        input.TextChanged+=(_,_)=>{automatic=false;Update();};
        Update();
        CatalogChanged+=Update;
        try{
            if(await dialog.ShowAsync()!=ContentDialogResult.Primary)return;
        }finally{CatalogChanged-=Update;}
        var label=input.Text.Trim();
        await Load("shots.app",new { shotId=id,app=label,scope=scope.SelectedIndex switch {0=>"future",2=>"forget",_=>"single"} });
        if((selected!=null || automatic) && latest.Any(x=>x.Id==id && x.App==label)){
            try{ApplyCatalog(await CatalogRequest("catalog.map",new {label,id=selected?.Id??""}));}
            catch(Exception ex){Notice.Text="Could not save icon. "+ex.Message;}
        }
    }

    async void ClearApp(object sender,RoutedEventArgs args)=>
        await Load("shots.app",new { shotId=ordered[cursor].Entry.Id,app="" });

    void SetLibrary(Listing data)
    {
        failures=data.Failed;
        contextEnabled=data.ContextEnabled;
        excludedApps=data.ExcludedApps;
        ContextButton.Content=contextEnabled?"Application context · On":"Application context · Off";
        var choices=data.Items.Select(e=>e.App??"Unknown").Distinct(StringComparer.OrdinalIgnoreCase)
            .OrderBy(n=>n,StringComparer.OrdinalIgnoreCase).Prepend("All apps").ToArray();
        if(!choices.SequenceEqual(appChoices))
        {
            resetting=true;
            appChoices=choices;
            AppFilter.ItemsSource=choices;
            AppFilter.SelectedIndex=Math.Max(0,Array.FindIndex(choices,n=>string.Equals(n,selectedApp,StringComparison.OrdinalIgnoreCase)));
            selectedApp=AppFilter.SelectedIndex>0?(string)AppFilter.SelectedItem:null;
            resetting=false;
        }
        RankApps(data.Items);
        var incoming=data.Collections??Array.Empty<Album>();
        if(albums.Length!=incoming.Length || albums.Zip(incoming).Any(pair=>
            pair.First.Id!=pair.Second.Id || pair.First.Name!=pair.Second.Name ||
            !pair.First.ShotIds.SequenceEqual(pair.Second.ShotIds))) regroup=true;
        albums=incoming;
        if(filter>0 && !albums.Any(a=>a.Id==filter)){filter=All;page=0;}
        UpdateSidebar();
        UpdateTimeline(data.Items);
        StartCatalog();
        UpdateStatus();
    }

    void UpdateSidebar()
    {
        var selected=albums.FirstOrDefault(a=>a.Id==filter);
        LibraryTitle.Text=selected?.Name??(filter==Stars?"Favorites":"All screenshots");
        ToolTipService.SetToolTip(LibraryTitle,LibraryTitle.Text);
        var accent=(Style)Root.Resources["ActiveNav"];
        var normal=(Style)Root.Resources["NavButton"];
        RenderApps();
        SettingsButton.Style=InSettings?accent:normal;
        AutomationProperties.SetItemStatus(SettingsButton,InSettings?"Current page":"");
        AllButton.Style=!InSettings && filter==All?accent:normal;
        FavoritesButton.Style=!InSettings && filter==Stars?accent:normal;
        DeleteAlbum.Visibility=selected==null?Visibility.Collapsed:Visibility.Visible;
        AlbumLinks.Children.Clear();
        foreach(var album in albums)
        {
            var row=new StackPanel {Orientation=Orientation.Horizontal,Spacing=10};
            row.Children.Add(new FontIcon {Glyph="\uE8B7",FontSize=16});
            row.Children.Add(new TextBlock {Text=album.Name,MaxWidth=137,TextTrimming=TextTrimming.CharacterEllipsis});
            var link=new Button {
                HorizontalAlignment=HorizontalAlignment.Stretch,
                HorizontalContentAlignment=HorizontalAlignment.Left,
                Style=!InSettings && album.Id==filter?accent:normal,
                Content=row
            };
            AutomationProperties.SetName(link,album.Name);
            ToolTipService.SetToolTip(link,album.Name);
            link.Click+=(_,_)=>SelectFilter(album.Id);
            AlbumLinks.Children.Add(link);
        }
    }

    IEnumerable<Entry> Filtered(IEnumerable<Entry> entries)
    {
        var words=Terms(Search.Text);
        var hits=hitQuery==Search.Text?searchHits:null;
        var ids=albums.FirstOrDefault(a=>a.Id==filter)?.ShotIds.ToHashSet();
        return entries.Where(e=>(filter!=Stars||e.Favorite) && (ids==null||ids.Contains(e.Id))
            && (selectedApp==null || string.Equals(e.App??"Unknown",selectedApp,StringComparison.OrdinalIgnoreCase))
            && MatchesSearch(e,words,hits?.GetValueOrDefault(e.Id)??0));
    }

    void UpdateStatus()
    {
        int count=ordered.Count;
        bool filtered=selectedApp!=null || filter!=All || !string.IsNullOrWhiteSpace(Search.Text);
        ClearFilters.Visibility=filtered?Visibility.Visible:Visibility.Collapsed;
        Status.Text=count switch {
            0 when filtered=>"No matches",
             0=>"Add a folder or copy screenshots into the inbox.",
             1=>"1 screenshot", _=>$"{count} screenshots"
        };
        if(failures.Length>0) Status.Text+=" · Could not read: "+string.Join(", ",failures);
        int pages=Math.Max(1,(count+PageSize-1)/PageSize);
        page=Math.Clamp(page,0,pages-1);
        Pages.Visibility=pages>1?Visibility.Visible:Visibility.Collapsed;
        PageLabel.Text=$"{page+1} / {pages}";
        PagePrev.IsEnabled=page>0;
        PageNext.IsEnabled=page+1<pages;
    }

    void SelectFilter(long id)
    {
        if(InSettings && filter==id){LeaveSettings();return;}
        LeaveSettings(false);
        filter=id;
        if(wide==false)Navigation.IsPaneOpen=false;
        UpdateSidebar();
        Refilter();
    }
    void AllClick(object sender,RoutedEventArgs e)=>SelectFilter(All);
    void FavoritesClick(object sender,RoutedEventArgs e)=>SelectFilter(Stars);
    void SearchChanged(object sender,TextChangedEventArgs e)
    {
        if(!resetting && Shots!=null) SearchLibrary();
    }
    void ClearClick(object sender,RoutedEventArgs e)
    {
        resetting=true;
        selectedApp=null;
        AppFilter.SelectedIndex=0;
        ClearSearchHits();
        Search.Text="";
        resetting=false;
        SelectFilter(All);
    }
    void Refilter()
    {
        page=0;
        regroup=true;
        UpdateTimeline(latest);
        Scroller(Shots)?.ChangeView(null,0,null,true);
    }
    void ChangePage(int delta)
    {
        page+=delta;
        RenderPage();
        Scroller(Shots)?.ChangeView(null,0,null,true);
    }
    void PageBack(object sender,RoutedEventArgs e)=>ChangePage(-1);
    void PageForward(object sender,RoutedEventArgs e)=>ChangePage(1);

    async void NewAlbum(object sender,RoutedEventArgs e)
    {
        long? shotId=Viewer.Visibility==Visibility.Visible?ordered[cursor].Entry.Id:null;
        var input=new TextBox { PlaceholderText="Collection name",MaxLength=64 };
        AutomationProperties.SetName(input,"Collection name");
        var dialog=new ContentDialog {
            XamlRoot=Root.XamlRoot,Title="New collection",Content=input,
            PrimaryButtonText="Create",CloseButtonText="Cancel",
            DefaultButton=ContentDialogButton.Primary,IsPrimaryButtonEnabled=false
        };
        input.TextChanged+=(_,_)=>{
            bool exists=albums.Any(a=>string.Equals(a.Name,input.Text.Trim(),StringComparison.OrdinalIgnoreCase));
            dialog.IsPrimaryButtonEnabled=!string.IsNullOrWhiteSpace(input.Text)&&!exists;
            input.Header=exists?"Name already in use":"Collection name";
        };
        if(await dialog.ShowAsync()==ContentDialogResult.Primary)
            await Load("collections.create",new {name=input.Text.Trim(),shotId});
    }

    async void DeleteClick(object sender,RoutedEventArgs e)
    {
        var album=albums.FirstOrDefault(a=>a.Id==filter);
        if(album==null)return;
        var dialog=new ContentDialog {
            XamlRoot=Root.XamlRoot,Title="Delete collection?",
            Content=$"Delete “{album.Name}”? Your screenshots, favorites and other collections will stay intact.",
            PrimaryButtonText="Delete",CloseButtonText="Cancel"
        };
        if(await dialog.ShowAsync()==ContentDialogResult.Primary)
            await Load("collections.delete",new {collectionId=album.Id});
    }

    void ShowMemberships(long shotId)
    {
        var item=latest.FirstOrDefault(e=>e.Id==shotId);
        if(item==null)return;
        SetBadge(InspectorBadge,item.App??"Unknown");
        ApplicationText.Text=item.AppSource switch {
            "estimated"=>item.App+" · Estimated"+(item.AppReason switch {
                "agreement"=>"\nHigh confidence · Pointer and focus agree",
                "screen"=>"\nMedium confidence · Full screen, active app",
                "pointer"=>"\nLow confidence · Window under pointer",
                "foreground"=>"\nMedium confidence · Active app",
                _=>""
            }),
            "manual"=>item.App+" · Manual",
            "cleared"=>"Unknown · Cleared manually",
            _=>"Unknown · "+(item.AppReason switch {
                "disabled"=>"App detection was off",
                "ambiguous"=>"More than one window was active",
                "blocked"=>"An app was excluded or unavailable",
                "dimensions"=>"Image larger than the active window",
                "composite"=>"Possible composite without a capture signal",
                "pointer_moved"=>"Pointer changed windows before capture",
                "timestamp"=>"File times do not match capture",
                "unstable"=>"No stable window before capture",
                "cancelled"=>"Capture cancelled or expired",
                _=>"No capture event available"
            })+(!contextEnabled?"\nEnable Application context in Settings for future screenshots.":"")
        };
        FavoriteButton.Content=item.Favorite?"★  Remove favorite":"☆  Add favorite";
        AutomationProperties.SetName(FavoriteButton,item.Favorite?"Remove favorite":"Add favorite");
        Memberships.Children.Clear();
        foreach(var album in albums)
        {
            var check=new CheckBox {
                Content=new TextBlock {Text=album.Name,TextWrapping=TextWrapping.Wrap},
                IsChecked=album.ShotIds.Contains(shotId)
            };
            AutomationProperties.SetName(check,album.Name);
            check.Click+=async (_,_)=>{
                check.IsEnabled=false;
                await Load("collections.setMembership",new {shotId,collectionId=album.Id,enabled=check.IsChecked==true});
                if(Viewer.Visibility==Visibility.Visible)ShowMemberships(ordered[cursor].Entry.Id);
            };
            Memberships.Children.Add(check);
        }
    }

    async void FavoriteClick(object sender,RoutedEventArgs e)
    {
        var item=latest.FirstOrDefault(x=>x.Id==ordered[cursor].Entry.Id);
        if(item==null)return;
        FavoriteButton.IsEnabled=false;
        try { await Load("shots.favorite",new {shotId=item.Id,enabled=!item.Favorite}); }
        finally { FavoriteButton.IsEnabled=true; }
    }
}
