using System;
using System.IO;

namespace Shotbase;

static class Startup
{
    static string Link=>Path.Combine(Isolated?Agent.Home:Environment.GetFolderPath(Environment.SpecialFolder.Startup),"Shotbase Tray.lnk");
    // Isolated test profiles must never change the user's login configuration.
    static bool Isolated => Environment.GetEnvironmentVariable("SHOTBASE_HOME")!=null;
    static dynamic CreateLink()
    {
        dynamic shell=Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell",true));
        return shell.CreateShortcut(Link);
    }
    internal static bool Enabled
    {
        get {
            try {
                if(!File.Exists(Link))return false;
                dynamic shortcut=CreateLink();
                return string.Equals((string)shortcut.TargetPath,Environment.ProcessPath,StringComparison.OrdinalIgnoreCase)
                    && (string)shortcut.Arguments=="--tray";
            } catch(Exception){return false;}
        }
        set {
            if(Isolated) Directory.CreateDirectory(Agent.Home);
            if(value){
                dynamic shortcut=CreateLink();
                shortcut.TargetPath=Environment.ProcessPath;
                shortcut.Arguments="--tray";
                shortcut.WorkingDirectory=AppContext.BaseDirectory;
                shortcut.Save();
            }
            else if(Enabled)File.Delete(Link);
        }
    }
}
