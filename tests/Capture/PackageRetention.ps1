param([Parameter(Mandatory)][ValidateSet('MSI','MSIX','Remove')][string]$Edition,[switch]$StoreFirst)
$ErrorActionPreference='Stop'
if($env:USERNAME -ne 'WDAGUtilityAccount' -or !(Test-Path C:\G1\Pattern.exe)){throw 'Prepared Sandbox only'}
Set-Location C:\G1
$log="C:\Results\retention-$Edition.txt"
function Record($line){Add-Content $log $line}
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class TrayProbe {
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(string cls,string title);
 [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h,int msg,int w,int l);
}
"@
function Get-TrayKey($base){
    $hash=[BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($base))).Replace('-','').Substring(0,16)
    "Shotbase-$([Security.Principal.WindowsIdentity]::GetCurrent().User.Value)-$hash"
}
function Read-Catalog($key){
    $pipe=New-Object IO.Pipes.NamedPipeClientStream('.', $key,[IO.Pipes.PipeDirection]::InOut)
    try{
        $pipe.Connect(5000)
        $writer=New-Object IO.StreamWriter($pipe)
        $writer.WriteLine('{"v":1,"id":"retention","method":"library.snapshot","params":{}}')
        $writer.Flush()
        $reader=New-Object IO.StreamReader($pipe)
        $reply=$reader.ReadLine()|ConvertFrom-Json
        if(!$reply.result){throw 'Missing catalog'}
        $reply.result
    }finally{$pipe.Dispose()}
}
function Assert-Retention($files){
    foreach($f in $files){
        if((Get-FileHash -LiteralPath $f.Path).Hash -ne $f.Hash){throw "Changed $($f.Path)"}
    }
}
$msi="$env:LOCALAPPDATA\Shotbase"
$dest=Join-Path ([Environment]::GetFolderPath('MyPictures')) 'Screenshots\Shotbase'
try{
    if($Edition -ne 'MSI' -or $StoreFirst){
        $pkg=Get-AppxPackage BellawanKusuma.Shotbase
        if(!$pkg){throw 'MSIX not installed'}
        $store="$env:LOCALAPPDATA\Packages\$($pkg.PackageFamilyName)\LocalState"
    }
    if($Edition -eq 'Remove'){
        $files=@(Import-Csv .\MSI.csv)+(Import-Csv .\MSIX.csv)
        if($files.Count -ne 4){throw 'Expected four captures'}
        Assert-Retention $files
        foreach($homePath in $msi,$store){
            $h=[TrayProbe]::FindWindow('Shotbase.Tray',(Get-TrayKey $homePath))
            if($h -ne [IntPtr]::Zero){[void][TrayProbe]::PostMessage($h,273,5,0)}
        }
        Start-Sleep 3
        if(Get-Process shotbase-agent,Shotbase,shotbase-capture -ErrorAction SilentlyContinue){throw 'App still running'}
        function Remove-StoreCandidate {
            Remove-AppxPackage $pkg.PackageFullName
            if(Get-AppxPackage BellawanKusuma.Shotbase){throw 'MSIX remains'}
            Assert-Retention $files
            Record 'PASS MSIX uninstall preserved four PNG hashes'
        }
        function Remove-DesktopCandidate {
            $process=Start-Process msiexec.exe -ArgumentList '/x C:\G1\G1.msi /qn /norestart' -PassThru -Wait
            if($process.ExitCode -or (Test-Path "$env:LOCALAPPDATA\Programs\Shotbase\Shotbase.exe")){throw 'MSI uninstall failed'}
            Assert-Retention $files
            Record 'PASS MSI uninstall preserved four PNG hashes'
        }
        if($StoreFirst){Remove-DesktopCandidate;Remove-StoreCandidate}
        else{Remove-StoreCandidate;Remove-DesktopCandidate}
        return
    }
    $base=if($Edition -eq 'MSI'){$msi}else{$store}
    $key=Get-TrayKey $base
    $env:SHOTBASE_TEST_FIVE=$null
    New-Item $base -ItemType Directory -Force|Out-Null
    New-Item "$base\capture-preview.enabled" -ItemType File -Force|Out-Null
    if($Edition -eq 'MSIX'){
        Set-Content "$base\capture-shortcut.txt" '5' -Encoding ascii
        $env:SHOTBASE_TEST_FIVE='1'
        Start-Process explorer.exe "shell:AppsFolder\$($pkg.PackageFamilyName)!Shotbase"
    }else{
        Start-Process "$env:LOCALAPPDATA\Programs\Shotbase\Shotbase.exe" -ArgumentList '--tray'
    }
    foreach($i in 1..120){
        Start-Sleep -Milliseconds 250
        if([TrayProbe]::FindWindow('Shotbase.Tray',$key) -ne [IntPtr]::Zero){break}
    }
    Start-Sleep 4
    foreach($g in Get-Process Shotbase -ErrorAction SilentlyContinue){[void]$g.CloseMainWindow()}
    Start-Sleep 2
    $null=Read-Catalog $key
    Record "Tray available $Edition"
    $prior=@(Get-ChildItem "$dest\*.png" -ErrorAction SilentlyContinue).FullName
    $env:SHOTBASE_LIBRARY_TEST='1'
    & C:\Input\EditorTest.ps1 -Installed
    Copy-Item C:\Results\interaction.txt "C:\Results\$Edition-interaction.txt"
    Start-Sleep 5
    $added=@(Get-ChildItem "$dest\*.png"|Where-Object {$_.FullName -notin $prior}|Sort-Object CreationTime)
    if($added.Count -ne 2){throw 'Expected two new captures'}
    if((Get-FileHash $added[0].FullName).Hash -ne (Get-FileHash C:\Results\export.png).Hash){throw 'Save As differs'}
    $added|Get-FileHash|Select-Object Path,Hash|Export-Csv ".\$Edition.csv" -NoTypeInformation
    Copy-Item ".\$Edition.csv" C:\Results
    $keys=@($key)
    if($Edition -eq 'MSIX' -and !$StoreFirst){$keys+=Get-TrayKey $msi}
    if($Edition -eq 'MSI' -and $StoreFirst){$keys+=Get-TrayKey $store}
    foreach($k in $keys){
        $catalog=Read-Catalog $k
        foreach($file in Get-ChildItem "$dest\*.png"){
            if(@($catalog.items|Where-Object {$_.path -eq $file.FullName}).Count -ne 1){throw 'Index mismatch'}
        }
        Record "PASS one entry per file in $k, total $($catalog.items.Count)"
    }
}catch{Record ($_|Out-String);throw}
