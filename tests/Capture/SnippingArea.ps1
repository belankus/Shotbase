if($env:USERNAME -ne 'WDAGUtilityAccount' -or !(Test-Path C:\G1\Pattern.exe)){throw 'guest only'}
$ErrorActionPreference='Stop'
Start-Transcript C:\Results\area.log
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName System.Windows.Forms
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class Focus {
 [DllImport("user32.dll")] public static extern IntPtr GetDlgItem(IntPtr w,int id);
 [DllImport("user32.dll")] public static extern bool IsWindowEnabled(IntPtr w);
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
$base="$env:LOCALAPPDATA\Shotbase"
if((Test-Path "$base\capture-preview.enabled") -or (Test-Path "$base\capture-shortcut.txt")){throw 'Fresh profile required'}
$pattern=Start-Process C:\G1\Pattern.exe -PassThru
function Open-Editor {
 Start-Sleep 2
 $pattern.Refresh()
 if(!$pattern.MainWindowHandle.ToInt64()){throw "pattern missing"}
 [void][Focus]::SetWindowPos($pattern.MainWindowHandle,[IntPtr](-1),0,0,0,0,3)
 Click-Point 65 65
 [void][Focus]::SetWindowPos($pattern.MainWindowHandle,[IntPtr](-2),0,0,0,0,3)
 Start-Sleep -Milliseconds 400
 if([Focus]::GetForegroundWindow() -ne $pattern.MainWindowHandle){throw 'pattern not active'}
 [Windows.Forms.SendKeys]::SendWait('^+4')
 Start-Sleep 3
 $script:w=[Focus]::FindWindow("Shotbase.Preview","Shotbase Capture")
 if(!$w.ToInt64() -or [Focus]::GetForegroundWindow() -ne $w){throw 'Capture not active'}
}
function Check-Area($full){
 Start-Sleep -Milliseconds 600
 if([Focus]::GetForegroundWindow() -ne $w -or [Focus]::IsWindowEnabled([Focus]::GetDlgItem($w,12)) -ne $full){throw "Expected fullscreen=$full"}
 Write-Host "PASS fullscreen=$full"
}
function Click-Tool($id){
 $r=[Windows.Automation.AutomationElement]::FromHandle([Focus]::GetDlgItem($w,$id)).Current.BoundingRectangle
 Click-Point ($r.Left+$r.Width/2) ($r.Top+$r.Height/2)
 Start-Sleep -Milliseconds 400
}
function Choose-Area($letter){
 Click-Tool 13
 [Windows.Forms.SendKeys]::SendWait($letter)
}
try{
 Open-Editor
 Check-Area $false
 Choose-Area 'f'
 Check-Area $true
 Click-Tool 1
 Check-Area $true
 Choose-Area 'r'
 Check-Area $false
 [Windows.Forms.SendKeys]::SendWait('{ESC}')
 Start-Sleep 1
 Open-Editor
 Check-Area $false
 Choose-Area 'f'
 Check-Area $true
 $rect=[Windows.Automation.AutomationElement]::FromHandle($w).Current.BoundingRectangle
 [Windows.Forms.SendKeys]::SendWait('{ENTER}')
 Start-Sleep 3
 $png=Get-ChildItem ([Environment]::GetFolderPath('MyPictures')+'\Screenshots\Shotbase\*.png')|Sort-Object CreationTimeUtc -Descending|Select-Object -First 1
 $img=[Drawing.Image]::FromFile($png.FullName)
 try{
  if($img.Width -ne $rect.Width -or $img.Height -ne $rect.Height){throw 'Unexpected image dimensions'}
  Write-Host "PASS saved $($img.Width)x$($img.Height)"
 }finally{$img.Dispose()}
}finally{

 if(!$pattern.HasExited){$pattern.Kill()}
}
