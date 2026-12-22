using System;
using System.Threading.Tasks;
using Microsoft.UI.Xaml;
using Windows.ApplicationModel.DataTransfer;

namespace Shotbase;

public sealed partial class Gallery
{
    sealed record RecognizedText(string Status,string Text,string Engine,long? Processed,string Error,bool EnhancedAvailable);
    RecognizedText previewResult;

    void ResetOcrPreview()
    {
        previewResult=null;
        OcrPreview.Visibility=ocrSupported && Viewer.Visibility==Visibility.Visible
            ?Visibility.Visible:Visibility.Collapsed;
        OcrText.Text="";
        OcrText.Visibility=CopyOcrButton.Visibility=EnhancedButton.Visibility=RunOcrButton.Visibility=Visibility.Collapsed;
        OcrFeedback.Visibility=Visibility.Collapsed;
        OcrPreviewStatus.Text="Checking recognition status…";
    }

    void PreviewMessage(string message)
    {
        OcrFeedback.Text=message;
        OcrFeedback.Visibility=Visibility.Visible;
    }

    // Read only the open shot. The caller serializes pipe access with library requests.
    async Task RefreshOcrPreview()
    {
        int token=revision;
        long id=ordered[cursor].Entry.Id;
        var (row,_)=await Task.Run(()=>Agent.RequestAsync<RecognizedText>("ocr.get",new {shotId=id}));
        if(closing || token!=revision || Viewer.Visibility!=Visibility.Visible)return;
        if(previewResult==null || previewResult.Text!=row.Text)OcrFeedback.Visibility=Visibility.Collapsed;
        previewResult=row;
        OcrPreview.Visibility=Visibility.Visible;
        bool hasText=!string.IsNullOrWhiteSpace(row.Text);
        if(OcrText.Text.Replace("\r\n","\n").Replace('\r','\n')!=(row.Text??"")){
            OcrText.Text=row.Text??"";
            OcrText.Select(0,0);
        }
        OcrText.Visibility=CopyOcrButton.Visibility=hasText?Visibility.Visible:Visibility.Collapsed;
        string engine=row.Engine?.Replace("paddle/v5-latin","PaddleOCR Mobile · Latin").Replace("windows/","Windows OCR · ")??"Windows OCR";
        string status=row.Status switch {
            "indexed"=>engine,
            "empty"=>"No text found · "+engine,
            "failed"=>row.Error switch {
                "language_unavailable"=>"No supported Windows OCR language is available.",
                "unavailable"=>"The original image is unavailable.",
                "decode"=>"The image could not be read.",
                "enhanced"=>"Enhanced OCR failed. Check local models or retry with Windows OCR.",
                _=>"Text recognition failed."
            },
            "processing"=>hasText?"Reading again. Showing saved text.":"Recognizing text…",
            "queued" when ocr.MonitoringPaused=>"Queued · Monitoring paused",
            "queued" when ocr.OcrPaused=>"Queued · OCR paused",
            "queued" when ocr.WaitingFor=="offline"=>"Queued · Folder offline",
            "queued"=>"Queued for recognition",
            _=>ocr.Enabled?"Text has not been extracted yet.":"Text recognition is off."
        };
        if(row.Status is "indexed" or "empty"){
            if(row.Processed is long seconds)
                status+="\n"+DateTimeOffset.FromUnixTimeSeconds(seconds).ToLocalTime().ToString("g");
            if(row.Error!=null)status+="\nOCR failed. Previous result retained.";
            if(!ocr.Enabled)status+="\nText recognition is off.";
        }
        OcrPreviewStatus.Text=status;
        RunOcrButton.Content=!ocr.Enabled?"Set up text recognition":
            row.Status switch {
                "indexed" or "empty"=>"Run OCR again",
                "failed"=>"Retry OCR",
                "queued"=>"Prioritize this screenshot",
                _=>"Extract text"
            };
        RunOcrButton.Visibility=row.Status=="processing"?Visibility.Collapsed:Visibility.Visible;
        RunOcrButton.IsEnabled=true;
        EnhancedButton.Visibility=!Startup.Packaged && ocr.Enabled && row.EnhancedAvailable && row.Status is not ("queued" or "processing")
            ?Visibility.Visible:Visibility.Collapsed;
        EnhancedButton.IsEnabled=true;
    }

    async void EnhanceOcr(object sender,RoutedEventArgs e)
    {
        if(Startup.Packaged || Viewer.Visibility!=Visibility.Visible || previewResult?.EnhancedAvailable!=true || !ocr.Enabled)return;
        EnhancedButton.IsEnabled=RunOcrButton.IsEnabled=false;
        OcrFeedback.Visibility=Visibility.Collapsed;
        await ReadOcr("ocr.enhance",new {shotId=ordered[cursor].Entry.Id});
    }

    async void RunPreviewOcr(object sender,RoutedEventArgs e)
    {
        if(Viewer.Visibility!=Visibility.Visible)return;
        if(previewResult==null){RunOcrButton.IsEnabled=false;await ReadOcr();return;}
        if(!ocr.Enabled){ChooseOcrMode(sender,e);return;}
        var id=ordered[cursor].Entry.Id;
        bool again=previewResult.Status is "indexed" or "empty";
        RunOcrButton.IsEnabled=false;
        OcrFeedback.Visibility=Visibility.Collapsed;
        await ReadOcr(again?"ocr.rerun":"ocr.enqueue",new {shotId=id});
    }

    void CopyOcrText(object sender,RoutedEventArgs e)
    {
        if(string.IsNullOrWhiteSpace(previewResult?.Text))return;
        try{
            var data=new DataPackage();
            data.SetText(previewResult.Text);
            Clipboard.SetContent(data);
            Clipboard.Flush();
            PreviewMessage("Text copied");
        }catch(Exception){
            PreviewMessage("Could not copy text. Select the text and press Ctrl+C.");
        }
    }
}
