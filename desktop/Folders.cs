using System.Collections.Generic;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Controls.Primitives;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using Microsoft.UI.Xaml.Automation;
using System;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Windows.Storage.Pickers;

namespace Shotbase;

public sealed partial class Gallery
{
    async void AddFolder(object sender,RoutedEventArgs e)
    {
        try
        {
            var picker = new FolderPicker { SuggestedStartLocation = PickerLocationId.PicturesLibrary };
            picker.FileTypeFilter.Add("*");
            WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(this));
            var folder = await picker.PickSingleFolderAsync();
            if (folder == null) return;
            var dialog = new ContentDialog {
                XamlRoot=Root.XamlRoot, Title="Add screenshot folder?",
                Content=folder.Path+Environment.NewLine+Environment.NewLine+"Shotbase will index PNG and JPEG files in this folder and all subfolders locally.",
                PrimaryButtonText="Add folder", CloseButtonText="Cancel"
            };
            if (await dialog.ShowAsync()==ContentDialogResult.Primary)
                await IndexFolder(folder.Path,true);
        }
        catch (Exception ex) { ReportError("Could not choose folder. "+ex.Message); }
    }

    async void TogglePause(object sender,RoutedEventArgs e)
    {
        if(scanVisible){ScanFlyout.ShowAt(PauseButton);return;}
        if(!paused && !Reload.IsEnabled && Agent.InterruptScan()) return;
        PauseButton.IsEnabled=false;
        try { await Load("indexing.pause",new {paused=!paused}); }
        finally { PauseButton.IsEnabled=true; }
    }

    void ShowFolders(Listing listing)
    {
        paused=listing.Paused;
        if(!paused && pauseRequested && !scanRunning)ClearScan();
        if(!scanVisible)RestoreMonitoring();
        Offline.Visibility=listing.Offline.Length==0?Visibility.Collapsed:Visibility.Visible;
        Offline.Text="Folder unavailable · "+string.Join(", ", listing.Offline);
        UpdateFolders(listing);
    }

    void RestoreMonitoring()
    {
        Monitoring.Text=paused?"Paused":"Active";
        var action=paused?"Resume":"Pause";
        PauseButton.IsEnabled=true;
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(PauseButton,action);
        ToolTipService.SetToolTip(PauseButton,action+" monitoring");
        MonitorDot.Fill=new Microsoft.UI.Xaml.Media.SolidColorBrush(paused?Microsoft.UI.Colors.SlateGray:Microsoft.UI.Colors.MediumSeaGreen);
    }
    void UpdateFolders(Listing listing)
    {
        var counts=new Dictionary<string,int>(StringComparer.OrdinalIgnoreCase);
        foreach(var entry in listing.Items)
            for(var dir=Path.GetDirectoryName(entry.Path);dir!=null;dir=Path.GetDirectoryName(dir))
                counts[dir]=counts.GetValueOrDefault(dir)+1;
        if(folderState!=null && listing.Roots.SequenceEqual(folderState.Roots)
            && listing.Excluded.SequenceEqual(folderState.Excluded)
            && listing.Offline.SequenceEqual(folderState.Offline) && listing.Paused==folderState.Paused
            && counts.Count==folderCounts.Count && counts.All(pair=>folderCounts.GetValueOrDefault(pair.Key)==pair.Value))return;
        folderCounts=counts;
        folderState=listing;
        RenderFolders();
    }

    Listing folderState;
    Dictionary<string,int> folderCounts;
    readonly HashSet<string> expandedFolders=new(StringComparer.OrdinalIgnoreCase);
    int folderGeneration;
    static bool Inside(string path,string root)=>path.StartsWith(
        root.TrimEnd('\\','/')+Path.DirectorySeparatorChar,StringComparison.OrdinalIgnoreCase);
    static TextBlock Label(string text)=>new(){Text=text,TextWrapping=TextWrapping.Wrap,VerticalAlignment=VerticalAlignment.Center};
    static string Leaf(string path)=>Path.GetFileName(path) is {Length:>0} name?name:path;
    string Total(string path)=>folderCounts.GetValueOrDefault(path) is 1?"1 screenshot":$"{folderCounts.GetValueOrDefault(path):N0} screenshots";
    string Impact(string path)=>Total(path)+" will be removed from Shotbase. Cached previews, favorites, app labels and collection memberships will be lost. Original files stay on disk.";
    Button Subtle(string glyph,string name){
        var button=new Button {Style=(Style)Root.Resources["ToolButton"],Content=new FontIcon {Glyph=glyph,FontSize=14}};
        AutomationProperties.SetName(button,name);
        ToolTipService.SetToolTip(button,name);
        return button;
    }

    bool ProtectsCapture(string path)=>!string.IsNullOrEmpty(CapturePath.Text) &&
        (string.Equals(path,CapturePath.Text,StringComparison.OrdinalIgnoreCase)||Inside(CapturePath.Text,path));
    void RenderFolders(){
        int generation=++folderGeneration;
        Folders.Children.Clear();
        foreach(var root in folderState.Roots){
            var offline=folderState.Offline.Contains(root,StringComparer.OrdinalIgnoreCase);
            var status=(offline?"Offline":paused?"Paused":"Active")+(ProtectsCapture(root)?" · Capture folder":"");
            var group=new StackPanel {Spacing=4,Margin=new Thickness(0,4,0,6)};
            var header=new Grid {ColumnSpacing=8};
            header.ColumnDefinitions.Add(new ColumnDefinition {Width=GridLength.Auto});
            header.ColumnDefinitions.Add(new ColumnDefinition());
            header.ColumnDefinitions.Add(new ColumnDefinition {Width=GridLength.Auto});
            var toggle=Subtle("\uE76C","Folders in "+Leaf(root));
            toggle.IsEnabled=!offline;
            header.Children.Add(toggle);
            var lines=new StackPanel {Spacing=2};
            var title=new StackPanel {Orientation=Orientation.Horizontal,Spacing=8};
            title.Children.Add(new FontIcon {Glyph=offline?"\uE7BA":paused?"\uE769":"\uE73E",FontSize=15,
                Foreground=new SolidColorBrush(offline?Microsoft.UI.Colors.DarkOrange:paused?Microsoft.UI.Colors.SlateGray:Microsoft.UI.Colors.SeaGreen)});
            var name=Label(Leaf(root));
            name.FontWeight=Microsoft.UI.Text.FontWeights.SemiBold;
            name.TextWrapping=TextWrapping.NoWrap;
            name.TextTrimming=TextTrimming.CharacterEllipsis;
            name.MaxWidth=168;
            title.Children.Add(name);
            lines.Children.Add(title);
            var path=Label(DisplayPath(root));
            path.Style=(Style)Root.Resources["HelpText"];
            lines.Children.Add(path);
            var count=Label(status+" · "+Total(root));
            count.FontSize=12;
            lines.Children.Add(count);
            Grid.SetColumn(lines,1);
            header.Children.Add(lines);
            var more=Subtle("\uE712","Folder actions for "+Leaf(root));
            Grid.SetColumn(more,2);
            header.Children.Add(more);
            group.Children.Add(header);
            var tree=new TreeView {ItemTemplate=(DataTemplate)Root.Resources["FolderTemplate"],SelectionMode=TreeViewSelectionMode.None,CanDragItems=false,CanReorderItems=false,
                AllowDrop=false,MaxHeight=340,Visibility=Visibility.Collapsed};
            AutomationProperties.SetName(tree,"Subfolders of "+Leaf(root));
            group.Children.Add(tree);
            var note=Label("");
            note.FontSize=12;
            note.Visibility=Visibility.Collapsed;
            group.Children.Add(note);
            group.Tag=root;
            if(IsPending(root))group.Visibility=Visibility.Collapsed;
            Folders.Children.Add(group);
            bool Open()=>generation==folderGeneration && expandedFolders.Contains(root);
            var nodes=new Dictionary<TreeViewNode,string>();
            var pendingNodes=new Dictionary<TreeViewNode,Task>();
            void Message(string text){
                note.Text=text;
                note.Visibility=string.IsNullOrEmpty(text)?Visibility.Collapsed:Visibility.Visible;
            }

            async Task Fill(string parent,IList<TreeViewNode> children,bool all){
                string[] dirs;
                var listing=folderState;
                try{
                    dirs=await Task.Run(()=>ChildDirectories(parent,listing.Excluded));
                }catch(Exception){
                    if(Open())Message("Folder unavailable. Check permissions or reconnect the drive.");
                    return;
                }
                if(!Open())return;
                if(parent==root)Message(dirs.Length==0?"No subfolders.":"");
                foreach(var dir in dirs){
                    if(!Open())return;
                    var excluded=listing.Excluded.Contains(dir,StringComparer.OrdinalIgnoreCase);
                    bool partial=listing.Excluded.Any(p=>Inside(p,dir));
                    var check=new CheckBox {IsChecked=excluded?false:partial?null:true,MinWidth=0,MinHeight=30,Padding=new Thickness(0)};
                    if(!excluded && ProtectsCapture(dir))check.IsEnabled=false;
                    AutomationProperties.SetName(check,"Monitor "+Leaf(dir));
                    AutomationProperties.SetHelpText(check,DisplayPath(dir));
                    var row=new StackPanel {Orientation=Orientation.Horizontal,Spacing=6};
                    row.Children.Add(check);
                    row.Children.Add(new FontIcon {Glyph="\uE8B7",FontSize=16,Foreground=new SolidColorBrush(Microsoft.UI.Colors.Goldenrod)});
                    var label=Label(Leaf(dir));
                    label.TextWrapping=TextWrapping.NoWrap;
                    label.TextTrimming=TextTrimming.CharacterEllipsis;
                    label.MaxWidth=180;
                    row.Children.Add(label);
                    var suffix=Label(excluded?"Excluded":folderCounts.GetValueOrDefault(dir).ToString("N0"));
                    suffix.Opacity=.72;
                    suffix.FontSize=12;
                    row.Children.Add(suffix);
                    ToolTipService.SetToolTip(row,DisplayPath(dir)+" · "+(excluded?"Excluded":Total(dir)));
                    var node=new TreeViewNode {Content=row,HasUnrealizedChildren=!excluded};
                    nodes[node]=dir;
                    children.Add(node);
                    check.Click+=async (_,_)=>{
                        check.IsChecked=excluded?false:partial?null:true;
                        await ChangeRule(dir,excluded,partial);
                    };
                    if(!excluded && (all || expandedFolders.Contains(dir))){
                        expandedFolders.Add(dir);
                        await Expand(node,all);
                        if(Open() && node.Children.Count>0 && expandedFolders.Contains(dir))node.IsExpanded=true;
                    }
                }
            }
            async Task Expand(TreeViewNode node,bool all){
                if(pendingNodes.TryGetValue(node,out var pending)){await pending;return;}
                if(!node.HasUnrealizedChildren)return;
                var task=Fill(nodes[node],node.Children,all);
                pendingNodes[node]=task;
                await task;
                pendingNodes.Remove(node);
                node.HasUnrealizedChildren=false;
            }
            tree.Expanding+=async (_,args)=>{
                if(!Open() || !nodes.TryGetValue(args.Node,out var dir))return;
                expandedFolders.Add(dir);
                await Expand(args.Node,false);
            };
            tree.Collapsed+=(_,args)=>{
                if(Open() && nodes.TryGetValue(args.Node,out var dir))expandedFolders.Remove(dir);
            };
            async Task ShowTree(bool all){
                expandedFolders.Add(root);
                ((FontIcon)toggle.Content).Glyph="\uE70D";
                tree.Visibility=Visibility.Visible;
                Message("Reading subfolders…");
                await Fill(root,tree.RootNodes,all);
            }
            void Collapse(bool all){
                expandedFolders.Remove(root);
                if(all)expandedFolders.RemoveWhere(p=>Inside(p,root));
                RenderFolders();
            }
            toggle.Click+=async (_,_)=>{if(Open())Collapse(false);else await ShowTree(false);};
            var menu=new MenuFlyout();
            void Action(string text,bool enabled,Func<Task> callback){
                var item=new MenuFlyoutItem {Text=text,IsEnabled=enabled};
                item.Click+=async (_,_)=>{
                    try{await callback();}
                    catch(Exception ex){ReportError(ex.Message);}
                };
                menu.Items.Add(item);
            }
            Action("Open in Explorer",!offline,async ()=>{
                if(!await Windows.System.Launcher.LaunchFolderAsync(await Windows.Storage.StorageFolder.GetFolderFromPathAsync(root)))
                    ReportError("Could not open folder.");
            });
            Action("Rescan folder",!paused,async ()=>{
                await IndexFolder(root,false);
                RenderFolders();
            });
            Action("Expand all",!offline,async ()=>{
                if(Open()){
                    expandNext=root;
                    RenderFolders();
                }else await ShowTree(true);
            });
            Action("Collapse all",!offline,()=>{Collapse(true);return Task.CompletedTask;});
            menu.Items.Add(new MenuFlyoutSeparator());
            Action(ProtectsCapture(root)?"Change capture folder to remove":"Remove folder",!ProtectsCapture(root),()=>RemoveRoot(root));
            more.Flyout=menu;
            if(!offline && Open()){
                bool all=expandNext==root;
                if(all)expandNext=null;
                _=ShowTree(all);
            }
        }
    }

    string expandNext;
    static string[] ChildDirectories(string parent,string[] rules){
        var dirs=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        // Keep exclusions reachable even after a folder has been renamed or deleted.
        foreach(var path in rules.Where(path=>Inside(path,parent)))
            dirs.Add(Path.Combine(parent,Path.GetRelativePath(parent,path).Split(Path.DirectorySeparatorChar)[0]));
        if(Directory.Exists(parent)){
            if(File.GetAttributes(parent).HasFlag(FileAttributes.ReparsePoint))throw new IOException();
            foreach(var dir in Directory.EnumerateDirectories(parent,"*",new EnumerationOptions {
                AttributesToSkip=FileAttributes.ReparsePoint,IgnoreInaccessible=false
            }))dirs.Add(dir);
        }
        return dirs.OrderBy(p=>p,StringComparer.CurrentCultureIgnoreCase).ToArray();
    }

    async Task ChangeRule(string path,bool excluded,bool partial){
        bool include=excluded || partial;
        var dialog=new ContentDialog {
            XamlRoot=Root.XamlRoot,Title=partial?"Include all subfolders?":include?"Include subfolder?":"Exclude subfolder?",
            Content=DisplayPath(path)+"\n\n"+(include?
                (partial?"Remove all exclusions under this folder. ":"")+"Images will be indexed again when monitoring is active. Previous metadata will not be restored.":Impact(path)),
            PrimaryButtonText=include?"Include":"Exclude",CloseButtonText="Cancel"
        };
        if(await dialog.ShowAsync()==ContentDialogResult.Primary)
            await Load(partial?"exclusions.clear":include?"exclusions.remove":"exclusions.add",new {path});
    }

    async Task RemoveRoot(string path){
        var dialog=new ContentDialog {
            XamlRoot=Root.XamlRoot,Title="Remove folder?",
            Content=DisplayPath(path)+"\n\n"+Impact(path)+" Any exclusions under this folder will also be removed.",
            PrimaryButtonText="Remove",CloseButtonText="Cancel"
        };
        if(await dialog.ShowAsync()==ContentDialogResult.Primary){
            await Load("roots.remove",new {path});
            expandedFolders.RemoveWhere(p=>p==path || Inside(p,path));
        }
    }
}
