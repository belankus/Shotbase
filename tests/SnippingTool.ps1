# Interactive opt-in test. Windows may overwrite the clipboard and autosave a test PNG.
param([string]$BuildFolder="$PSScriptRoot\..\desktop\bin\x64\Debug\*\win-x64",[switch]$AllowCapture)
if(!$AllowCapture){throw 'Pass -AllowCapture on an idle desktop with Snipping Tool in rectangle mode and autosave enabled.'}
. "$PSScriptRoot\M12.ps1" -BuildFolder $BuildFolder -LibraryHelpersOnly
Add-Type @'
using System;
using System.Runtime.InteropServices;
public class SnipInput {
 [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")] public static extern IntPtr WindowFromPhysicalPoint(long pt);
 [DllImport("user32.dll")] static extern void keybd_event(byte key,byte scan,uint flags,UIntPtr extra);
 [DllImport("user32.dll")] static extern void mouse_event(uint flags,int dx,int dy,uint data,UIntPtr extra);
 [DllImport("user32.dll")] static extern bool SetPhysicalCursorPos(int x,int y);
 [DllImport("user32.dll")] static extern int GetSystemMetrics(int index);
 [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
 [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr h,uint flag);
 public static System.Threading.Tasks.Task<System.IO.WaitForChangedResult> Watch(System.IO.FileSystemWatcher fs){
   return System.Threading.Tasks.Task.Run(()=>fs.WaitForChanged(System.IO.WatcherChangeTypes.Created|System.IO.WatcherChangeTypes.Renamed,6500));
 }
 public static int X,Y;
 public static void Check(IntPtr h){
   var old=SetThreadDpiAwarenessContext((IntPtr)(-4));
   try {
     X=GetSystemMetrics(0)/2; Y=GetSystemMetrics(1)/2;
     for(int x=X-260;x<=X+260;x+=20)
       for(int y=Y-130;y<=Y+130;y+=20)
         if(GetAncestor(WindowFromPhysicalPoint(((long)y<<32)|(uint)x),2)!=h)throw new Exception("Test area obscured");
   }finally{SetThreadDpiAwarenessContext(old);}
 }
 public static void Key(byte code,bool up){keybd_event(code,0,up?2u:0u,UIntPtr.Zero);}
 public static void Select(){
   SetPhysicalCursorPos(X-240,Y-105);
   System.Threading.Thread.Sleep(120);
   mouse_event(2,0,0,0,UIntPtr.Zero);
   try{
     for(int i=1;i<=30;i++){SetPhysicalCursorPos(X-240+16*i,Y-105+7*i);System.Threading.Thread.Sleep(15);}
   }finally{mouse_event(4,0,0,0,UIntPtr.Zero);}
 }
}
'@
function Test-Overlay {
    $owner=0
    [void][TrayTest]::GetWindowThreadProcessId([SnipInput]::GetForegroundWindow(),[ref]$owner)
    $owner -and (Get-Process -Id $owner -ErrorAction SilentlyContinue).ProcessName -in 'ScreenClippingHost','SnippingTool','ScreenSketch'
}
$dir=$env:SHOTBASE_HOME
$env:SHOTBASE_FIXTURE_ROOT=$dir
$folder=(New-Object -ComObject Shell.Application).Namespace('shell:Screenshots').Self.Path
if(!$folder -or !(Test-Path $folder)){throw 'Missing Screenshots folder'}
try{
    & "$env:windir\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe "/out:$dir\SnipFixture.exe" "$PSScriptRoot\ContextFixture.cs"
    if($LASTEXITCODE){throw 'Compiler failed'}
    Copy-Item "$PSScriptRoot\fixtures\Alpine.png" "$inbox\import.png"
    Start-Gallery '1 screenshot'
    Find-Tray
    Close-Gallery
    $app=Start-Process "$dir\SnipFixture.exe" -PassThru -WindowStyle Hidden
    [void]$app.WaitForInputIdle(5000)
    Start-Sleep -Milliseconds 700
    [void](New-Object -ComObject WScript.Shell).AppActivate($app.Id)
    $null=Invoke-Library context.configure @{enabled=$true;excludedApps=''}
    Start-Sleep -Milliseconds 1500
    $app.Refresh()
    if([SnipInput]::GetForegroundWindow() -ne $app.MainWindowHandle){throw 'Fixture lacks focus'}
    [SnipInput]::Check($app.MainWindowHandle)
    $watch=[IO.FileSystemWatcher]::new($folder,'*.png')
    $watch.EnableRaisingEvents=$true
    try{
        foreach($k in 91,16,83){[SnipInput]::Key($k,$false)}
        Start-Sleep -Milliseconds 120
    }finally{foreach($k in 83,16,91){[SnipInput]::Key($k,$true)}}
    Wait-Check 'Windows capture overlay' {Test-Overlay}
    Start-Sleep -Milliseconds 5700
    if(!(Test-Overlay)){throw 'Overlay lost focus'}
    $pending=[SnipInput]::Watch($watch)
    [SnipInput]::Select()
    $event=$pending.GetAwaiter().GetResult()
    if($event.TimedOut){throw 'No new Windows autosave detected'}
    $file=Join-Path $folder $event.Name
    Start-Sleep -Milliseconds 200
    $image=[Drawing.Bitmap]::new($file)
    try {
        if([Math]::Abs($image.Width-480) -gt 3 -or [Math]::Abs($image.Height-210) -gt 3){throw 'Unexpected snip dimensions'}
        # Only the verified fixture goes into the test library. Do not index the personal folder.
        Copy-Item -LiteralPath $file -Destination "$inbox\snip.png"
    } finally {$image.Dispose()}
    Wait-Check 'Windows PNG indexed' {(Invoke-Library).items.Count -eq 2}
    $shot=(Invoke-Library).items | Where-Object name -eq 'snip.png'
    if($shot.appSource -ne 'estimated' -or $shot.app -ne 'SnipFixture'){throw "Attribution failed $($shot.appReason)"}
    'PASS Win+Shift+S, delayed rectangle, Windows autosave copied into isolated inbox, Estimated SnipFixture'
} finally {
    if($watch){$watch.Dispose()}
    if($app -and !$app.HasExited){
        if(Test-Overlay){[SnipInput]::Key(27,$false);[SnipInput]::Key(27,$true)}
        $app.Kill()
    }
    try{Close-Gallery}finally{Stop-TestAgent}
}
