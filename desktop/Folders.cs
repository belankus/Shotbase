using System;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Windows.Storage.Pickers;

namespace Shotbase;

public sealed partial class Gallery
{
    void AddFolder(object sender, RoutedEventArgs e) => PickFolder(false);
    void ExcludeFolder(object sender, RoutedEventArgs e) => PickFolder(true);

    async void PickFolder(bool exclude)
    {
        try
        {
            var picker = new FolderPicker { SuggestedStartLocation = PickerLocationId.PicturesLibrary };
            picker.FileTypeFilter.Add("*");
            WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(this));
            var folder = await picker.PickSingleFolderAsync();
            if (folder == null) return;
            var dialog = new ContentDialog {
                XamlRoot=Root.XamlRoot, Title=exclude?"Exclude this subfolder?":"Add screenshot folder?",
                Content=folder.Path+Environment.NewLine+Environment.NewLine+(exclude?
                    "Remove indexed entries and cached previews in this subfolder. Original files will stay on disk.":
                    "Shotbase will index PNG and JPEG files in this folder and all subfolders locally."),
                PrimaryButtonText=exclude?"Exclude":"Add folder", CloseButtonText="Cancel"
            };
            if (await dialog.ShowAsync()==ContentDialogResult.Primary)
                await Load(exclude?"exclusions.add":"roots.add", new {path=folder.Path});
        }
        catch (Exception ex) { ReportError("Could not choose folder. "+ex.Message); }
    }

    async void TogglePause(object sender,RoutedEventArgs e)
    {
        if(!paused && !Reload.IsEnabled && Agent.InterruptScan()) return;
        PauseButton.IsEnabled=false;
        try { await Load("indexing.pause",new {paused=!paused}); }
        finally { PauseButton.IsEnabled=true; }
    }

    void ShowFolders(Listing listing)
    {
        paused=listing.Paused;
        Monitoring.Text=paused?"Monitoring paused":"Monitoring active";
        var action=paused?"Resume":"Pause";
        PauseButton.IsEnabled=true;
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(PauseButton,action);
        ToolTipService.SetToolTip(PauseButton,action+" monitoring");
        MonitorDot.Fill=new Microsoft.UI.Xaml.Media.SolidColorBrush(paused?Microsoft.UI.Colors.DarkOrange:Microsoft.UI.Colors.MediumSeaGreen);
        Offline.Visibility=listing.Offline.Length==0?Visibility.Collapsed:Visibility.Visible;
        Offline.Text="Folder unavailable · "+string.Join(", ", listing.Offline);
        Populate(Folders,listing.Roots,false);
        Populate(Exclusions,listing.Excluded,true);
    }

    void Populate(StackPanel panel,string[] paths,bool excluded)
    {
        panel.Children.Clear();
        foreach(var path in paths)
        {
            var row = new Grid {ColumnSpacing=8};
            row.ColumnDefinitions.Add(new ColumnDefinition());
            row.ColumnDefinitions.Add(new ColumnDefinition {Width=GridLength.Auto});
            var text = new TextBlock {Text=DisplayPath(path),TextWrapping=TextWrapping.Wrap,VerticalAlignment=VerticalAlignment.Center};
            row.Children.Add(text);
            var button = new Button {Content=excluded?"Include":"Remove"};
            button.Click+=async (_,_)=>{
                var dialog=new ContentDialog {
                    XamlRoot=Root.XamlRoot,Title=excluded?"Include subfolder?":"Remove folder?",
                    Content=path+Environment.NewLine+Environment.NewLine+(excluded?
                        "Resume indexing images in this subfolder.":
                        "Remove the index and cached previews for this folder. Your original files stay on disk."),
                    PrimaryButtonText=excluded?"Include":"Remove",CloseButtonText="Cancel"
                };
                if(await dialog.ShowAsync()==ContentDialogResult.Primary)
                    await Load(excluded?"exclusions.remove":"roots.remove",new {path});
            };
            Grid.SetColumn(button,1);
            row.Children.Add(button);
            panel.Children.Add(row);
        }
    }
}
