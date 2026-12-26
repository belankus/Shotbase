param([switch]$VerifyRegistration)
if($env:USERNAME -ne 'WDAGUtilityAccount' -or !(Test-Path C:\G1\Pattern.exe)){throw 'guest only'}
$ErrorActionPreference='Stop'
Start-Transcript C:\Results\activation.log
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName System.Windows.Forms
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class Focus {
 [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(string cls,string title);
 [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
 [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h,int mode);
 [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h,IntPtr z,int x,int y,int w,int a,uint flags);
 [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr ctx);
 [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr d);
 [DllImport("user32.dll")] public static extern bool SetPhysicalCursorPos(int x,int y);
 [DllImport("user32.dll")] public static extern void mouse_event(int f,int x,int y,int d,IntPtr i);
}
"@
[void][Focus]::SetProcessDpiAwarenessContext([IntPtr](-4))
function Click-Point($x,$y){
 [void][Focus]::SetPhysicalCursorPos($x,$y)
 Start-Sleep -Milliseconds 120
 [Focus]::mouse_event(6,0,0,0,[IntPtr]::Zero)
}
function Check-Front($label){
 for($j=0;$j -lt 65;$j++){
  $app=Get-Process Shotbase -ErrorAction SilentlyContinue|Where-Object MainWindowHandle -ne ([IntPtr]::Zero)|Select-Object -First 1
  if($app -and $app.MainWindowHandle.ToInt64() -and [Focus]::GetForegroundWindow() -eq $app.MainWindowHandle){break}
  Start-Sleep -Milliseconds 100
 }
 Start-Sleep -Milliseconds 650
 $app=Get-Process Shotbase -ErrorAction SilentlyContinue|Where-Object MainWindowHandle -ne ([IntPtr]::Zero)|Select-Object -First 1
 $fg=[Focus]::GetForegroundWindow()
 $passed=$app -and $app.MainWindowHandle -eq $fg -and $fg.ToInt64() -and ![Focus]::IsIconic($fg)
 if(!$passed){$script:failed+=$label}
 "$label foreground=$passed target=$($app.MainWindowHandle) actual=$fg checks=$j"|Tee-Object C:\Results\focus.log -Append
}
$failed=@()
$base="$env:LOCALAPPDATA\Shotbase"
if(!(Get-Process Shotbase -ErrorAction SilentlyContinue)){throw 'Launch the installed gallery first'}

$hash=[BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($base))).Replace('-','').Substring(0,16)
$key="Shotbase-$([Security.Principal.WindowsIdentity]::GetCurrent().User.Value)-$hash"
$tray=[Focus]::FindWindow('Shotbase.Tray',$key)
if(!$tray.ToInt64()){throw 'missing tray'}
[void][Focus]::SetThreadDpiAwarenessContext([IntPtr](-4))
Start-Sleep 1
$pattern=Start-Process C:\G1\Pattern.exe -PassThru
Start-Sleep 2
function Cover {
 $pattern.Refresh()
 [void][Focus]::ShowWindow($pattern.MainWindowHandle,9)
 [void][Focus]::SetWindowPos($pattern.MainWindowHandle,[IntPtr](-1),0,0,940,650,64)
 Click-Point 65 65
 [void][Focus]::SetWindowPos($pattern.MainWindowHandle,[IntPtr](-2),0,0,0,0,3)
 Start-Sleep -Milliseconds 350
 if([Focus]::GetForegroundWindow() -ne $pattern.MainWindowHandle){throw 'pattern not foreground'}
}
function Tray-Open($label,[switch]$DoubleClick){
 Cover
 [void][Focus]::SetThreadDpiAwarenessContext([IntPtr](-4))
 Start-Sleep -Milliseconds 450
 $desktop=[Windows.Automation.AutomationElement]::RootElement
 function Find-Button($label){
  $desktop.FindFirst([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty,$label))
 }
 $open=Find-Button 'Show Hidden Icons'
 if($open){
  $r=$open.Current.BoundingRectangle
  Click-Point ($r.Left+$r.Width/2) ($r.Top+$r.Height/2)
  Start-Sleep -Milliseconds 600
 }
 $icon=Find-Button 'Shotbase · Active'
 if(!$icon){throw 'tray icon missing'}
 $r=$icon.Current.BoundingRectangle
 Write-Host 'tray icon' $r
 [void][Focus]::SetPhysicalCursorPos(($r.Left+$r.Width/2),($r.Top+$r.Height/2))
 Start-Sleep -Milliseconds 160
 if($DoubleClick){
  [Focus]::mouse_event(6,0,0,0,[IntPtr]::Zero)
  Start-Sleep -Milliseconds 70
  [Focus]::mouse_event(6,0,0,0,[IntPtr]::Zero)
  Check-Front $label
  return
 }
 [Focus]::mouse_event(24,0,0,0,[IntPtr]::Zero)
 Start-Sleep -Milliseconds 500
 $item=Find-Button 'Open Shotbase'
 if(!$item){throw 'menu item missing'}
 $rect=$item.Current.BoundingRectangle
 Write-Host 'Open Shotbase UIA' $rect
 Click-Point ($rect.Left+$rect.Width/2) ($rect.Top+$rect.Height/2)
 Check-Front $label
}
function Minimize {
 $app=Get-Process Shotbase|Select-Object -First 1
 [void][Focus]::ShowWindow($app.MainWindowHandle,6)
 Start-Sleep -Milliseconds 500
}
function Exit-UI {
 $app=Get-Process Shotbase|Select-Object -First 1
 [void]$app.CloseMainWindow()
 if(!$app.WaitForExit(8000)){throw 'UI still running'}
}
function Save-Fixture {
 Cover
 [Windows.Forms.SendKeys]::SendWait('^+4')
 Start-Sleep 2
 $cap=Get-Process shotbase-capture
 if([Focus]::GetForegroundWindow() -ne $cap.MainWindowHandle){throw 'no overlay'}
 [void][Focus]::SetPhysicalCursorPos(340,400)
 Start-Sleep -Milliseconds 100
 [Focus]::mouse_event(2,0,0,0,[IntPtr]::Zero)
 Start-Sleep -Milliseconds 100
 [void][Focus]::SetPhysicalCursorPos(610,570)
 Start-Sleep -Milliseconds 200
 [Focus]::mouse_event(4,0,0,0,[IntPtr]::Zero)
 Start-Sleep -Milliseconds 350
 [Windows.Forms.SendKeys]::SendWait('{ENTER}')
}

$captureGlob=[Environment]::GetFolderPath('MyPictures')+'\Screenshots\Shotbase\*.png'

function Assert-Preview($label,$expected){
 Check-Front $label
 $app=Get-Process Shotbase|Where-Object MainWindowHandle -ne ([IntPtr]::Zero)|Select-Object -First 1
 $root=[Windows.Automation.AutomationElement]::FromHandle($app.MainWindowHandle)
 for($i=0;$i -lt 20;$i++){
  $text=$root.FindFirst([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::AutomationIdProperty,'FileNameText'))
  if($text -and !$text.Current.IsOffscreen -and $text.Current.Name -eq $expected){break}
  Start-Sleep -Milliseconds 250
 }
 if($i -eq 20){throw "Wrong preview for $label, expected $expected"}
 Write-Host "PASS preview $expected"
}

function Save-NotificationFixture {
 $before=@(Get-ChildItem $captureGlob -ErrorAction SilentlyContinue | ForEach-Object Name)
 Save-Fixture
 for($attempt=0;$attempt -lt 40;$attempt++){
  if([Focus]::FindWindow('Shotbase.Saved','Shotbase · Screenshot saved') -ne [IntPtr]::Zero){throw 'Unexpected fallback popup'}
  $new=Get-ChildItem $captureGlob -ErrorAction SilentlyContinue|Where-Object {$_.Name -notin $before}|Select-Object -First 1
  if($new -and !(Get-Process shotbase-capture -ErrorAction SilentlyContinue)){
   if($VerifyRegistration){
    $gallery=Get-Process Shotbase | Where-Object MainWindowHandle -ne ([IntPtr]::Zero) | Select-Object -First 1
    $probe=Start-Process -FilePath $gallery.Path -ArgumentList ('--verify-screenshot-notification "'+$new.FullName+'"') -PassThru
    if(!$probe.WaitForExit(15000) -or $probe.ExitCode){throw "Windows did not list notification for $($new.Name)"}
    Write-Host "PASS native registration $($new.Name)"
   }
   return $new.Name
  }
  Start-Sleep -Milliseconds 150
 }
 throw 'Screenshot notification fixture did not save'
}

function Open-NotificationCenterItem($name){
 [void][Focus]::SetThreadDpiAwarenessContext([IntPtr](-4))
 $desktop=[Windows.Automation.AutomationElement]::RootElement
 $all=[Windows.Automation.Condition]::TrueCondition
 $scope=[Windows.Automation.TreeScope]::Descendants
 $clock=$desktop.FindAll($scope,$all)|Where-Object {$_.Current.Name -like 'Clock *' -and !$_.Current.IsOffscreen}|Select-Object -First 1
 if(!$clock){throw 'Windows taskbar clock is unavailable'}
 $r=$clock.Current.BoundingRectangle
 Click-Point ($r.Left+$r.Width/2) ($r.Top+$r.Height/2)
 $expanded=$false
 for($attempt=0;$attempt -lt 30;$attempt++){
  $visible=@($desktop.FindAll($scope,$all)|Where-Object {!$_.Current.IsOffscreen})
  $item=$visible|Where-Object {$_.Current.Name -eq $name}|Select-Object -First 1
  if(!$item){$item=$visible|Where-Object {$_.Current.Name -like "*$name*" -and $_.Current.BoundingRectangle.Width -lt 550}|Select-Object -First 1}
  if($item){
   $r=$item.Current.BoundingRectangle
   Click-Point ($r.Left+$r.Width/2) ($r.Top+$r.Height/2)
   return
  }
  if(!$expanded){
   $expand=$visible|Where-Object {$_.Current.ControlType -eq [Windows.Automation.ControlType]::Button -and
     $_.Current.Name -match '^(Show|Expand).*(more|notifications|Shotbase)'}|Select-Object -First 1
   if($expand){
    $r=$expand.Current.BoundingRectangle
    Click-Point ($r.Left+$r.Width/2) ($r.Top+$r.Height/2)
    $expanded=$true
   }
  }
  Start-Sleep -Milliseconds 200
 }
 throw "Notification Center item missing for $name"
}
try{
 Tray-Open TrayCovered
 Minimize
 Tray-Open TrayMinimized
 Exit-UI
 Tray-Open TrayCold
 Tray-Open TrayDoubleClick -DoubleClick

 $first=Save-NotificationFixture
 $second=Save-NotificationFixture
 if($first -eq $second){throw 'Notification fixtures have the same name'}
 Exit-UI
 Open-NotificationCenterItem $first
 Assert-Preview WindowsNotificationCold $first
 if($failed.Count){throw ("Foreground failed for "+($failed -join ', '))}
}finally{if(!$pattern.HasExited){$pattern.Kill()}}
