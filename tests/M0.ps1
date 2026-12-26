# Run from PowerShell 7 after building Debug x64.
param([string]$BuildFolder="$PSScriptRoot\..\desktop\bin\x64\Debug\*\win-x64",[switch]$HelpersOnly,[switch]$FreshQuickStart)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName System.Drawing
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class TestWindow {
 [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h,int msg,int w,int l);
 [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
 [DllImport("user32.dll")] static extern bool GetGUIThreadInfo(uint id,ref Info info);
 [StructLayout(LayoutKind.Sequential)] struct Info {
    public int size, flags;
    public IntPtr active,focus,capture,menu,move,caret;
    public int x,y,w,h;
 }
 public static void Key(IntPtr hwnd, int key) {
    var info=new Info{size=Marshal.SizeOf<Info>()};
    uint pid,focusPid;
    uint tid=GetWindowThreadProcessId(hwnd,out pid);
    if(!GetGUIThreadInfo(tid, ref info) || info.focus==IntPtr.Zero ||
       GetWindowThreadProcessId(info.focus,out focusPid)!=tid || focusPid!=pid)
       throw new Exception("Test window does not have focus");
    PostMessage(info.focus,256,key,1);
    PostMessage(info.focus,257,key,unchecked((int)0xc0000001));
 }
}
'@
$exe=(Get-Item "$BuildFolder\Shotbase.exe").FullName
$env:SHOTBASE_HOME=Join-Path "$PSScriptRoot\.runs" ([guid]::NewGuid().ToString())
$inbox=New-Item -ItemType Directory "$env:SHOTBASE_HOME\Inbox" -Force
if(!$FreshQuickStart){New-Item -ItemType File "$env:SHOTBASE_HOME\quick-start.seen" | Out-Null}
$sha=[Security.Cryptography.SHA256]::Create()
try{$hash=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($env:SHOTBASE_HOME))).Replace('-','').Substring(0,16)}
finally{$sha.Dispose()}
function Get-TestAgent {
 Get-CimInstance Win32_Process -Filter "Name='shotbase-agent.exe'" | Where-Object { $_.CommandLine -like "*$hash*" }
}
function Stop-TestAgent {
 Get-TestAgent | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
}
function Close-Gallery {
 if($script:ui -and !$script:ui.HasExited){
  Start-Sleep -Milliseconds 750
  $script:ui=Get-Process -Id $script:ui.Id

  [void][TestWindow]::PostMessage($script:ui.MainWindowHandle,16,0,0)
  if(!$script:ui.WaitForExit(4000)){throw 'Window did not close'}
 }
}
function Get-Elements {
 $ui.Refresh()
 if($ui.HasExited){throw "UI exited $($ui.ExitCode)"}
 if($ui.MainWindowHandle -eq [IntPtr]::Zero){return}
 $root=[Windows.Automation.AutomationElement]::FromHandle($ui.MainWindowHandle)
 for($attempt=0;$attempt -lt 3;$attempt++){
  try{return $root.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)}
  catch{
   if($attempt -eq 2 -or $ui.HasExited){throw}
   Start-Sleep -Milliseconds 200
   $root=[Windows.Automation.AutomationElement]::FromHandle($ui.MainWindowHandle)
  }
 }
}
function Assert-Gallery($expected){
 for($i=0;$i -lt 40;$i++){
  Start-Sleep -Milliseconds 300
  $nodes=Get-Elements
  $names=@($nodes | ForEach-Object {$_.Current.Name})
  if($names -contains $expected -and $names -match '\.(png|jpg|jpeg)$' -and
     ($nodes | Where-Object {$_.Current.ControlType.ProgrammaticName -eq 'ControlType.ListItem' -and $_.Current.BoundingRectangle.Width -gt 0})){break}
 }
 if($names -notcontains $expected){throw "Expected $expected, found $names"}
 $tile=$nodes | Where-Object {$_.Current.ControlType.ProgrammaticName -eq 'ControlType.ListItem'} | Select-Object -First 1
 if(!$tile -or $tile.Current.BoundingRectangle.Width -le 0){throw "No gallery item rendered: $names"}
 if($env:SHOTBASE_TEST_SCALE){
  # The tile width now changes with the column count. Measure scale on the fixed-size logo.
  $logo=$nodes | Where-Object {$_.Current.AutomationId -eq 'Brand'} | Select-Object -First 1
  $width=$logo.Current.BoundingRectangle.Width
  $list=$nodes | Where-Object {$_.Current.AutomationId -eq 'Shots'} | Select-Object -First 1
  $viewport=$list.Current.BoundingRectangle
  $bounds=$tile.Current.BoundingRectangle
  if($bounds.Right -gt $viewport.Right+1 -or $bounds.Y -ge $viewport.Bottom){throw 'Tile outside viewport'}
  if ($env:SHOTBASE_TEST_SCALE -eq '125') { $script:baseWidth=$width }
  elseif ([Math]::Abs($width/$script:baseWidth - 1.6) -gt 0.05) {throw "Unexpected scale ratio: $width / $script:baseWidth"}
  "Logo $width px, tile $($bounds.Width) px"
 }
 $files=Get-ChildItem "$env:SHOTBASE_HOME\cache" -Filter *.png
 if($files.Count -ne [int]($expected.Split(' ')[0])){throw 'Wrong cache count'}
 foreach($file in $files){
  $bmp=[Drawing.Image]::FromFile($file.FullName)
  try {if($bmp.Width -ne 480 -or $bmp.Height -ne 270){throw 'Bad preview'}} finally {$bmp.Dispose()}
 }
 if(@(Get-TestAgent).Count -ne 1){throw 'Expected exactly one agent'}
 "PASS $expected · $env:SHOTBASE_TEST_THEME $env:SHOTBASE_TEST_SCALE"
}
function Start-Gallery($expected){
 $script:ui=Start-Process $exe -PassThru
 Assert-Gallery $expected
}
function Get-Hashes { (Get-FileHash "$inbox\*" -Algorithm SHA256).Hash -join ',' }
if ($HelpersOnly) {return}
try {
 $env:SHOTBASE_TEST_SCALE=''
 $env:SHOTBASE_TEST_THEME=''
 Copy-Item "$PSScriptRoot\fixtures\Alpine.png" $inbox
 Start-Gallery '1 screenshot'
 Close-Gallery
 Stop-TestAgent
 Start-Gallery '1 screenshot'
 Close-Gallery
 Copy-Item "$PSScriptRoot\fixtures\*" $inbox
 $before=Get-Hashes
 $five='5 screenshots · Could not read: Broken.png'
 Start-Gallery $five
 Close-Gallery
 Stop-TestAgent
 foreach($scale in 125,200){
  foreach($theme in 'Light','Dark'){
   $env:SHOTBASE_TEST_SCALE="$scale"
   $env:SHOTBASE_TEST_THEME=$theme
   Start-Gallery $five
   Close-Gallery
  }
 }
 if($before -ne (Get-Hashes)){throw 'Original changed'}
 'PASS SHA-256'
 Start-Gallery $five
 [TestWindow]::Key($ui.MainWindowHandle,9)
 Start-Sleep -Milliseconds 300
 $focus=[Windows.Automation.AutomationElement]::FocusedElement.Current
 if($focus.ProcessId -ne $ui.Id){throw 'Keyboard focus outside gallery'}
 "PASS Tab -> $($focus.Name)"
 Stop-TestAgent
 Copy-Item "$PSScriptRoot\fixtures\Alpine.png" "$inbox\Recovery.png"
 [TestWindow]::Key($ui.MainWindowHandle,116) # F5
 Assert-Gallery '6 screenshots · Could not read: Broken.png'
 'PASS recovery'
} finally {
 try { Close-Gallery } finally { Stop-TestAgent }
}
