// Embedded, per-user MSI helper. Runs as the installing user, never as SYSTEM.
// Framework 4.x keeps this independent of the payload being replaced.
using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;

using System.Threading;

static class Lifecycle
{
    static readonly string Local=Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
    static readonly string Root=Path.Combine(Local,"Programs","Shotbase");
    static readonly string Home=Path.Combine(Local,"Shotbase");
    static readonly string Startup=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Startup),"Shotbase Tray.lnk");
    static readonly string Gallery=Path.Combine(Root,"Shotbase.exe");
    static readonly string Pending=Path.Combine(Home,"restore-startup.pending");

    static bool Same(string a,string b){return String.Equals(a,b,StringComparison.OrdinalIgnoreCase);}
    static bool Plain(string path){
        return (File.GetAttributes(path)&FileAttributes.ReparsePoint)==0;
    }

    [DllImport("user32.dll",CharSet=CharSet.Unicode)]
    static extern IntPtr FindWindowEx(IntPtr parent,IntPtr after,string cls,string name);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd,out uint pid);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr hwnd,uint msg,IntPtr w,IntPtr l);

    static bool Running(string name,bool close)
    {
        bool found=false;
        foreach(var p in Process.GetProcessesByName(name)){
            using(p){
                try{
                    if(p.SessionId!=Process.GetCurrentProcess().SessionId ||
                       !Same(p.MainModule.FileName,Path.Combine(Root,name+".exe")))continue;
                    found=true;
                    if(!close)continue;
                    if(name=="Shotbase"){
                        if(p.MainWindowHandle!=IntPtr.Zero)p.CloseMainWindow();
                        continue;
                    }
                    // Same Quit command as the notification area. Never terminate by name.
                    IntPtr h=IntPtr.Zero;
                    while((h=FindWindowEx(IntPtr.Zero,h,"Shotbase.Tray",null))!=IntPtr.Zero){
                        uint pid;
                        GetWindowThreadProcessId(h,out pid);
                        if(pid==p.Id){PostMessage(h,0x111,(IntPtr)5,IntPtr.Zero);break;}
                    }
                }catch(InvalidOperationException){} // exited while inspecting
                catch(System.ComponentModel.Win32Exception){if(!p.HasExited)throw;}
            }
        }
        return found;
    }

    static void CloseInstalled()
    {
        for(int i=0;i<80;i++){
            bool agent=Running("shotbase-agent",true);
            if(!Running("Shotbase",!agent) && !agent)return;
            Thread.Sleep(150);
        }
        throw new IOException("Quit Shotbase before continuing.");
    }

    static dynamic LoginLink(){
        dynamic shell=Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell",true));
        return shell.CreateShortcut(Startup);
    }
    static bool OwnsLink(){
        if(!File.Exists(Startup) || !Plain(Startup))return false;
        dynamic link=LoginLink();
        return Same((string)link.TargetPath,Gallery) && (string)link.Arguments=="--tray";
    }

    // A previous MSI removes this link during a major upgrade. Remember intent
    // only, never copy or execute the contents of an arbitrary shortcut.
    static void RememberLogin(){
        if(!Directory.Exists(Home) && !OwnsLink())return;
        Directory.CreateDirectory(Home);
        if(!Plain(Home))throw new IOException("Unsafe profile");
        File.Delete(Pending);
        if(OwnsLink())File.Create(Pending).Dispose();
    }
    static void RestoreLogin(){
        if(!File.Exists(Pending) || !Plain(Home))return;
        if(!File.Exists(Startup)){
            dynamic link=LoginLink();
            link.TargetPath=Gallery;
            link.Arguments="--tray";
            link.WorkingDirectory=Root;
            link.Save();
        }
        File.Delete(Pending);
    }

    static bool IsThumbnail(string path){
        try{
            using(var image=System.Drawing.Image.FromFile(path))
                return image.Width==480 && image.Height==270 && image.RawFormat.Guid==System.Drawing.Imaging.ImageFormat.Png.Guid;
        }catch(OutOfMemoryException){return false;}
        catch(ArgumentException){return false;}
    }

    internal static void ClearData(string home){
        if(!Directory.Exists(home))return;
        if(!Plain(home))throw new IOException("Unsafe profile");
        var icons=Path.Combine(home,"icons");
        if(Directory.Exists(icons) && Plain(icons)){
            foreach(string size in new[]{"16","24","32","48"}){
                var dir=Path.Combine(icons,size);
                if(!Directory.Exists(dir) || !Plain(dir))continue;
                foreach(string path in Directory.EnumerateFiles(dir,"*.png")){
                    var key=Path.GetFileNameWithoutExtension(path);
                    if(key.Length==64 && Array.TrueForAll(key.ToCharArray(),Uri.IsHexDigit) && Plain(path))File.Delete(path);
                }
                if(Directory.GetFileSystemEntries(dir).Length==0)Directory.Delete(dir,false);
            }
            if(Directory.GetFileSystemEntries(icons).Length==0)Directory.Delete(icons,false);
        }
        var cache=Path.Combine(home,"cache");
        if(Directory.Exists(cache)){
            if(!Plain(cache))throw new IOException("Unsafe cache");
            // Only generated numeric preview and scratch names. No recursive deletion.
            foreach(string path in Directory.EnumerateFiles(cache)){
                long id;
                string ext=Path.GetExtension(path);
                if((ext==".png" || ext==".tmp") && long.TryParse(Path.GetFileNameWithoutExtension(path),out id)
                    && id>0 && Plain(path) && (ext==".tmp" || IsThumbnail(path)))File.Delete(path);
            }
            if(Directory.GetFileSystemEntries(cache).Length==0)Directory.Delete(cache,false);
        }
        foreach(string file in new[]{"catalog.db","catalog.db-shm","catalog.db-wal","catalog.db-journal",
            "library.db","library.db-shm","library.db-wal","library.db-journal",
            "library.v1.backup.db","library.v2.backup.db","library.v3.backup.db","library.v4.backup.db","library.v5.backup.db","library.v6.backup.db","library.v7.backup.db",
            "ocr-badges","ocr-intro-seen","theme.txt","thumbnail-size.txt","exit-on-close","restore-startup.pending"}){
            string path=Path.Combine(home,file);
            if(File.Exists(path) && Plain(path))File.Delete(path);
        }
    }

    [STAThread]
    static int Main(string[] args){
        try{
            Guid product;
            if(args.Length==2 && args[0]=="uninstall" && Guid.TryParse(args[1],out product)){
                // Exit before removal so Windows Installer can delete this launcher.
                Process.Start(new ProcessStartInfo(Path.Combine(Environment.SystemDirectory,"msiexec.exe"),
                    "/i "+product.ToString("B")+" REMOVE=ALL /qf"){UseShellExecute=false});
                return 0;
            }
            if(args.Length!=1)return 2;
            switch(args[0]){
                case "launch":
                    using(var app=Process.Start(new ProcessStartInfo(Gallery){
                        WorkingDirectory=Root, UseShellExecute=false
                    })){
                        if(app==null || app.WaitForExit(1200))return 1;
                    }
                    break;
                case "stop": CloseInstalled();break;
                case "upgrade": CloseInstalled();RememberLogin();break;
                case "restore": RestoreLogin();break;
                case "remove": if(OwnsLink())File.Delete(Startup);break;
                case "clear": ClearData(Home);break;
                default:return 2;
            }
            return 0;
        }catch(Exception ex){Console.Error.WriteLine(ex.Message);return 1;}
    }
}
