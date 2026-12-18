using System;
using System.IO;
using System.IO.Pipes;
using System.Threading.Tasks;
using System.Diagnostics;
using System.Security.Principal;
using System.Text.Json;
using System.Threading;

namespace Shotbase;

record Entry(long Id, string Name, string Thumbnail);
record Listing(Entry[] Items, string[] Failed);

static class Agent
{
    internal static readonly string Home = Environment.GetEnvironmentVariable("SHOTBASE_HOME")
        ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Shotbase");
    internal static readonly string Inbox = Path.Combine(Home, "Inbox");
    internal static readonly string Pipe = "Shotbase-" + WindowsIdentity.GetCurrent().User.Value +
        "-" + Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(Home)))[..16];

    [System.Runtime.InteropServices.DllImport("kernel32.dll")]
    static extern bool GetNamedPipeServerProcessId(Microsoft.Win32.SafeHandles.SafePipeHandle pipe, out int id);

    internal static async Task<(Listing Data, int Pid)> ListAsync()
    {
        Directory.CreateDirectory(Inbox);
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
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(30));
        await pipe.WriteAsync("{\"v\":1,\"id\":\"m0\",\"method\":\"shots.list\",\"params\":{}}\n"u8.ToArray(),timeout.Token);
        using var reader = new StreamReader(pipe);
        using var doc = JsonDocument.Parse(await reader.ReadLineAsync(timeout.Token) ?? throw new IOException());
        var root = doc.RootElement;
        if (!root.TryGetProperty("result",out var result) || root.GetProperty("id").GetString()!="m0")
            throw new IOException("Index unavailable");
        return (result.Deserialize<Listing>(new JsonSerializerOptions(JsonSerializerDefaults.Web)),pid);
    }
}
