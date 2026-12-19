# Pure lookup checks and the production MSI cleanup routine in a disposable directory.
$ErrorActionPreference='Stop'
$root=New-Item -ItemType Directory "$PSScriptRoot\.runs\$([guid]::NewGuid())"
$source=Get-Content "$PSScriptRoot\..\desktop\AppCatalog.cs" -Raw
Add-Type -TypeDefinition ($source+@'

public static class CheckCatalog {
    public static void Run(){
        var code=new CatalogApp("Editor.Code","Visual Studio Code","Code.exe");
        var old=new CatalogApp("Old.App","Uninstalled","old.exe",false);
        var a=new CatalogApp("App.A","Viewer","view.exe");
        var b=new CatalogApp("App.B","Viewer","view.exe");
        var catalog=new AppCatalog(new CatalogState([a,b,code,old],[new IconMapping("Custom","App.B")]));
        foreach(string key in new[]{"VS Code","code.EXE","Editor.Code","visual studio code"})
            if(catalog.Resolve(key,out _)!=code)throw new Exception(key);
        foreach(string key in new[]{"Viewer","view"})
            if(catalog.Resolve(key,out bool ambiguous)!=null || !ambiguous)throw new Exception(key);
        if(catalog.Resolve("Unknown",out _)!=null || catalog.Resolve("Custom",out _)!=b ||
            catalog.Resolve("old",out _)!=old || catalog.Search("old").Any() ||
            catalog.Search("APP.").Count()!=2)throw new Exception("Catalog mismatch");
    }
}
'@)
[Shotbase.CheckCatalog]::Run()
'PASS alias, identity, ambiguity, history and manual override'
@'
using System;
using System.IO;
class CleanupTest {
    static void Main(){
        string root=Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"fixture");
        Directory.CreateDirectory(root);
        foreach(var size in new[]{"16","24","32","48"}){
            var dir=Directory.CreateDirectory(Path.Combine(root,"icons",size));
            File.WriteAllText(Path.Combine(dir.FullName,new string('B',64)+".png"),"cached");
            File.WriteAllText(Path.Combine(dir.FullName,"keep.png"),"original");
        }
        File.WriteAllText(Path.Combine(root,"catalog.db"),"test");
        Lifecycle.ClearData(root);
        if(File.Exists(Path.Combine(root,"catalog.db")) ||
            Directory.GetFiles(root,"*.png",SearchOption.AllDirectories).Length!=4 ||
            Directory.GetFiles(root,"keep.png",SearchOption.AllDirectories).Length!=4)
            throw new Exception("Cleanup mismatch");
    }
}
'@ | Set-Content "$root\Test.cs"
& "$env:windir\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /main:CleanupTest "/out:$root\Check.exe" "$PSScriptRoot\..\packaging\Lifecycle.cs" "$root\Test.cs"
if($LASTEXITCODE){throw 'Compile failed'}
& "$root\Check.exe"
if($LASTEXITCODE){throw 'Cleanup failed'}
'PASS opt-in MSI cleanup and unrelated files'
