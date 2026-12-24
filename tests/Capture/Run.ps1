param([ValidateSet('Portable','MSI','MSIX')][string]$Edition='Portable',[int]$Trials=1,[ValidatePattern('^[A-Za-z0-9_-]+$')][string]$Run='trial',[switch]$Pairs,[switch]$Conflict,[switch]$Native,[switch]$PauseCheck)
$ErrorActionPreference='Stop'
if($env:USERNAME -ne 'WDAGUtilityAccount' -or !(Test-Path C:\G1\Pattern.exe)){throw 'Prepared Sandbox required'}
Start-Transcript "C:\Results\$Run.log" -Force
Set-Location C:\G1
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class KeysG1 {
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(string cls,string title);
 [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h,int msg,int w,int l);
 [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
 [DllImport("user32.dll")] static extern void keybd_event(byte k,byte scan,uint flags,IntPtr data);
 [DllImport("kernel32.dll")] public static extern long GetTickCount64();
 [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h,IntPtr after,int x,int y,int w,int height,uint flags);
 [DllImport("user32.dll")] static extern IntPtr WindowFromPhysicalPoint(long xy);
 [DllImport("user32.dll")] static extern bool SetPhysicalCursorPos(int x,int y);
 [DllImport("user32.dll")] static extern void mouse_event(int flags,int x,int y,int data,IntPtr info);
 public static void FocusPattern(IntPtr h){
    SetWindowPos(h,new IntPtr(-1),0,0,0,0,67);
    SetPhysicalCursorPos(80,80);
    if(WindowFromPhysicalPoint((80L<<32)|80)==h) mouse_event(6,0,0,0,IntPtr.Zero);
    SetWindowPos(h,new IntPtr(-2),0,0,0,0,3);
 }
 [DllImport("user32.dll")] public static extern bool RegisterHotKey(IntPtr window,int id,uint mods,uint key);
 [DllImport("user32.dll")] public static extern bool UnregisterHotKey(IntPtr window,int id);
 public static void Trigger(){
   foreach(byte k in new byte[]{17,16,52})keybd_event(k,0,0,IntPtr.Zero);
   foreach(byte k in new byte[]{52,16,17})keybd_event(k,0,2,IntPtr.Zero);
 }
}
"@
if($Conflict){
 if($Pairs -or $Trials -ne 1){throw 'Conflict expects one tray trial'}
 if(![KeysG1]::RegisterHotKey([IntPtr]::Zero,915,6,52)){throw 'Shortcut already occupied'}
}
if($Pairs -and $Edition -ne 'Portable'){throw 'Pairs mode requires portable'}
$env:SHOTBASE_CAPTURE_PREVIEW='1'
$base="C:\G1\$Edition"
$env:SHOTBASE_HOME=$base
$exe='C:\G1\AppC\Shotbase.exe'
if($Native){
 if($Edition -ne 'Portable'){throw 'Native comparison is portable only'}
 $null=New-Item C:\G1\Control -ItemType Directory -Force
 Copy-Item C:\Input\NativeProbe.exe C:\G1\Control\shotbase-capture.exe -Force
 Copy-Item C:\G1\AppC\shotbase-agent.exe C:\G1\Control -Force
 if(!(Test-Path C:\G1\Control\Assets)){Copy-Item C:\G1\AppC\Assets C:\G1\Control -Recurse}
 $exe='C:\G1\Control\shotbase-capture.exe'
}
$agentPath=Join-Path (Split-Path $exe) 'shotbase-agent.exe'
if($Edition -eq 'MSI'){$exe="$env:LOCALAPPDATA\Programs\Shotbase\Shotbase.exe"}
if($Edition -eq 'MSIX'){
 $app=Get-AppxPackage BellawanKusuma.Shotbase
 if(!$app){throw 'MSIX missing'}
 $base="$env:LOCALAPPDATA\Packages\$($app.PackageFamilyName)\LocalState"
 $env:SHOTBASE_HOME=$null
}
New-Item $base -ItemType Directory -Force|Out-Null
New-Item "$base\capture-preview.enabled" -ItemType File -Force|Out-Null
$hash=[BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($base))).Replace('-','').Substring(0,16)
$key="Shotbase-$([Security.Principal.WindowsIdentity]::GetCurrent().User.Value)-$hash"
$tray=[IntPtr]::Zero
try{
 if($Edition -eq 'MSIX'){
  Start-Process explorer.exe "shell:AppsFolder\$($app.PackageFamilyName)!Shotbase"
 }else{
  if($Native){
   Start-Process $agentPath -WindowStyle Hidden -WorkingDirectory $base -ArgumentList "$key --tray"
  }else{Start-Process $exe -ArgumentList '--tray'}
 }
 foreach($attempt in 1..150){
  Start-Sleep -Milliseconds 150
  $tray=[KeysG1]::FindWindow('Shotbase.Tray',$key)
  if($tray -ne [IntPtr]::Zero){break}
 }
 if($tray -eq [IntPtr]::Zero){throw 'No tray'}
 if($Edition -eq 'MSIX'){
  Start-Sleep 4
  foreach($g in Get-Process Shotbase,shotbase-capture -ErrorAction SilentlyContinue){if($g.Path -eq (Join-Path $app.InstallLocation 'Shotbase.exe')){$null=$g.CloseMainWindow()}}
 }
 Start-Sleep 2
 if(Get-Process Shotbase,shotbase-capture -ErrorAction SilentlyContinue){throw 'Gallery still open'}
 $agent=Get-Process shotbase-agent
 Write-Host 'Agent' $agent.Id $agent.Path 'gallery closed'
 if($PauseCheck){
  if($Pairs -or $Native){throw 'Pause check requires application tray'}
  function Read-Pause {
   $pipe=New-Object IO.Pipes.NamedPipeClientStream('.', $key,[IO.Pipes.PipeDirection]::InOut)
   try{
    $pipe.Connect(5000)
    $writer=New-Object IO.StreamWriter($pipe)
    $writer.WriteLine('{"v":1,"id":"g1","method":"library.snapshot","params":{}}')
    $writer.Flush()
    $reader=New-Object IO.StreamReader($pipe)
    return ($reader.ReadLine() | ConvertFrom-Json).result.paused
   }finally{$pipe.Dispose()}
  }
  if(!(Read-Pause)){[void][KeysG1]::PostMessage($tray,273,6,0)}
  Start-Sleep 1
  if(!(Read-Pause)){throw 'Pause failed'}
 }
 $pattern=Start-Process C:\G1\Pattern.exe -PassThru
 Start-Sleep 2
 [void]$pattern.WaitForInputIdle(20000)
 foreach($attempt in 1..80){
  $pattern.Refresh()
  if($pattern.MainWindowHandle -ne [IntPtr]::Zero){break}
  Start-Sleep -Milliseconds 150
 }
 $h=$pattern.MainWindowHandle

 Write-Host "pattern=$h title=$($pattern.MainWindowTitle) PID=$($pattern.Id)"
 if(!$h.ToInt64()){throw 'No fixture'}
 # Keep appends on the guest disk. Publish only once after the loop.
 $out="C:\G1\$Run.csv"
 'iteration,trigger,mode,readyMs,exitMs,id,width,height,dpi,peakWS,privateBytes,packaged,startupMs,frameMs,previewMs,deviceMs,waitMs,copyMs,disposeMs' | Set-Content $out -Encoding ascii
 foreach($i in 1..$Trials){
  $mode=if($i -eq 1){'proof'}elseif($i%2){'success'}else{'cancel'}
  $trigger=if(($i-1)%4 -in 0,3){'tray'}else{'hotkey'}
  if($Pairs){
   $trigger='hotkey'
   if($i -gt 1 -and $i%2 -eq 1){
    [void][KeysG1]::PostMessage($tray,273,5,0)
    if(!$agent.WaitForExit(5000)){throw 'Tray did not exit'}
    $agent=Start-Process $agentPath -WindowStyle Hidden -ArgumentList "$key --tray" -WorkingDirectory $base -PassThru
    foreach($attempt in 1..120){
     Start-Sleep -Milliseconds 60
     $tray=[KeysG1]::FindWindow('Shotbase.Tray',$key)
     if($tray -ne [IntPtr]::Zero){break}
    }
    if($tray -eq [IntPtr]::Zero){throw 'Tray restart failed'}
   }
   if($i -gt 1){$mode=if($i%4 -in 0,1){'success'}else{'cancel'}}
  }
  [IO.File]::WriteAllText('C:\G1\mode',$mode)
  if(Test-Path C:\G1\result){Move-Item C:\G1\result "C:\G1\previous" -Force}
  foreach($attempt in 1..10){
   if([KeysG1]::GetForegroundWindow() -eq $h){break}
   [void](New-Object -ComObject WScript.Shell).AppActivate($pattern.Id)
   [KeysG1]::FocusPattern($h)
   Start-Sleep -Milliseconds 300
  }
  Start-Sleep -Milliseconds 250
  if([KeysG1]::GetForegroundWindow() -ne $h){$fg=[KeysG1]::GetForegroundWindow(); Get-Process | Where-Object MainWindowHandle -eq $fg | Select-Object Name,Id,MainWindowHandle,MainWindowTitle |Format-List; throw "Pattern lost focus $fg"}
  $start=[KeysG1]::GetTickCount64()
  if($trigger -eq 'tray'){[void][KeysG1]::PostMessage($tray,273,9,0)}else{[KeysG1]::Trigger()}
  if($Conflict){
   foreach($attempt in 1..5){[void][KeysG1]::PostMessage($tray,273,9,0)}
   Start-Sleep -Milliseconds 300
   if(@(Get-Process Shotbase,shotbase-capture -ErrorAction SilentlyContinue).Count -gt 1){throw 'Duplicate trigger'}
  }
  while(!(Test-Path C:\G1\result)){
   if(([KeysG1]::GetTickCount64()-$start) -gt 20000){throw "Timeout at $i $trigger"}
   Start-Sleep -Milliseconds 25
  }
  Start-Sleep -Milliseconds 30
  $line=Get-Content C:\G1\result -Raw
  if(!$line.StartsWith($mode+',')){throw $line}
  $a=$line.Split(',')
  $hostProcess=Get-Process -Id $a[2] -ErrorAction SilentlyContinue
  if($hostProcess){
   # Windows PowerShell 5.1 can return a null ExitCode for a process
   # obtained via Get-Process unless the handle is opened before exit.
   try { $null=$hostProcess.Handle } catch { if(!$hostProcess.HasExited){throw} }
   if(!$hostProcess.WaitForExit(5000)){throw "Host lingered at $i"}
   if($null -ne $hostProcess.ExitCode -and $hostProcess.ExitCode -ne 0){throw "Host exit $($hostProcess.ExitCode) at $i"}
  }
  if(Get-Process Shotbase,shotbase-capture -ErrorAction SilentlyContinue){throw 'Unexpected gallery/host'}
  $elapsed=[KeysG1]::GetTickCount64()-$start
  $ready=[long]$a[1]-$start
  "$i,$trigger,$mode,$ready,$elapsed,$($a[2..8] -join ','),$([long]$a[9]-$start),$($a[10]),$($a[11]),$($a[12..15] -join ',')" | Add-Content $out -Encoding ascii
  if($mode -eq 'proof'){Copy-Item C:\G1\proof.png "C:\Results\$Run.png" -Force}
  if($Edition -eq 'MSIX' -and $a[8] -ne 'True'){throw 'Missing identity'}
  if($Edition -ne 'MSIX' -and $a[8] -ne 'False'){throw 'Unexpected identity'}
  if(!$agent -or $agent.HasExited){throw 'Agent exited'}
 }
 if($Conflict){
  if(![KeysG1]::UnregisterHotKey([IntPtr]::Zero,915)){throw 'Lost original shortcut'}
  Write-Host 'PASS shortcut conflict, tray fallback, burst deduplication'
 }
 if($PauseCheck){
  if(!(Read-Pause)){throw 'Capture changed pause state'}
  [void][KeysG1]::PostMessage($tray,273,6,0)
  Start-Sleep 1
  if((Read-Pause) -ne $false){throw 'Resume failed'}
  Write-Host 'PASS pause preserved and resume responsive'
 }
 Write-Host 'DONE' $Edition $Trials
} catch {
 $failed=$true
 Write-Host 'FAIL' $_ $_.ScriptStackTrace
 Get-Process Shotbase* -ErrorAction SilentlyContinue|Format-Table Name,Id,MainWindowTitle
 Get-WinEvent -FilterHashtable @{LogName='Application';Level=2} -MaxEvents 6 -ErrorAction SilentlyContinue | Where-Object Message -match 'Shotbase' | Format-List Message
} finally {
 if($pattern -and !$pattern.HasExited){$pattern.Kill()}
 if($out -and (Test-Path $out)){Copy-Item -LiteralPath $out -Destination "C:\Results\$Run.csv" -Force}
 if($tray -ne [IntPtr]::Zero){[void][KeysG1]::PostMessage($tray,273,5,0)}
 Stop-Transcript
}
if($failed){exit 1}
