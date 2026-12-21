param([string]$BuildFolder="$PSScriptRoot\..\desktop\bin\x64\Debug\*\win-x64",[switch]$ProgressTest,[switch]$RetryTest)
. "$PSScriptRoot\M11.ps1" -BuildFolder $BuildFolder -TrayHelpersOnly
# WinUI replaces the automation tree while a ContentDialog closes.
function Get-PickerElements {
 for($attempt=0;;$attempt++){
  try {
   $nodes=Get-Elements
   return $nodes
  } catch {
   $reason=$_.Exception.GetBaseException()
   if($ui.HasExited -or $attempt -ge 4 -or
      ($reason -isnot [Windows.Automation.ElementNotAvailableException] -and $reason.HResult -ne -2147220991)){throw}
   Start-Sleep -Milliseconds 120
  }
 }
}
function Click-Control($label, $last=$false) {
 for($attempt=0;$attempt -lt 15;$attempt++){
  $buttons=@(Get-PickerElements | Where-Object {$_.Current.Name -eq $label -and $_.Current.IsEnabled -and $_.Current.ControlType -eq [Windows.Automation.ControlType]::Button})
  if($buttons.Count){break}
  Start-Sleep -Milliseconds 120
 }
 if(!$buttons.Count){throw "No enabled $label button"}
 $node=if($last){$buttons[-1]}else{$buttons[0]}
 $node.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
}
try {
 $folder=New-Item "$env:SHOTBASE_HOME-source" -ItemType Directory
 Copy-Item "$PSScriptRoot\fixtures\Orchid.png" $folder
 if($ProgressTest){
  foreach($i in 1..99){[IO.File]::Copy("$folder\Orchid.png","$folder\$i.png")}
 }
 Copy-Item "$PSScriptRoot\fixtures\Alpine.png" $inbox
 Start-Gallery '1 screenshot'
 Find-Tray
 Click-Control 'Add folder'
 Wait-Check 'Native picker' {
  $script:dialog=Get-PickerElements | Where-Object {$_.Current.ClassName -eq '#32770'} | Select-Object -First 1
  $null -ne $dialog
 }
 Start-Sleep -Milliseconds 900
 Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class PickerNative {
 public delegate bool Callback(IntPtr h,IntPtr p);
 [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr h,Callback fn,IntPtr p);
 [DllImport("user32.dll")] static extern int GetDlgCtrlID(IntPtr h);
 [DllImport("user32.dll")] static extern int GetClassName(IntPtr h,System.Text.StringBuilder s,int count);
 [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
 public static IntPtr Field(IntPtr h){
   IntPtr result=IntPtr.Zero;
   EnumChildWindows(h,(child,_)=>{
     var s=new System.Text.StringBuilder(128);
     GetClassName(child,s,128);
     if(IsWindowVisible(child) && s.ToString()=="Edit"){
       if(GetDlgCtrlID(child)!=1152) return true;
       result=child;
     }
     return true;
   },IntPtr.Zero);
   return result;
 }
 [DllImport("user32.dll")] public static extern IntPtr GetDlgItem(IntPtr hwnd,int id);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern IntPtr SendMessage(IntPtr hwnd,int msg,int w,string text);
}
'@
 $h=[IntPtr]$dialog.Current.NativeWindowHandle
 $field=[PickerNative]::Field($h)
 $ok=[PickerNative]::GetDlgItem($h,1)
 if($field -eq [IntPtr]::Zero -or $ok -eq [IntPtr]::Zero){throw "Missing controls $h $field $ok"}
 [void][PickerNative]::SendMessage($field,12,0,$folder.FullName)
 [void][TestWindow]::PostMessage($ok,245,0,0)
 Wait-Check 'Confirmation' {(Get-PickerElements | ForEach-Object {$_.Current.Name}) -contains 'Add screenshot folder?'}
 if($RetryTest){
  $source=$folder.FullName
  [IO.Directory]::Move($source,"$source-offline")
 }
 Click-Control 'Add folder'
 if($RetryTest){
  try{
   Wait-Check 'Unavailable folder failed' {(Get-PickerElements).Current.Name -contains 'Failed details'}
   Click-Control 'Failed details'
   Wait-Check 'Retry offered' {(Get-PickerElements).Current.Name -contains 'Retry'}
  }finally{[IO.Directory]::Move("$source-offline",$source)}
  Click-Control 'Retry'
 }
 if($ProgressTest){
  Wait-Check 'Gallery indexing with Reading library' {
   $names=(Get-PickerElements).Current.Name
   $names -contains 'Indexing details' -and $names -contains 'Reading library…'
  }
  Click-Control 'Indexing details'
  Wait-Check 'Flyout counter' {(Get-PickerElements).Current.Name -like '* / 100 files*'}
  Click-Control 'Pause'
  Wait-Check 'Paused flyout' {(Get-PickerElements).Current.Name -contains 'Resume'}
  Click-Control 'Resume'
  Invoke-Tray 4
  Wait-Check 'Pending folder with live counter' {
   $names=(Get-PickerElements).Current.Name
   $names -contains $folder.FullName -and $names -like 'Indexing* / 100'
  }
  Click-Control 'Back to gallery'
  $deadline=[datetime]::UtcNow.AddSeconds(90)
  do {
   Start-Sleep -Milliseconds 500
   $names=(Get-PickerElements).Current.Name
   if([datetime]::UtcNow -gt $deadline){throw "Indexing did not finish: $names"}
  }until($names -contains '101 screenshots' -and $names -contains 'Active')
  'PASS monitoring restored with 101 screenshots'
 }else{Assert-Gallery '2 screenshots'}
 Invoke-Tray 4
 Wait-Check 'Settings list' {(Get-PickerElements | ForEach-Object {$_.Current.Name}) -contains $folder.FullName}
 Click-Control "Folder actions for $($folder.Name)"
 Wait-Check 'Root menu' {Get-PickerElements | Where-Object {$_.Current.Name -eq 'Remove folder'}}
 $remove=Get-PickerElements | Where-Object {$_.Current.Name -eq 'Remove folder'} | Select-Object -First 1
 $remove.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
 Wait-Check 'Removal dialog' {(Get-PickerElements | ForEach-Object {$_.Current.Name}) -contains 'Remove folder?'}
 Click-Control 'Cancel'
 Wait-Check 'Cancel retains indexed folder' {
  $nodes=Get-PickerElements
  $names=$nodes | ForEach-Object {$_.Current.Name}
  $names -notcontains 'Remove folder?' -and $names -contains $folder.FullName -and
   @($nodes | Where-Object {$_.Current.Name -like 'Folder actions for *' -and $_.Current.IsEnabled}).Count -eq 2
 }
 Click-Control "Folder actions for $($folder.Name)"
 Wait-Check 'Root menu' {Get-PickerElements | Where-Object {$_.Current.Name -eq 'Remove folder'}}
 $remove=Get-PickerElements | Where-Object {$_.Current.Name -eq 'Remove folder'} | Select-Object -First 1
 $remove.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
 Wait-Check 'Removal dialog again' {(Get-PickerElements | ForEach-Object {$_.Current.Name}) -contains 'Remove folder?'}
 Click-Control 'Remove'
 Wait-Check 'Folder removed from Settings' {
  $names=Get-PickerElements | ForEach-Object {$_.Current.Name}
  $names -contains 'Back to gallery' -and $names -notcontains 'Remove folder?' -and
   $names -notcontains $folder.FullName -and $names -contains 'Folder actions for Inbox'
 }
 Click-Control 'Back to gallery'
 Assert-Gallery '1 screenshot'
 if(!(Test-Path "$folder\Orchid.png")){throw 'Source removed'}
 'PASS original retained'
}finally{
 if($tray){Invoke-Tray 5}
 Start-Sleep -Seconds 1
 if($ui -and !$ui.HasExited){$ui.Kill()}
 Stop-TestAgent
}
