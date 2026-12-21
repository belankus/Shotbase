using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.Linq;
using System.Text.Json;
using Windows.Media.Ocr;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;

using var process = Process.GetCurrentProcess();
process.PriorityClass = ProcessPriorityClass.BelowNormal;
var baseline = process.WorkingSet64;
var languages = OcrEngine.AvailableRecognizerLanguages.ToArray();
Console.WriteLine(JsonSerializer.Serialize(new { cores=Environment.ProcessorCount,
    languages=languages.Select(l=>l.LanguageTag), maxDimension=OcrEngine.MaxImageDimension }));
if (languages.Length == 0) return 2;
int count=0;
foreach (var (locale, sentence) in new[] {
    ("en","Search screenshots by application and date"),
    ("id","Cari tangkapan layar berdasarkan aplikasi dan tanggal")
}) {
    var language = languages.FirstOrDefault(l=>l.LanguageTag.Split('-')[0]==locale)
        ?? languages.FirstOrDefault(l=>l.LanguageTag.Split('-')[0]=="en") ?? languages[0];
    var engine = OcrEngine.TryCreateFromLanguage(language);
    if (engine == null) throw new InvalidOperationException(language.LanguageTag);
    foreach (var dense in new[]{false,true})
    foreach (var width in new[]{1280,1920,3840}) {
        if (width > OcrEngine.MaxImageDimension) continue;
        using var stream = new InMemoryRandomAccessStream();
        using (var image = new Bitmap(width,width*9/16))
        using (var canvas = Graphics.FromImage(image))
        using (var font = new Font("Segoe UI",width/72f,GraphicsUnit.Pixel)) {
            canvas.Clear(dense ? Color.Black : Color.White);
            if(dense) {
                for(int i=0;i<15;i++)
                    canvas.DrawString($"{i+1}   {sentence}   Shotbase 2026",font,Brushes.White,40,20+i*width/30);
            } else {
            canvas.DrawString(sentence,font,Brushes.Black,40,40);
            canvas.DrawString("Shotbase 2026",font,Brushes.Black,40,100+width/60);
            }
            using var png = new System.IO.MemoryStream();
            image.Save(png,ImageFormat.Png);
            using var writer = new DataWriter(stream);
            writer.WriteBytes(png.ToArray());
            await writer.StoreAsync();
            writer.DetachStream();
        }
        var elapsed = new List<double>();
        string text = "";
        double first = 0;
        var cpu = process.TotalProcessorTime;
        var wall = Stopwatch.StartNew();
        for (int i=0;i<=20;i++) {
            var timer=Stopwatch.StartNew();
            stream.Seek(0);
            var decoder=await BitmapDecoder.CreateAsync(stream);
            using var pixels=await decoder.GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8,BitmapAlphaMode.Premultiplied);
            text=(await engine.RecognizeAsync(pixels)).Text;
            if(i==0) first=timer.Elapsed.TotalMilliseconds;
            else elapsed.Add(timer.Elapsed.TotalMilliseconds);
        }
        wall.Stop();
        var cpuMs=(process.TotalProcessorTime-cpu).TotalMilliseconds;
        process.Refresh();
        elapsed.Sort();
        var tokens=sentence.Split(' ');
        var row=new {locale,dense, model=language.LanguageTag,width,firstMs=Math.Round(first,1),
            p50Ms=Math.Round(elapsed[9],1),p95Ms=Math.Round(elapsed[18],1),
            cpuPercent=Math.Round(100*cpuMs/wall.Elapsed.TotalMilliseconds/Environment.ProcessorCount,2),
            peakDeltaMiB=Math.Round((process.PeakWorkingSet64-baseline)/1048576d,1),
            matched=tokens.Count(t=>text.Split(' ').Contains(t,StringComparer.OrdinalIgnoreCase)),expected=tokens.Length,text};
        Console.WriteLine(JsonSerializer.Serialize(row));
        count++;
    }
}
return count==0 ? 1 : 0;
