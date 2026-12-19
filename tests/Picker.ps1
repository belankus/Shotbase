param([string]$BuildFolder="$PSScriptRoot\..\desktop\bin\x64\Debug\*\win-x64")
. "$PSScriptRoot\M11.ps1" -BuildFolder $BuildFolder -TrayHelpersOnly
function Click-Control($label, $last=$false) {
 $buttons=@(Get-Elements | Where-Object {$_.Current.Name -eq $label -and $_.Current.ControlType -eq [Windows.Automation.ControlType]::Button})
 if(!$buttons.Count){throw "No $label button"}
 $node=if($last){$buttons[-1]}else{$buttons[0]}
 $node.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
}
try {
 $folder=New-Item "$env:SHOTBASE_HOME-source" -ItemType Directory
 Copy-Item "$PSScriptRoot\fixtures\Orchid.png" $folder
 Copy-Item "$PSScriptRoot\fixtures\Alpine.png" $inbox
 Start-Gallery '1 screenshot'
 Find-Tray
 Click-Control 'Add folder'
 Wait-Check 'Native picker' {
  $script:dialog=Get-Elements | Where-Object {$_.Current.ClassName -eq '#32770'} | Select-Object -First 1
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
 Wait-Check 'Confirmation' {(Get-Elements | ForEach-Object {$_.Current.Name}) -contains 'Add screenshot folder?'}
 Click-Control 'Add folder'
 Assert-Gallery '2 screenshots'
 Invoke-Tray 4
 Wait-Check 'Settings list' {(Get-Elements | ForEach-Object {$_.Current.Name}) -contains $folder.FullName}
 Click-Control 'Remove' $true
 Wait-Check 'Removal dialog' {(Get-Elements | ForEach-Object {$_.Current.Name}) -contains 'Remove folder?'}
 Click-Control 'Cancel'
 Wait-Check 'Cancel retains indexed folder' {(Get-Elements | ForEach-Object {$_.Current.Name}) -contains $folder.FullName}
 Click-Control 'Remove' $true
 Wait-Check 'Removal dialog again' {(Get-Elements | ForEach-Object {$_.Current.Name}) -contains 'Remove folder?'}
 Click-Control 'Remove'
 Wait-Check 'Folder removed from Settings' {(Get-Elements | ForEach-Object {$_.Current.Name}) -notcontains $folder.FullName}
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
