#if BENCHMARK
using System;
using System.Diagnostics;
using System.IO;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Controls;

namespace Shotbase;
public sealed partial class Gallery
{
    bool running;
    void BeginBenchmark()
    {
        var mode=Environment.GetEnvironmentVariable("SHOTBASE_BENCH");
        if(running || (mode!="cold" && mode!="warm") || Environment.GetEnvironmentVariable("SHOTBASE_HOME")==null)return;
        running=true;
        var clock=new Stopwatch();
        int query=0;
        var file=Path.Combine(Agent.Home,mode+".csv");
        var started=Process.GetCurrentProcess().StartTime.ToUniversalTime();
        void Frame(object sender,object args)
        {
            if(Shots.ContainerFromIndex(0) is not GridViewItem tile || tile.ActualWidth<1 ||
                tile.Content is not Shot shot || (query>0 && (ordered.Count!=1 || shot.Name!=Search.Text)))return;
            double ms=query==0?(DateTime.UtcNow-started).TotalMilliseconds:clock.Elapsed.TotalMilliseconds;
            File.AppendAllText(file,FormattableString.Invariant($"{latest.Length},{query},{ms:F3}\n"));
            if(mode=="cold" || query==30) {
                CompositionTarget.Rendering-=Frame;
                DispatcherQueue.TryEnqueue(Close);
                return;
            }
            query++;
            DispatcherQueue.TryEnqueue(()=>{
                var term=$"Shot-{(1+(query*7919)%latest.Length):D6}.png";
                clock.Restart();
                Search.Text=term;
            });
        }
        CompositionTarget.Rendering+=Frame;
    }
}
#endif
