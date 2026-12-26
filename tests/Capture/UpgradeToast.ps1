if($env:USERNAME -ne 'WDAGUtilityAccount'){throw 'guest only'}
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
$failed=@()
$exe="$env:LOCALAPPDATA\Programs\Shotbase\Shotbase.exe"
$file="$env:LOCALAPPDATA\Shotbase\Inbox\Alpine.png"
if(!(Test-Path $file)){throw 'Fixture missing'}
Get-Service Wpn* | Format-Table Name,Status
whoami.exe /groups | Select-String 'S-1-16-'
$p=Start-Process $exe -ArgumentList ('--notify-screenshot "'+$file+'"') -PassThru
if(!$p.WaitForExit(20000)){throw "Toast timed out"}
"Toast exit $($p.ExitCode)"
if($p.ExitCode -ne 0){throw "Toast exit $($p.ExitCode)"}
'PASS native toast assigned ID'
for($i=0;$i -lt 14;$i++){
 Start-Sleep -Milliseconds 650
 $nodes=[Windows.Automation.AutomationElement]::RootElement.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)|Where-Object {!$_.Current.IsOffscreen}
 $button=$nodes|Where-Object {$_.Current.Name -eq 'Open in Shotbase'}|Select-Object -First 1
 if($button){break}
 if($i -eq 3){
  $clock=$nodes|Where-Object {$_.Current.Name -like 'Clock *'}|Select-Object -First 1
  if($clock){$r=$clock.Current.BoundingRectangle;Click-Point ($r.Left+$r.Width/2) ($r.Top+$r.Height/2)}
 }
}
if(!$button){$nodes|ForEach-Object {$_.Current.Name}|Set-Content C:\Results\shell.txt;throw 'Action not visible'}
'PASS Open in Shotbase visible'
$r=$button.Current.BoundingRectangle
Click-Point ($r.Left+$r.Width/2) ($r.Top+$r.Height/2)
Assert-Preview Toast 'Alpine.png'
if($failed.Count){throw 'Not foreground'}
