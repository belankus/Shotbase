using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Shotbase;

public sealed partial class Gallery
{
    sealed record OcrState(string Mode, bool OcrPaused, bool MonitoringPaused, bool IdleOnly,
        bool PauseOnBattery, string WaitingFor, int Queued, int Processing, int Indexed,
        int Empty, int Failed, Dictionary<long,string> States)
    {
        public int Finished => Indexed+Empty+Failed;
        public int Total => Finished+Queued+Processing;
        public bool Enabled => Mode!="off";
    }

    readonly DispatcherTimer ocrTimer=new();
    OcrState ocr;
    bool ocrSupported,ocrBusy,ocrPending;
    static string BadgePreference=>Path.Combine(Agent.Home,"ocr-badges");
    static string IntroPreference=>Path.Combine(Agent.Home,"ocr-intro-seen");

    void InitializeOcr()
    {
        OcrBadges.IsChecked=File.Exists(BadgePreference);
        ocrTimer.Tick+=async (_,_)=>{
            ocrTimer.Stop();
            await ReadOcr();
        };
        Closed+=(_,_)=>ocrTimer.Stop();
    }

    void SetOcrCapability(bool supported)
    {
        ocrSupported=supported;
        QuickSearchButton.Visibility=supported?Visibility.Visible:Visibility.Collapsed;
        UpdateSearchHint();
        if(ocr==null)SetOcrControls(false);
        OcrCard.Visibility=supported?Visibility.Visible:Visibility.Collapsed;
        if(!supported){
            ocrTimer.Stop();
            ocr=null;
            ResetOcrPreview();
            OcrFooter.Visibility=Visibility.Collapsed;
        }
        ScheduleOcr();
    }

    IEnumerable<Shot> OcrPage()=>ordered.Skip(page*PageSize).Take(PageSize);

    void ScheduleOcr(int delay=120)
    {
        if(!ocrSupported || closing)return;
        ocrTimer.Stop();
        ocrTimer.Interval=TimeSpan.FromMilliseconds(delay);
        ocrTimer.Start();
    }

    async Task ReadOcr(string method="ocr.status",object parameters=null)
    {
        if(closing || !ocrSupported)return;
        if(ocrBusy && method=="ocr.status"){ocrPending=true;return;}
        int previewToken=revision;
        bool change=method!="ocr.status";
        if(change)SetOcrControls(false);
        await requests.WaitAsync();
        ocrBusy=true;
        try{
            if(closing)return;
            var ids=OcrPage().Select(s=>s.Entry.Id).ToArray();
            if(change){
                await Task.Run(()=>Agent.RequestAsync<OcrState>(method,parameters));
            }
            var (state,_)=await Task.Run(()=>Agent.RequestAsync<OcrState>("ocr.status",new {ids}));
            if(closing || !ocrSupported)return;
            var previous=ocr;
            ocr=state;
            if(previous?.Indexed!=state.Indexed || method is "ocr.clear" or "ocr.rerun" or "ocr.enhance" ||
                (previous.Processing+previous.Queued>0 && state.Processing+state.Queued==0))
                RefreshSearchResults();
            SetOcrControls(true);
            OcrError.Visibility=Visibility.Collapsed;
            RenderOcr();
            if(state.Queued+state.Processing>0 && !state.OcrPaused && !state.MonitoringPaused)
                ScheduleOcr(state.Processing>0 || state.WaitingFor==null?1200:4000);
            if(Viewer.Visibility==Visibility.Visible)await RefreshOcrPreview();
        }catch(Exception ex){
            if(!closing){
                if(ocr!=null)RenderOcr();
                OcrError.Text="Could not update text recognition. "+ex.Message;
                OcrError.Visibility=Visibility.Visible;
                if(Viewer.Visibility==Visibility.Visible){
                    if(previewToken==revision){
                        ResetOcrPreview();
                        OcrPreviewStatus.Text="Recognition status unavailable.";
                        PreviewMessage(OcrError.Text);
                        RunOcrButton.IsEnabled=true;
                        RunOcrButton.Visibility=Visibility.Visible;
                        RunOcrButton.Content="Refresh OCR status";

                    }
                }else if(!InSettings)ReportError(OcrError.Text);
            }
        }finally{
            ocrBusy=false;
            requests.Release();
            if(!closing){
                if(change && ocr!=null)SetOcrControls(true);
                if(ocrPending){ocrPending=false;ScheduleOcr();}
                if(pending){pending=false;Rescan();}
            }
        }
    }

    void SetOcrControls(bool enabled)
    {
        OcrMode.IsEnabled=OcrPause.IsEnabled=OcrClear.IsEnabled=OcrIdle.IsEnabled=OcrBattery.IsEnabled=enabled;
    }

    void RenderOcr()
    {
        var s=ocr;
        string scope=s.Mode switch {"new"=>"New screenshots","all"=>"All screenshots",_=>"Off"};
        OcrMode.Content="Recognize text · "+scope;
        OcrIdle.IsChecked=s.IdleOnly;
        OcrBattery.IsChecked=s.PauseOnBattery;
        OcrPolicy.Visibility=s.Enabled?Visibility.Visible:Visibility.Collapsed;
        OcrActivity.Visibility=s.Enabled || s.Total>0?Visibility.Visible:Visibility.Collapsed;
        OcrClear.Visibility=s.Total>0?Visibility.Visible:Visibility.Collapsed;
        OcrPause.Visibility=s.Enabled?Visibility.Visible:Visibility.Collapsed;
        OcrPause.Content=s.OcrPaused?"Resume OCR":"Pause OCR";
        OcrBar.Visibility=s.Total==0?Visibility.Collapsed:Visibility.Visible;
        OcrBar.Maximum=Math.Max(1,s.Total);
        OcrBar.Value=s.Finished;
        OcrCount.Text=s.Total==0?"Ready for new screenshots":$"{s.Finished:N0} of {s.Total:N0} processed";
        string reason=!s.Enabled?"OCR is off. Saved text remains on this device.":
            s.OcrPaused?"OCR paused":s.MonitoringPaused?"Monitoring paused":
            s.Processing>0?"Recognizing text…":s.Queued==0?(s.Failed>0?"Some screenshots could not be read":"Up to date"):s.WaitingFor switch {
                "activity"=>"Waiting for 60 seconds of inactivity",
                "battery"=>"Waiting for external power",
                "low_power"=>"Waiting for battery level or energy saver to change",
                "cpu"=>"Waiting for system CPU usage below 30%",
                "cpu_unknown"=>"Measuring system CPU usage…",
                "offline"=>"Waiting for a folder to reconnect",
                _=>"Waiting to start"
            };
        OcrReason.Text=reason+(s.Total>0?$"\n{s.Indexed:N0} with text · {s.Empty:N0} without text · {s.Failed:N0} failed":"");
        bool intro=!s.Enabled && !File.Exists(IntroPreference) && s.Total==0;
        bool progress=s.Enabled && (s.Processing+s.Queued>0 || s.OcrPaused || s.Failed>0);
        OcrFooter.Visibility=intro || progress?Visibility.Visible:Visibility.Collapsed;
        OcrFooter.Content=intro?"Set up text recognition":s.OcrPaused?"OCR paused":
            s.Processing+s.Queued==0?$"OCR · {s.Failed} failed":$"OCR · {s.Finished:N0}/{s.Total:N0}";
        ToolTipService.SetToolTip(OcrFooter,intro?"Choose whether to read text locally":reason);
        RefreshOcrBadges();
    }

    void RefreshOcrBadges()
    {
        foreach(var shot in OcrPage()){
            if(Shots.ContainerFromItem(shot) is GridViewItem item && item.ContentTemplateRoot is Grid tile)
                UpdateOcrBadge(tile,tile==focusedTile || tile==hoveredTile);
        }
    }

    void UpdateOcrBadge(Grid tile,bool quick)
    {
        if(!ocrSupported || tile.FindName("OcrBadge") is not Border badge)return;
        badge.Visibility=Visibility.Collapsed;
        if(ocr?.States==null || tile.DataContext is not Shot shot ||
            !ocr.States.TryGetValue(shot.Entry.Id,out var state) ||
            (!quick && OcrBadges.IsChecked!=true))return;
        var (glyph,label)=state switch {
            "indexed"=>("\uE73E","Text indexed"),
            "empty"=>("\uE738","No text found"),
            "processing"=>("\uE895","Recognizing text"),
            "failed"=>("\uE7BA","Recognition failed"),
            _=>("\uE823","Queued")
        };
        var icon=(FontIcon)badge.Child;
        icon.Glyph=glyph;
        string name="OCR · "+label;
        AutomationProperties.SetName(icon,name);
        ToolTipService.SetToolTip(badge,name);
        badge.Visibility=Visibility.Visible;
    }

    void OpenOcrFooter(object sender,RoutedEventArgs e)
    {
        if(ocr?.Enabled!=true){ChooseOcrMode(sender,e);return;}
        Settings();
        DispatcherQueue.TryEnqueue(()=>OcrCard.StartBringIntoView());
    }

    async void ChooseOcrMode(object sender,RoutedEventArgs e)
    {
        var options=new RadioButtons{Header="Recognize text on this device",MaxColumns=1};
        options.Items.Add("Off");
        options.Items.Add("New screenshots only");
        options.Items.Add("All screenshots, including older images");
        options.SelectedIndex=ocr?.Mode switch {"all"=>2,"new"=>1,_=>0};
        var panel=new StackPanel{Spacing=12};
        panel.Children.Add(new TextBlock{Text="Windows OCR stores text from monitored images in your local library. This may include sensitive information. Turning OCR off keeps saved text.",TextWrapping=TextWrapping.Wrap});
        panel.Children.Add(options);
        var dialog=new ContentDialog{XamlRoot=Root.XamlRoot,Title="Text recognition",Content=panel,
            PrimaryButtonText="Save",CloseButtonText="Cancel"};
        if(await dialog.ShowAsync()!=ContentDialogResult.Primary)return;
        string mode=options.SelectedIndex switch {1=>"new",2=>"all",_=>"off"};
        try{File.WriteAllText(IntroPreference,"1");}
        catch(Exception ex){ReportError(ex.Message);return;}
        await ReadOcr("ocr.configure",new {mode});
    }

    async void PauseOcr(object sender,RoutedEventArgs e)
    {
        if(ocr!=null)await ReadOcr("ocr.pause",new {paused=!ocr.OcrPaused});
    }

    async void ChangeOcrPolicy(object sender,RoutedEventArgs e)
    {
        if(ocr!=null)await ReadOcr("ocr.configure",new {mode=ocr.Mode,
            idleOnly=OcrIdle.IsChecked==true,pauseOnBattery=OcrBattery.IsChecked==true});
    }

    void ChangeOcrBadges(object sender,RoutedEventArgs e)
    {
        try{
            if(OcrBadges.IsChecked==true)File.WriteAllText(BadgePreference,"1");
            else File.Delete(BadgePreference);
        }catch(Exception ex){OcrBadges.IsChecked=File.Exists(BadgePreference);ReportError(ex.Message);}
        RefreshOcrBadges();
    }

    async void ClearOcr(object sender,RoutedEventArgs e)
    {
        var dialog=new ContentDialog{XamlRoot=Root.XamlRoot,Title="Clear extracted text?",
            Content="This turns off OCR and removes all recognized text and pending jobs from this library. Screenshots and existing backups stay on disk.",
            PrimaryButtonText="Clear text",CloseButtonText="Cancel",DefaultButton=ContentDialogButton.Close};
        if(await dialog.ShowAsync()==ContentDialogResult.Primary)await ReadOcr("ocr.clear");
    }
}
