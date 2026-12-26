# Run with Windows PowerShell in a disposable Windows profile.
param([Parameter(Mandatory)][string]$Baseline,[Parameter(Mandatory)][string]$Package,[Parameter(Mandatory)][string]$Image,[switch]$FullLifecycle,[switch]$Interactive,[switch]$OcrValidation)
$ErrorActionPreference='Stop'
$Baseline=(Resolve-Path $Baseline).Path
$Package=(Resolve-Path $Package).Path
$Image=(Resolve-Path $Image).Path
$env:LOCALAPPDATA=[Environment]::GetFolderPath('LocalApplicationData','Create')
$env:TEMP=[IO.Path]::GetTempPath()
$root=Join-Path $env:LOCALAPPDATA 'Programs\Shotbase'
$desktopLink=Join-Path ([Environment]::GetFolderPath("DesktopDirectory","Create")) "Shotbase.lnk"
$menu=Join-Path ([Environment]::GetFolderPath('Programs','Create')) 'Shotbase.lnk'
$login=Join-Path ([Environment]::GetFolderPath('Startup','Create')) 'Shotbase Tray.lnk'
$work=Join-Path $env:TEMP ('Shotbase-Test-'+[guid]::NewGuid())
New-Item $work -ItemType Directory|Out-Null
foreach($path in $root,$menu,$desktopLink,$login,'HKCU:\Software\Shotbase'){
    if(Test-Path $path){throw "Refusing to replace existing Shotbase installation: $path"}
}
$data=Join-Path $env:LOCALAPPDATA 'Shotbase'
if($FullLifecycle){
    if($env:USERNAME -notmatch '^ShotTest[0-9a-f]{10}$' -or (Test-Path $data)){throw "Full lifecycle requires a clean temporary account"}
    $env:SHOTBASE_HOME=$null
}else{
    $data="$work\profile"
    $env:SHOTBASE_HOME=$data
}
$inbox=New-Item "$data\Inbox" -ItemType Directory -Force
Copy-Item $Image "$inbox\original.png"
$before=(Get-FileHash "$inbox\original.png").Hash
if($Interactive){
Add-Type @'
using System;
using System.Text;
using System.Runtime.InteropServices;
using System.Collections.Generic;
public class InstallerWindow {
 public delegate bool Callback(IntPtr h, IntPtr p);
 [DllImport("user32.dll")] static extern bool EnumWindows(Callback fn,IntPtr data);
 [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr parent,Callback fn,IntPtr data);
 [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
 [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h,out uint pid);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h,StringBuilder name,int size);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern IntPtr SendMessage(IntPtr h,int msg,int count,StringBuilder text);
 [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h,int msg,int w,int l);
 public static int State(IntPtr h){return (int)SendMessage(h,240,0,null);}
 public static Dictionary<IntPtr,string> Read(uint id){
   var result=new Dictionary<IntPtr,string>();
   Callback child=(h,unused)=>{
     uint pid; GetWindowThreadProcessId(h,out pid);
     if(pid!=id || !IsWindowVisible(h))return true;
     var text=new StringBuilder(512);
     var cls=new StringBuilder(128);
     GetClassName(h,cls,128);
     SendMessage(h,13,512,text);
     string kind=cls.ToString();
     if(kind.StartsWith("WindowsForms10.BUTTON.")) kind="Button";
     result[h]=kind+":"+text.ToString().Replace("&","");
     return true;
   };
   EnumWindows((h,unused)=>{
     uint pid;GetWindowThreadProcessId(h,out pid);
     if(pid==id && IsWindowVisible(h)){child(h,unused);EnumChildWindows(h,child,IntPtr.Zero);}
     return true;
   },IntPtr.Zero);
   return result;
 }
}
'@
}
function Invoke-SetupDialog($msi,$log){
    $action=if($log -eq 'fresh'){'Install'}elseif($log -eq 'purge'){'Uninstall'}else{'Cancel'}
    for($attempt=0;$attempt -lt 720;$attempt++){
        Start-Sleep -Milliseconds 250
        if($msi.HasExited){throw "Installer exited before $action"}
        $nodes=[InstallerWindow]::Read($msi.Id)
        if(!$nodes.Count){continue}
        $controls=$nodes.GetEnumerator()
        $button=$controls | Where-Object {$_.Value -eq "Button:$action"}|Select-Object -First 1
        $box=$nodes.GetEnumerator()|Where-Object {$_.Value -like 'Button:Open Shotbase*' -or $_.Value -like 'Button:Also delete*'}|Select-Object -First 1
        if(!$button){continue}
        if($action -eq 'Finish' -and $log -eq 'fresh'){
            if(!$box){continue}
            if([InstallerWindow]::State($box.Key) -ne 1){throw 'Launch must default to enabled on Finish'}
            if(Get-InstalledProcess Shotbase){throw 'Gallery launched before Finish'}
        }elseif($action -eq 'Uninstall'){
            if(!$box){continue}
            if([InstallerWindow]::State($box.Key) -ne 0){throw 'Data removal enabled by default'}
            [void][InstallerWindow]::PostMessage($box.Key,245,0,0)
            Start-Sleep -Milliseconds 350
            if([InstallerWindow]::State($box.Key) -ne 1){throw 'Could not select data removal'}
        }elseif($box -and $action -ne 'Yes'){throw 'Unexpected option on the initial dialog'}
        Start-Sleep -Milliseconds 600
        if(![InstallerWindow]::PostMessage($button.Key,245,0,0)){throw "Could not invoke $action"}
        "PASS interactive $action"
        if($action -eq 'Yes'){
            $action='Finish'
            continue
        }
        if($action -eq 'Uninstall'){
            $action='Yes'
            continue
        }
        if($action -eq 'Install'){
            $action='Finish'
            continue
        }
        return
    }
    throw "Missing $action dialog for test MSI: $($nodes.Values -join ', ')"
}
function Invoke-Msi($operation,$file,$log,$options=''){
    $argsLine="$operation `"$file`" $options /qn /norestart /L*v `"$work\$log.log`""
    if($Interactive -and $FullLifecycle -and $log -in 'fresh','purge','cancel'){
        # Reopen the product MSI for maintenance. /x uses Windows' basic Yes/No prompt.
        if($log -eq 'purge'){$operation='/i'}
        $argsLine="$operation `"$file`" /norestart /L*v `"$work\$log.log`""
        $msi=Start-Process "$env:SystemRoot\System32\msiexec.exe" -ArgumentList $argsLine -PassThru
        try {Invoke-SetupDialog $msi $log} catch{
            if(!$msi.HasExited){
                [void]$msi.CloseMainWindow()
                if(!$msi.WaitForExit(5000)){$msi.Kill()}
            }
            throw
        }
    }else{
        $msi=Start-Process "$env:SystemRoot\System32\msiexec.exe" -ArgumentList $argsLine -PassThru -WindowStyle Hidden
    }
    if(!$msi.WaitForExit(180000)){throw "$log timeout"}
    if($log -eq 'fresh'){
        Select-String -Path "$work\fresh.log" -Pattern "OpenGallery|LaunchOnFinish|Return value 3" | ForEach-Object {$_.Line}
    }
    if($log -eq 'cancel'){
        if($msi.ExitCode -ne 1602 -or (Test-Path $root)){throw "Cancel failed $($msi.ExitCode)"}
        'PASS MSI cancel without installation'
        return
    }
    if($log -eq "downgrade"){
        if($msi.ExitCode -eq 0 -or !(Select-String -Path "$work\$log.log" -SimpleMatch "A newer Shotbase version is installed.")){throw "Downgrade not blocked by version check"}
        "PASS downgrade rejected";return
    }
    if($msi.ExitCode -ne 0){
        $details=Select-String -Path "$work\$log.log" -Pattern 'Error [0-9]+|Return value 3|MainEngineThread|CustomAction .*returned actual'|Select-Object -Last 10 | ForEach-Object {$_.Line}
        throw "$log failed $($msi.ExitCode) $details"
    }
}
Add-Type -AssemblyName System.Drawing
Add-Type @'
using System;
using System.Runtime.InteropServices;
public class Legacy {
 [DllImport("winsqlite3",CharSet=CharSet.Unicode)] static extern int sqlite3_open16(string path,out IntPtr db);
 [DllImport("winsqlite3")] static extern int sqlite3_exec(IntPtr db,string sql,IntPtr cb,IntPtr arg,IntPtr error);
 [DllImport("winsqlite3")] static extern int sqlite3_close(IntPtr db);
 public static void Seed(string path){
   IntPtr db;
   if(sqlite3_open16(path,out db)!=0)throw new Exception("Open failed");
   try{
     if(sqlite3_exec(db,"CREATE TABLE shots(id INTEGER PRIMARY KEY,name TEXT NOT NULL UNIQUE,present INTEGER NOT NULL);INSERT INTO shots VALUES(42,'original.png',1);PRAGMA user_version=1;",IntPtr.Zero,IntPtr.Zero,IntPtr.Zero)!=0)throw new Exception("Seed failed");
   }finally{sqlite3_close(db);}
 }
}
'@
function Get-InstalledProcess($name){
    Get-Process -Name $name -ErrorAction SilentlyContinue | Where-Object {$_.Path -eq "$root\$name.exe"}
}
function Wait-Condition($message,[scriptblock]$probe){
    for($n=0;$n -lt 80;$n++){
        if((& $probe)){"PASS $message";return}
        Start-Sleep -Milliseconds 250
    }
    throw "Timeout: $message"
}
function Assert-Uninstalled{
    if((Test-Path "$root\Shotbase.exe") -or (Test-Path "$root\shotbase-agent.exe") -or (Test-Path $menu) -or (Test-Path $desktopLink) -or (Test-Path $login)){throw 'Uninstall left executable or shortcuts'}
    if((Get-InstalledProcess Shotbase) -or (Get-InstalledProcess shotbase-agent)){throw 'Still running'}
    if((Get-FileHash "$inbox\original.png").Hash -ne $before){throw 'Original changed'}
}
$installed=$null
try{
    if($Interactive -and $FullLifecycle){Invoke-Msi /i $Package cancel}
    Invoke-Msi /i $Baseline baseline
    $installed=$Baseline
    if(!(Test-Path "$root\Shotbase.exe")){throw "Missing baseline: $root"}
    [Legacy]::Seed("$data\library.db")
    'PASS baseline installed, v1 library seeded'
    if($FullLifecycle){
        $link=(New-Object -ComObject WScript.Shell).CreateShortcut($login)
        $link.TargetPath="$root\Shotbase.exe";$link.Arguments='--tray';$link.WorkingDirectory=$root;$link.Save()
        'Dark'|Set-Content "$data\theme.txt" -Encoding ascii -NoNewline
        '310'|Set-Content "$data\thumbnail-size.txt" -Encoding ascii -NoNewline
        $old=Start-Process "$root\Shotbase.exe" -ArgumentList '--tray' -PassThru
        Wait-Condition 'M3 tray running before upgrade' {Get-InstalledProcess shotbase-agent}
        Wait-Condition 'Original indexed before upgrade' {Test-Path "$data\cache\42.png"}
        $oldAgent=Get-InstalledProcess shotbase-agent
    }
    Invoke-Msi /i $Package upgrade
    $installed=$Package
    $desktopShortcut=(New-Object -ComObject WScript.Shell).CreateShortcut($desktopLink)
    if(!(Test-Path $desktopLink) -or $desktopShortcut.TargetPath -ne "$root\Shotbase.exe" -or !$desktopShortcut.IconLocation){throw "Desktop target or icon missing"}
    $shortcut=(New-Object -ComObject WScript.Shell).CreateShortcut($menu)
    if(!(Test-Path $menu) -or $shortcut.TargetPath -ne "$root\Shotbase.exe" -or !$shortcut.IconLocation){throw 'Start Menu target or icon missing'}
    $icon=[Drawing.Icon]::ExtractAssociatedIcon($shortcut.TargetPath)
    if(!$icon -or !(Test-Path "$root\Assets\shotbase.ico")){throw 'Missing app icon'}
    $icon.Dispose()
    if($FullLifecycle){
        if(!$oldAgent.HasExited){throw 'Old agent still running'}
        $saved=(New-Object -ComObject WScript.Shell).CreateShortcut($login)
        if(!(Test-Path $login) -or $saved.TargetPath -ne "$root\Shotbase.exe" -or $saved.Arguments -ne '--tray'){throw 'Lost startup link'}
        if((Get-Content "$data\theme.txt") -ne 'Dark'){throw 'Lost preference'}
        $expected=if($OcrValidation){'0.2.0-validation.2*'}else{'0.4.0*'}
        if((Get-Item "$root\Shotbase.dll").VersionInfo.ProductVersion -notlike $expected){throw 'Wrong gallery version'}
        'PASS prior agent closed, startup and preferences retained, gallery updated'
        Invoke-Msi /i $Baseline downgrade
    }elseif(Test-Path $login){throw 'Unrequested startup link'}
    if(!(Test-Path "$root\coreclr.dll") -or !(Test-Path "$root\Shotbase.pri")){throw 'Missing offline runtime or resources'}
    'PASS upgrade, desktop and Start menu targets, icons and runtime'
    $key='Shotbase-InstallTest-'+[guid]::NewGuid()
    $agent=Start-Process "$root\shotbase-agent.exe" -ArgumentList $key -PassThru -WindowStyle Hidden -WorkingDirectory $data
    $pipe=[IO.Pipes.NamedPipeClientStream]::new('.',$key,[IO.Pipes.PipeDirection]::InOut)
    try{
        $pipe.Connect(20000)
        $writer=[IO.StreamWriter]::new($pipe)
        $writer.WriteLine('{"v":1,"id":"install","method":"shots.list","params":{}}')
        $writer.Flush()
        $reply=([IO.StreamReader]::new($pipe)).ReadLine()|ConvertFrom-Json
        if($reply.result.items[0].id -ne 42 -or !(Test-Path "$data\library.v1.backup.db")){throw 'Legacy ID or backup missing'}
        if(!$reply.result.ocrSupported){throw 'OCR feature missing'}
        if($OcrValidation -and (!$reply.result.ocrSupported -or !(Test-Path "$data\library.v6.backup.db"))){throw 'Missing OCR feature or schema 6 backup'}
        'PASS installed agent migrated v1 preserving ID'
        if($FullLifecycle){
            $iconName=('A'*64)+'.png'
            New-Item "$data\icons\32" -ItemType Directory -Force | Out-Null
            Copy-Item $Image "$data\icons\32\$iconName"
            'fixture' | Set-Content "$data\catalog.db"
        }
    }finally{$pipe.Dispose();if(!$agent.HasExited){$agent.Kill();$agent.WaitForExit()}}
}finally{
    if($installed){Invoke-Msi /x $installed uninstall}
}
Assert-Uninstalled
if(!(Test-Path "$data\library.db")){throw 'Data changed'}
'PASS uninstall retained original SHA-256 and index'
if($FullLifecycle){
    # Preview 4 opens the seeded v1 database directly at schema 6.
    $priorBackup=if($OcrValidation){'library.v6.backup.db'}else{'library.v5.backup.db'}
    foreach($file in 'theme.txt','thumbnail-size.txt',$priorBackup,'library.v1.backup.db','cache\42.png','catalog.db',"icons\32\$iconName"){
        if(!(Test-Path "$data\$file")){throw "Default uninstall lost $file"}
    }

    # Move only the dedicated test profile aside to exercise a truly fresh install.
    if((Resolve-Path $data).Path -ne "$env:LOCALAPPDATA\Shotbase"){throw 'Unexpected data path'}
    Move-Item -LiteralPath $data -Destination "$work\retained"
    $installed=$null
    try{
        Invoke-Msi /i $Package fresh 'LAUNCHSHOTBASE=1'
        $installed=$Package
        Wait-Condition 'Fresh MSI launched gallery' {Get-InstalledProcess Shotbase}
        Wait-Condition 'Fresh MSI started agent' {Get-InstalledProcess shotbase-agent}
        if((Test-Path $login) -or !(Test-Path $menu) -or !(Test-Path $desktopLink)){throw 'Unexpected shortcuts'}
        $captureFolder=Join-Path ([Environment]::GetFolderPath('MyPictures')) 'Screenshots\Shotbase'
        Wait-Condition 'Fresh library and screenshot folder ready' {
            (Test-Path "$data\library.db") -and (Test-Path $captureFolder -PathType Container)
        }
        if(Test-Path "$data\Inbox"){throw 'Fresh profile created a legacy Inbox'}
        $original=Join-Path $captureFolder 'original.png'
        Copy-Item $Image $original
        Wait-Condition 'Fresh agent created thumbnail' {Test-Path "$data\cache\1.png"}
        'Dark'|Set-Content "$data\theme.txt"
        '310'|Set-Content "$data\thumbnail-size.txt"
        '1'|Set-Content "$data\exit-on-close"
        if($OcrValidation){

            foreach($name in 'library.v7.backup.db','ocr-badges','ocr-intro-seen'){'1'|Set-Content "$data\$name"}
        }
        Copy-Item "$work\retained\$priorBackup" "$data\$priorBackup"
        Copy-Item "$work\retained\library.v1.backup.db" "$data\library.v1.backup.db"
        Copy-Item $Image "$data\keep.png"
        'unrelated'|Set-Content "$data\cache\keep.txt"
        Wait-Condition 'Fresh gallery created catalog' {Test-Path "$data\catalog.db"}
        New-Item "$data\icons\32" -ItemType Directory -Force | Out-Null
        Copy-Item $Image "$data\icons\32\$iconName"
        'unrelated'|Set-Content "$data\icons\32\keep.txt"
        Invoke-Msi /x $Package purge 'REMOVEUSERDATA=1'
        $installed=$null
        Assert-Uninstalled
        foreach($file in 'theme.txt','thumbnail-size.txt','exit-on-close','library.v5.backup.db','library.v1.backup.db','library.db','cache\1.png','catalog.db',"icons\32\$iconName"){
            if(Test-Path "$data\$file"){throw "Opt-in cleanup left $file"}
        }
        if(!(Test-Path "$data\icons\32\keep.txt") -or !(Test-Path "$data\cache\keep.txt") -or (Get-FileHash "$data\keep.png").Hash -ne $before){throw 'Unrelated data changed'}
        if((Get-FileHash -LiteralPath $original).Hash -ne $before){throw 'Original in the screenshot folder changed'}
        if($OcrValidation){
            foreach($name in 'library.v6.backup.db','library.v7.backup.db','ocr-badges','ocr-intro-seen'){
                if(Test-Path "$data\$name"){throw "Cleanup left $name"}
            }
        }
        'PASS live uninstall closed gallery and agent, opt-in cleanup retained originals and unrelated files'
    }finally{if($installed){Invoke-Msi /x $installed cleanup}}
}
