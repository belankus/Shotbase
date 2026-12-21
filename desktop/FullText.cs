using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.System;

namespace Shotbase;

public sealed partial class Gallery
{
    sealed record Excerpt(long Id,string Snippet);
    sealed record SearchResult(Dictionary<long,uint> Hits,Excerpt[] Previews);
    Dictionary<long,uint> searchHits=new();
    string hitQuery="";
    int searchVersion;
    bool libraryReady,quickPending;
    Action refreshQuick;

    void UpdateSearchHint()
    {
        Search.PlaceholderText=GalleryTools.ActualWidth<475?"Search":
            ocrSupported?"Search names, apps and text":"Search filenames and apps";
        ToolTipService.SetToolTip(Search,ocrSupported?
            "Search filenames, apps and recognized text (Ctrl+F)":"Find screenshots (Ctrl+F)");
    }

    void SearchLibraryReady()
    {
        libraryReady=true;
        if(quickPending){
            quickPending=false;
            DispatcherQueue.TryEnqueue(QuickSearch);
        }else refreshQuick?.Invoke();
    }

    static string[] Terms(string query)=>query.Split((char[])null,StringSplitOptions.RemoveEmptyEntries);

    static bool MatchesSearch(Entry entry,string[] terms,uint hits)
    {
        for(int i=0;i<terms.Length;i++){
            if(i<32 && (hits & (1u<<i))!=0)continue;
            if(!entry.Name.Contains(terms[i],StringComparison.OrdinalIgnoreCase) &&
                !(entry.App??"Unknown").Contains(terms[i],StringComparison.OrdinalIgnoreCase))return false;
        }
        return true;
    }

    async Task<SearchResult> QueryText(string[] terms,bool preview,Func<bool> current)
    {
        if(terms.Length==0 || !ocrSupported)return new(new(),Array.Empty<Excerpt>());
        if(terms.Length>32 || terms.Any(t=>t.Length>256))
            throw new ArgumentException("Use up to 32 words of 256 characters each.");
        await requests.WaitAsync();
        try{
            if(closing || !current())return null;
            return (await Task.Run(()=>Agent.RequestAsync<SearchResult>("ocr.search",new {terms,preview}))).Data;
        }finally{
            requests.Release();
            if(pending && !closing){pending=false;Rescan();}
        }
    }

    void ClearSearchHits()
    {
        searchVersion++;
        searchHits.Clear();
        hitQuery="";
    }

    void RefreshSearchResults()
    {
        if(!string.IsNullOrWhiteSpace(Search.Text))SearchLibrary(true);
        refreshQuick?.Invoke();
    }

    async void SearchLibrary(bool refresh=false)
    {
        var query=Search.Text;
        var terms=Terms(query);
        if(!ocrSupported || terms.Length==0){
            ClearSearchHits();
            Refilter();
            return;
        }
        int version=++searchVersion;
        bool Current()=>!closing && version==searchVersion && query==Search.Text;
        if(!refresh){
            Status.Text="Searching…";
            ClearFilters.Visibility=Visibility.Visible;
            await Task.Delay(180);
        }
        if(!Current())return;
        try{
            var result=await QueryText(terms,false,Current);
            if(!Current() || result==null)return;
            if(refresh && hitQuery==query && searchHits.Count==result.Hits.Count &&
                result.Hits.All(p=>searchHits.GetValueOrDefault(p.Key)==p.Value))return;
            hitQuery=query;
            searchHits=result.Hits;
            if(refresh){regroup=true;UpdateTimeline(latest);}
            else Refilter();
        }catch(Exception ex){
            if(!Current())return;
            ClearSearchHits();
            Refilter();
            Status.Text="Text search unavailable. "+ex.Message;
        }
    }

    void QuickSearchClick(object sender,RoutedEventArgs e)=>QuickSearch();
    void QuickSearchKey(KeyboardAccelerator sender,KeyboardAcceleratorInvokedEventArgs args)
    {
        if(!ocrSupported || Viewer.Visibility==Visibility.Visible)return;
        args.Handled=true;
        QuickSearch();
    }

    internal async void QuickSearch()
    {
        if(!libraryReady){quickPending=true;return;}
        if(!ocrSupported || closing || refreshQuick!=null)return;
        if(Viewer.Visibility==Visibility.Visible)ClosePreview();
        var input=new TextBox{PlaceholderText="Filename, application or recognized text",MaxLength=256};
        AutomationProperties.SetName(input,"Quick Search query");
        var hint=new TextBlock{Opacity=.75,FontSize=13,TextWrapping=TextWrapping.Wrap};
        var list=new ListView{IsItemClickEnabled=true,SelectionMode=ListViewSelectionMode.Single,
            MaxHeight=Math.Clamp(Root.ActualHeight-320,100,430)};
        AutomationProperties.SetName(list,"Quick Search results");
        var panel=new StackPanel{Spacing=10};
        panel.Children.Add(input);
        panel.Children.Add(hint);
        panel.Children.Add(list);
        var dialog=new ContentDialog{XamlRoot=Root.XamlRoot,Title="Quick Search",Content=panel,
            PrimaryButtonText="Show in gallery",CloseButtonText="Close",IsPrimaryButtonEnabled=false};
        int generation=0;
        long? chosen=null;
        bool active=true;
        List<long> ids=new();
        void Pick(int index){
            if(index<0 || index>=ids.Count)return;
            chosen=ids[index];
            dialog.Hide();
        }

        async void Find(){
            int request=++generation;
            bool Current()=>active && !closing && generation==request;
            var words=Terms(input.Text);
            list.Items.Clear();
            ids.Clear();
            dialog.IsPrimaryButtonEnabled=false;
            hint.Text="Searching…";
            if(words.Length>0)await Task.Delay(160);
            if(!Current())return;
            try{
                var result=await QueryText(words,true,Current);
                if(!Current() || result==null)return;
                var rank=result.Previews.Select((item,i)=>(item,i)).ToDictionary(p=>p.item.Id);
                var matches=latest.Where(e=>MatchesSearch(e,words,result.Hits.GetValueOrDefault(e.Id)))
                    .OrderBy(e=>rank.TryGetValue(e.Id,out var match)?match.i:int.MaxValue)
                    .ThenByDescending(e=>e.FileTimeUtc).ThenByDescending(e=>e.Id).ToList();
                foreach(var entry in matches.Take(8)){
                    ids.Add(entry.Id);
                    string detail=rank.TryGetValue(entry.Id,out var hit)
                        ?hit.item.Snippet.Replace('\n',' '):entry.App??"Unknown";
                    var row=new StackPanel{Spacing=2,Padding=new Thickness(0,4,0,4)};
                    row.Children.Add(new TextBlock{Text=entry.Name,FontWeight=Microsoft.UI.Text.FontWeights.SemiBold,
                        TextTrimming=TextTrimming.CharacterEllipsis});
                    row.Children.Add(new TextBlock{Text=detail,Opacity=.75,FontSize=12,
                        TextTrimming=TextTrimming.CharacterEllipsis});
                    var item=new ListViewItem{Content=row,HorizontalContentAlignment=HorizontalAlignment.Stretch};
                    AutomationProperties.SetName(item,entry.Name+" · "+detail);
                    list.Items.Add(item);
                }
                hint.Text=matches.Count==0?"No matches":words.Length==0?"Recent screenshots · All folders":
                    $"{matches.Count:N0} found · ↑ ↓ to select · Enter to open";
                if(ids.Count>0)list.SelectedIndex=0;
                dialog.IsPrimaryButtonEnabled=words.Length>0 && ids.Count>0;
            }catch(Exception ex){if(Current())hint.Text=ex.Message;}
        }
        list.ItemClick+=(_,e)=>Pick(list.Items.IndexOf(e.ClickedItem));
        input.TextChanged+=(_,_)=>Find();
        input.PreviewKeyDown+=(_,e)=>{
            if(ids.Count==0)return;
            if(e.Key==VirtualKey.Enter){e.Handled=true;Pick(list.SelectedIndex);}
            else if(e.Key==VirtualKey.Down || e.Key==VirtualKey.Up){
                e.Handled=true;
                list.SelectedIndex=Math.Clamp(list.SelectedIndex+(e.Key==VirtualKey.Down?1:-1),0,ids.Count-1);
                list.ScrollIntoView(list.SelectedItem);
            }
        };
        dialog.Opened+=(_,_)=>{input.Focus(FocusState.Programmatic);Find();};
        refreshQuick=Find;
        ContentDialogResult action;
        try{action=await dialog.ShowAsync();}
        catch(Exception ex){if(!closing)ReportError("Cannot open Quick Search. "+ex.Message);return;}
        finally{active=false;refreshQuick=null;}
        if(closing)return;
        if(action==ContentDialogResult.Primary){
            ClearClick(null,null);
            Search.Text=input.Text;
            Search.Focus(FocusState.Programmatic);
        }else if(chosen is long id){
            LeaveSettings(false);
            if(!ordered.Any(s=>s.Entry.Id==id))ClearClick(null,null);
            int index=ordered.FindIndex(s=>s.Entry.Id==id);
            if(index<0){ReportError("Screenshot no longer available.");return;}
            if(page!=index/PageSize)ChangePage(index/PageSize-page);
            OpenPreview(ordered[index]);
        }
    }
}
