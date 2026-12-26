param([string]$BuildFolder="$PSScriptRoot\..\desktop\bin\x64\Debug\*\win-x64",[switch]$TrayHelpersOnly)
. "$PSScriptRoot\M0.ps1" -BuildFolder $BuildFolder -HelpersOnly
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class TrayTest {
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(string cls,string title);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern int RegisterWindowMessage(string name);
 [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr window, int command);
 [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr window);
 [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr window,out int pid);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr parent,IntPtr after,string cls,string name);
 [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h,int msg,int w,int l);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetMenuString(IntPtr menu,int index,System.Text.StringBuilder text,int size,int flags);
 [DllImport("user32.dll")] static extern int GetMenuDefaultItem(IntPtr menu,uint byPosition,uint flags);
 [DllImport("user32.dll")] static extern int GetMenuItemCount(IntPtr menu);
 public static string Menu(int agentPid){
    IntPtr h=IntPtr.Zero;
    while ((h=FindWindowEx(IntPtr.Zero,h,"#32768",null))!=IntPtr.Zero){
        int pid; GetWindowThreadProcessId(h,out pid);
        if(pid!=agentPid) continue;
        var menu=SendMessage(h,0x1e1,0,0);
        if(GetMenuDefaultItem(menu,1,0)!=0) return "";
        var items=new string[GetMenuItemCount(menu)];
        for(int i=0;i<items.Length;i++){
            var text=new System.Text.StringBuilder(128);
            GetMenuString(menu,i,text,128,0x400);
            items[i]=text.ToString();
        }
        return string.Join("|",items);
    }
    return "";
 }
 [DllImport("shell32.dll",EntryPoint="Shell_NotifyIconW")] static extern bool Notify(int op, byte[] data);
 public static bool Icon(IntPtr hwnd,int op){
    // NOTIFYICONDATAW x64, no flags: NIM_MODIFY probes existence without changing the icon.
    var data=new byte[976];
    BitConverter.GetBytes(data.Length).CopyTo(data,0);
    BitConverter.GetBytes(hwnd.ToInt64()).CopyTo(data,8);
    BitConverter.GetBytes(1).CopyTo(data,16);
    return Notify(op,data);
 }
}
'@
function Wait-Check($label,[scriptblock]$check){
 for($i=0;$i -lt 60;$i++){
  if((& $check)){"PASS $label";return}
  Start-Sleep -Milliseconds 200
 }
 throw "Failed: $label"
}
function Send-Tray($msg,$w,$l){
 if(![TestWindow]::PostMessage($tray,$msg,$w,$l)){throw "Cannot post $msg"}
}
function Invoke-Tray($id){Send-Tray 273 $id 0}
function Find-Tray{
 $script:agent=Get-TestAgent
 $script:key=($agent.CommandLine.Replace(' --tray','') -split ' ')[-1]
 $script:tray=[TrayTest]::FindWindow('Shotbase.Tray',$key)
 if(!$key.EndsWith($hash) -or $tray -eq [IntPtr]::Zero){throw 'Missing test tray'}
}
function Wait-Reopen {
 Wait-Check 'Tray launches UI' {
  $script:child=Get-CimInstance Win32_Process -Filter "Name='Shotbase.exe' AND ParentProcessId=$($agent.ProcessId)"
  $null -ne $child
 }
 $script:ui=Get-Process -Id $child.ProcessId
}
if($TrayHelpersOnly){return}
try {
 Copy-Item "$PSScriptRoot\fixtures\Alpine.png" $inbox
 Start-Gallery '1 screenshot'
 Find-Tray
 Wait-Check 'Shell icon exists' { [TrayTest]::Icon($tray,1) }
 Send-Tray 32769 1 517 # WM_RBUTTONUP
 try {
  Wait-Check 'Context menu and monitoring status' {
   [TrayTest]::Menu($agent.ProcessId).Replace('|Quick Search|','|') -eq 'Open Shotbase|Open Screenshot Folder||Active|Pause Monitoring|Rescan Library||Settings|Quit Shotbase'
  }
 } finally { Send-Tray 31 0 0 } # WM_CANCELMODE
 $other=Start-Process $exe -PassThru
 if(!$other.WaitForExit(8000) -or $ui.HasExited){throw 'Duplicate UI'}
 'PASS second launch exits'
 $agentExe=Join-Path (Split-Path $exe) 'shotbase-agent.exe'
 $other=Start-Process $agentExe -WorkingDirectory $env:SHOTBASE_HOME -ArgumentList $key -WindowStyle Hidden -PassThru
 if(!$other.WaitForExit(5000) -or $other.ExitCode -eq 0){throw 'Duplicate agent'}
 'PASS second agent rejected'
 [void][TrayTest]::ShowWindow($ui.MainWindowHandle,6)
 Send-Tray 32769 1 515 # WM_APP+1, WM_LBUTTONDBLCLK
 Wait-Check 'Double click restores existing window' { ![TrayTest]::IsIconic($ui.MainWindowHandle) }
 Invoke-Tray 4
 Wait-Check 'Settings panel' { (Get-Elements | ForEach-Object {$_.Current.Name}) -like 'Closing the gallery*' }
 Close-Gallery
 if(!(Get-TestAgent)){throw 'Closing UI killed agent'}
 $shell=New-Object -ComObject Shell.Application
 Invoke-Tray 2
 Wait-Check 'Open Screenshot Folder targets the test inbox' {
  $script:folderWindow=$shell.Windows() | Where-Object { $_.Document.Folder.Self.Path -eq $inbox.FullName } | Select-Object -First 1
  $null -ne $folderWindow
 }
 if($folderWindow.Document.Folder.Self.Path -eq $inbox.FullName){$folderWindow.Quit()}
 Copy-Item "$PSScriptRoot\fixtures\Dusk.jpg" $inbox
 Invoke-Tray 3
 Wait-Check 'Background rescan' { @(Get-ChildItem "$env:SHOTBASE_HOME\cache\*.png").Count -eq 2 }
 Send-Tray 32769 1 515
 Wait-Reopen
 Assert-Gallery '2 screenshots'
 Copy-Item "$PSScriptRoot\fixtures\Mint.jpeg" $inbox
 Invoke-Tray 3
 Assert-Gallery '3 screenshots'
 if(![TrayTest]::Icon($tray,2) -or [TrayTest]::Icon($tray,1)){throw 'Test icon removal failed'}
 Send-Tray ([TrayTest]::RegisterWindowMessage('TaskbarCreated')) 0 0
 Wait-Check 'Explorer notification restores removed icon' {[TrayTest]::Icon($tray,1)}
 Stop-TestAgent
 Wait-Check 'Reconnect offered' { (Get-Elements | ForEach-Object {$_.Current.Name}) -contains 'Reconnect' }
 $button=Get-Elements | Where-Object {$_.Current.Name -eq 'Reconnect'} | Select-Object -First 1
 $button.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
 Assert-Gallery '3 screenshots'
 Find-Tray
 Close-Gallery
 Invoke-Tray 1
 Wait-Reopen
 Assert-Gallery '3 screenshots'
 Invoke-Tray 5
 Wait-Check 'Quit closes both processes' { $ui.HasExited -and !(Get-TestAgent) }
 Start-Gallery '3 screenshots'
 Find-Tray
 Close-Gallery
 Invoke-Tray 4
 Wait-Reopen
 Wait-Check 'Settings opens from tray without previous UI' { (Get-Elements | ForEach-Object {$_.Current.Name}) -like 'Closing the gallery*' }
 Close-Gallery
 Invoke-Tray 5
 Wait-Check 'Quit with no UI' { !(Get-TestAgent) }
} finally {
 try { Close-Gallery } finally { Stop-TestAgent }
}
