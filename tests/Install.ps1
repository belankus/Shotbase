# Run with Windows PowerShell in a disposable Windows profile.
param([Parameter(Mandatory)][string]$Baseline,[Parameter(Mandatory)][string]$Package,[Parameter(Mandatory)][string]$Image)
$ErrorActionPreference='Stop'
$Baseline=(Resolve-Path $Baseline).Path
$Package=(Resolve-Path $Package).Path
$Image=(Resolve-Path $Image).Path
$env:LOCALAPPDATA=[Environment]::GetFolderPath('LocalApplicationData','Create')
$env:TEMP=[IO.Path]::GetTempPath()
$root=Join-Path $env:LOCALAPPDATA 'Programs\Shotbase'
$menu=Join-Path ([Environment]::GetFolderPath('Programs','Create')) 'Shotbase.lnk'
$login=Join-Path ([Environment]::GetFolderPath('Startup','Create')) 'Shotbase Tray.lnk'
$work=Join-Path $env:TEMP ('Shotbase-Test-'+[guid]::NewGuid())
New-Item $work -ItemType Directory|Out-Null
foreach($path in $root,$menu,$login,'HKCU:\Software\Shotbase'){
    if(Test-Path $path){throw "Refusing to replace existing Shotbase installation: $path"}
}
$env:SHOTBASE_HOME="$work\profile"
$inbox=New-Item "$env:SHOTBASE_HOME\Inbox" -ItemType Directory -Force
Copy-Item $Image "$inbox\original.png"
$before=(Get-FileHash "$inbox\original.png").Hash
function Invoke-Msi($operation,$file,$log){
    $argsLine="$operation `"$file`" /qn /norestart /L*v `"$work\$log.log`""
    $msi=Start-Process "$env:SystemRoot\System32\msiexec.exe" -ArgumentList $argsLine -PassThru -WindowStyle Hidden -Wait
    if($msi.ExitCode -ne 0){
        $details=Select-String -Path "$work\$log.log" -Pattern 'Error [0-9]+|Return value 3|MainEngineThread'|Select-Object -Last 6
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
$installed=$null
try{
    Invoke-Msi /i $Baseline baseline
    $installed=$Baseline
    if(!(Test-Path "$root\Shotbase.exe")){throw "Missing baseline: $root"}
    [Legacy]::Seed("$env:SHOTBASE_HOME\library.db")
    'PASS baseline installed, v1 library seeded'
    Invoke-Msi /i $Package upgrade
    $installed=$Package
    $shortcut=(New-Object -ComObject WScript.Shell).CreateShortcut($menu)
    if(!(Test-Path $menu) -or $shortcut.TargetPath -ne "$root\Shotbase.exe" -or !$shortcut.IconLocation){throw 'Start Menu target or icon missing'}
    $icon=[Drawing.Icon]::ExtractAssociatedIcon($shortcut.TargetPath)
    if(!$icon -or !(Test-Path "$root\Assets\shotbase.ico")){throw 'Missing app icon'}
    $icon.Dispose()
    if(Test-Path $login){throw 'Unrequested startup link'}
    if(!(Test-Path "$root\coreclr.dll") -or !(Test-Path "$root\Shotbase.pri")){throw 'Missing offline runtime or resources'}
    'PASS upgrade, Start Menu target, icon and runtime'
    $key='Shotbase-InstallTest-'+[guid]::NewGuid()
    $agent=Start-Process "$root\shotbase-agent.exe" -ArgumentList $key -PassThru -WindowStyle Hidden -WorkingDirectory $env:SHOTBASE_HOME
    $pipe=[IO.Pipes.NamedPipeClientStream]::new('.',$key,[IO.Pipes.PipeDirection]::InOut)
    try{
        $pipe.Connect(20000)
        $writer=[IO.StreamWriter]::new($pipe)
        $writer.WriteLine('{"v":1,"id":"install","method":"shots.list","params":{}}')
        $writer.Flush()
        $reply=([IO.StreamReader]::new($pipe)).ReadLine()|ConvertFrom-Json
        if($reply.result.items[0].id -ne 42 -or !(Test-Path "$env:SHOTBASE_HOME\library.v1.backup.db")){throw 'Legacy ID or backup missing'}
        'PASS installed agent migrated v1 preserving ID'
    }finally{$pipe.Dispose();if(!$agent.HasExited){$agent.Kill();$agent.WaitForExit()}}
}finally{
    if($installed){Invoke-Msi /x $installed uninstall}
}
if((Test-Path "$root\Shotbase.exe") -or (Test-Path $menu) -or (Test-Path $login)){throw 'Uninstall left executable or shortcuts'}
if((Get-FileHash "$inbox\original.png").Hash -ne $before -or !(Test-Path "$env:SHOTBASE_HOME\library.db")){throw 'Data changed'}
'PASS uninstall retained original SHA-256 and index'
