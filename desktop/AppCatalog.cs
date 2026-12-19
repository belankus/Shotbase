using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using Microsoft.Win32;

namespace Shotbase;

sealed record CatalogApp(string Id,string Name,string Exe,bool Installed=true)
{
    internal string CacheKey=>Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(Id.ToUpperInvariant())));
}
sealed record IconMapping(string Label,string Id);
sealed record CatalogState(CatalogApp[] Apps,IconMapping[] Mappings);

sealed class AppCatalog
{
    internal static readonly StringComparer Compare=StringComparer.OrdinalIgnoreCase;
    internal readonly CatalogApp[] Apps;
    readonly Dictionary<string,CatalogApp> ids=new(Compare);
    readonly Dictionary<string,CatalogApp> names=new(Compare);
    readonly Dictionary<string,CatalogApp> exes=new(Compare);
    internal readonly Dictionary<string,string> Mappings=new(Compare);

    internal AppCatalog(CatalogState state)
    {
        Apps=state.Apps;
        foreach(var mapping in state.Mappings)Mappings[mapping.Label]=mapping.Id;
        foreach(var app in Apps){
            ids[app.Id]=app;
            Index(names,app.Name,app);
            if(app.Exe.Length>0)Index(exes,Path.GetFileNameWithoutExtension(app.Exe),app);
        }
    }

    // A null index value means multiple programs share the name. Never guess.
    static void Index(Dictionary<string,CatalogApp> index,string key,CatalogApp app)
    {
        if(!index.TryGetValue(key,out var prior) || (prior!=null && !prior.Installed && app.Installed))
            index[key]=app;
        else if(prior==null || prior.Installed==app.Installed)index[key]=null;
    }

    internal CatalogApp Resolve(string label,out bool ambiguous)
    {
        ambiguous=false;
        if(string.IsNullOrWhiteSpace(label) || Compare.Equals(label,"Unknown"))return null;
        if(Mappings.TryGetValue(label,out var mapped))return ids.GetValueOrDefault(mapped);
        if(ids.TryGetValue(label,out var exact))return exact;
        var stem=Executable(label);
        if(!exes.TryGetValue(stem,out var app) && !names.TryGetValue(label,out app))return null;
        ambiguous=app==null;
        return app;
    }

    internal static string Executable(string label)=>label.ToLowerInvariant() switch {
        "vs code" or "visual studio code"=>"Code",
        "microsoft edge"=>"msedge",
        "google chrome"=>"chrome",
        "microsoft excel"=>"excel",
        "microsoft word"=>"winword",
        "microsoft powerpoint"=>"powerpnt",
        "adobe photoshop"=>"photoshop",
        "mozilla firefox"=>"firefox",
        _=>label.EndsWith(".exe",StringComparison.OrdinalIgnoreCase)?label[..^4]:label
    };

    internal IEnumerable<CatalogApp> Search(string query)
    {
        query=query.Trim();
        return Apps.Where(a=>a.Installed && (a.Name.Contains(query,StringComparison.OrdinalIgnoreCase)
            || a.Exe.Contains(query,StringComparison.OrdinalIgnoreCase)
            || a.Id.Contains(query,StringComparison.OrdinalIgnoreCase)))
            .OrderByDescending(a=>Compare.Equals(a.Name,query))
            .ThenByDescending(a=>a.Name.StartsWith(query,StringComparison.OrdinalIgnoreCase));
    }
}

// Only live Shell and App Paths results are allowed to supply icon locations.
// Never parse a user-entered label or data from SQLite as a path or shell command.
sealed class InstalledApps
{
    internal readonly Dictionary<string,string> Sources=new(AppCatalog.Compare);
    internal readonly List<CatalogApp> Apps=new();
    static bool Valid(string value,int max)=>!string.IsNullOrWhiteSpace(value) &&
        value.Length<=max && !value.Any(char.IsControl) && value.IndexOfAny(['\\','/'])<0;

    internal static bool LocalExe(string path)
    {
        if(string.IsNullOrEmpty(path) || !Path.IsPathFullyQualified(path) || path.StartsWith('\\')
            || !path.EndsWith(".exe",StringComparison.OrdinalIgnoreCase))return false;
        return new DriveInfo(Path.GetPathRoot(path)).DriveType==DriveType.Fixed;
    }

    internal static InstalledApps Scan()
    {
        var result=new InstalledApps();
        var seen=new HashSet<string>(AppCatalog.Compare);
        dynamic shell=Activator.CreateInstance(Type.GetTypeFromProgID("Shell.Application",true));
        dynamic folder=shell.NameSpace("shell:AppsFolder");
        dynamic items=folder.Items();
        try{
            // Includes Start Menu shortcuts and packaged applications for this user.
            foreach(dynamic item in items){
                try{
                    string name=item.Name;
                    string id=item.ExtendedProperty("System.AppUserModel.ID") as string;
                    string target=item.ExtendedProperty("System.Link.TargetParsingPath") as string;
                    string exe=LocalExe(target)?Path.GetFileName(target):"";
                    if(!Valid(id,256) || !Valid(name,128) || result.Sources.ContainsKey(id))continue;
                    result.Sources[id]=@"shell:AppsFolder\"+id;
                    result.Apps.Add(new(id,name,exe));
                    if(exe.Length>0)seen.Add(exe);
                }catch(COMException){} // One broken shortcut must not discard the catalog.
                finally{Marshal.ReleaseComObject(item);}
            }
        }finally{
            Marshal.ReleaseComObject(items);
            Marshal.ReleaseComObject(folder);
            Marshal.ReleaseComObject(shell);
        }
        if(result.Apps.Count==0)throw new InvalidOperationException("Windows returned no apps.");
        foreach(var root in new[]{Registry.CurrentUser,Registry.LocalMachine}){
            try{
                using var paths=root.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\App Paths");
                if(paths==null)continue;
                foreach(var exe in paths.GetSubKeyNames()){
                    if(!Valid(exe,128) || !exe.EndsWith(".exe",StringComparison.OrdinalIgnoreCase) || seen.Contains(exe))continue;
                    using var key=paths.OpenSubKey(exe);
                    var path=(key?.GetValue("") as string)?.Trim('"');
                    if(!LocalExe(path) || !File.Exists(path))continue;
                    string id="desktop:"+exe;
                    if(!result.Sources.TryAdd(id,path))continue;
                    result.Apps.Add(new(id,Path.GetFileNameWithoutExtension(exe),exe));
                    seen.Add(exe);
                }
            }catch(UnauthorizedAccessException){}
        }
        return result;
    }
}
