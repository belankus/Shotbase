using System;
using System.IO;
using System.IO.Pipes;
using System.Threading.Tasks;
using System.Diagnostics;
using System.Security.Principal;
using System.Text.Json;
using System.Threading;

namespace Shotbase;

record Entry(long Id, string Name, string Thumbnail, string Path, bool Favorite, string Stamp,
             long FileTimeUtc, string TimeSource, string App, string AppSource, string AppReason, string DetectedApp = null);
record Album(long Id, string Name, long[] ShotIds);
record Listing(Entry[] Items, string[] Failed, string[] Roots, string[] Excluded, string[] Offline, bool Paused, Album[] Collections, bool ContextEnabled, string ExcludedApps, bool OcrSupported=false);
class LibraryException(string message) : Exception(message);

static class Agent
{
    [System.Runtime.InteropServices.DllImport("user32.dll",CharSet=System.Runtime.InteropServices.CharSet.Unicode)]
    static extern IntPtr FindWindow(string cls,string title);
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern bool PostMessage(IntPtr window,uint message,IntPtr w,IntPtr l);

    // A long scan may own the pipe. Use the tray thread for out-of-band pause.
    internal static void QuitTray()
    {
        var hwnd=FindWindow("Shotbase.Tray",Pipe);
        if(hwnd!=IntPtr.Zero)PostMessage(hwnd,0x111,5,0);
    }

    internal static bool InterruptScan()
    {
        var hwnd=FindWindow("Shotbase.Tray",Pipe);
        return hwnd!=IntPtr.Zero && PostMessage(hwnd,0x111,7,0);
    }
    [System.Runtime.InteropServices.DllImport("user32.dll", EntryPoint="SendMessageTimeoutW")]
    static extern IntPtr SendMessageTimeout(IntPtr hwnd,uint message,nuint w,nint l,uint flags,uint timeout,out ulong result);

    internal static int RefreshCapture()
    {
        var hwnd=FindWindow("Shotbase.Tray",Pipe);
        return hwnd!=IntPtr.Zero && SendMessageTimeout(hwnd,0x8004,0,0,2,500,out var state)!=IntPtr.Zero
            ? (int)state : -1;
    }

    internal static bool TakeScreenshot()
    {
        var hwnd=FindWindow("Shotbase.Tray",Pipe);
        return hwnd!=IntPtr.Zero && PostMessage(hwnd,0x111,9,0);
    }

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern uint GetWindowThreadProcessId(IntPtr hwnd,out uint pid);
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern bool AllowSetForegroundWindow(uint pid);

    internal static async Task OpenCaptureNotification(string path)
    {
        StartTray();
        for(int attempt=0;attempt<20;attempt++){
            var hwnd=FindWindow("Shotbase.Tray",Pipe);
            if(hwnd!=IntPtr.Zero && GetWindowThreadProcessId(hwnd,out var pid)!=0){
                AllowSetForegroundWindow(pid);
                await RequestAsync<JsonElement>("capture.notification.open",new {path});
                return;
            }
            await Task.Delay(100);
        }
        throw new IOException("Shotbase tray unavailable");
    }

    internal static ulong? ScanProgress()
    {
        var hwnd=FindWindow("Shotbase.Tray",Pipe);
        if(hwnd==IntPtr.Zero)return 0;
        // WM_APP + 3. A busy tray must not block the UI or clear the last sample.
        if(SendMessageTimeout(hwnd,0x8003,0,0,2,150,out var result)==0)return null;
        return result;
    }
    internal static readonly string Home = Environment.GetEnvironmentVariable("SHOTBASE_HOME")
        ?? (Startup.Packaged ? Windows.Storage.ApplicationData.Current.LocalFolder.Path
            : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Shotbase"));
    internal static readonly string Pipe = "Shotbase-" + WindowsIdentity.GetCurrent().User.Value +
        "-" + Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(Home)))[..16];

    [System.Runtime.InteropServices.DllImport("kernel32.dll")]
    static extern bool GetNamedPipeServerProcessId(Microsoft.Win32.SafeHandles.SafePipeHandle pipe, out int id);

    internal static void StartTray()
    {
        Directory.CreateDirectory(Home);
        if(FindWindow("Shotbase.Tray",Pipe)!=IntPtr.Zero)return;
        using var agent=Process.Start(new ProcessStartInfo(Path.Combine(AppContext.BaseDirectory,"shotbase-agent.exe"), Pipe+" --tray")
            { WorkingDirectory=Home, CreateNoWindow=true, UseShellExecute=false });
    }

    internal static Task<(Listing Data, int Pid)> RequestAsync(string method, object parameters) =>
        RequestAsync<Listing>(method,parameters);

    internal static async Task<(T Data, int Pid)> RequestAsync<T>(string method, object parameters)
    {
        Directory.CreateDirectory(Home);
        using var pipe = new NamedPipeClientStream(".", Pipe, PipeDirection.InOut,
            PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
        try { await pipe.ConnectAsync(350); }
        catch (TimeoutException)
        {
            using var agent = Process.Start(new ProcessStartInfo(Path.Combine(AppContext.BaseDirectory,"shotbase-agent.exe"), Pipe)
                { WorkingDirectory=Home, CreateNoWindow=true, UseShellExecute=false });
            await pipe.ConnectAsync(5000);
        }
        // Capture the PID before the server flushes and disconnects the response.
        if (!GetNamedPipeServerProcessId(pipe.SafePipeHandle,out int pid))
            throw new IOException("Agent disconnected");
        using var timeout = new CancellationTokenSource(TimeSpan.FromMinutes(5));
        string request=JsonSerializer.Serialize(new {v=1,id="gallery",method,@params=parameters});
        await pipe.WriteAsync(System.Text.Encoding.UTF8.GetBytes(request+"\n"),timeout.Token);
        using var reader = new StreamReader(pipe);
        using var doc = JsonDocument.Parse(await reader.ReadLineAsync(timeout.Token) ?? throw new IOException());
        var root = doc.RootElement;
        if(root.TryGetProperty("error",out var error))
            throw new LibraryException(error.GetProperty("message").GetString());
        if (!root.TryGetProperty("result",out var result) || root.GetProperty("id").GetString()!="gallery")
            throw new IOException("Index unavailable");
        return (result.Deserialize<T>(new JsonSerializerOptions(JsonSerializerDefaults.Web)),pid);
    }
}
