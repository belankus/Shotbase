# Interactive test. Move the cursor over controlled windows and restore it on exit.
param([string]$BuildFolder="$PSScriptRoot\..\desktop\bin\x64\Debug\*\win-x64",[int]$CanvasOffsetX=0,[int]$CanvasOffsetY=0)
. "$PSScriptRoot\M14.ps1" -BuildFolder $BuildFolder -OrganizerHelpersOnly
Add-Type @'
using System;
using System.Runtime.InteropServices;
public class HybridTest {
 [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after,int x,int y,int w,int height,int flags);
 [DllImport("user32.dll")] public static extern bool GetPhysicalCursorPos(out long xy);
 [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h,int msg,int id,IntPtr next);
 [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr ctx);
 [DllImport("user32.dll")] public static extern int GetSystemMetrics(int index);
 [DllImport("user32.dll")] static extern IntPtr WindowFromPhysicalPoint(long xy);
 [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr h,int flag);
 [DllImport("user32.dll")] static extern bool SetCursorPos(int x,int y);
 [DllImport("user32.dll")] static extern bool GetCursorPos(out long pt);
 public static void PointAt(int x,int y,IntPtr expected){
    var previous=SetThreadDpiAwarenessContext((IntPtr)(-4));
    try{
        if(!SetCursorPos(x,y))throw new Exception("Could not position cursor");
        long phys,logical;
        GetPhysicalCursorPos(out phys);GetCursorPos(out logical);
        if(GetAncestor(WindowFromPhysicalPoint(phys),2)!=expected)
            throw new Exception("Unexpected hit at "+x+","+y+" physical "+(int)phys+","+(phys>>32)+" logical "+(int)logical+","+(logical>>32));
    }finally{SetThreadDpiAwarenessContext(previous);}
 }
 public static void Restore(long xy){
    var previous=SetThreadDpiAwarenessContext((IntPtr)(-4));
    try{SetCursorPos((int)xy,(int)(xy>>32));}
    finally{SetThreadDpiAwarenessContext(previous);}
 }
}
'@
$apps=@()
$dir=$env:SHOTBASE_HOME
$env:SHOTBASE_FIXTURE_ROOT=$dir
$xy=0L
if(![HybridTest]::GetPhysicalCursorPos([ref]$xy)){throw 'Cursor unavailable'}
function Select-TestWindow($index){
    $current=[HybridTest]::GetForegroundWindow()
    $target=$apps[$index].MainWindowHandle
    if($current -notin $apps.MainWindowHandle){throw 'Focus left the test windows'}
    if($current -ne $target){[void][HybridTest]::PostMessage($current,0x8001,0,$target)}
    Start-Sleep -Milliseconds 400
    if([HybridTest]::GetForegroundWindow() -ne $target){throw 'Focus change failed'}
}
function Test-Capture($name,$x,$width,$height,$expected,$reason,$y=220){
    Select-TestWindow 0
    $target=if($name -in 'passive','full','excluded'){1}else{0}
    [HybridTest]::PointAt($x,$y,$apps[$target].MainWindowHandle)
    Start-Sleep -Milliseconds 1050
    Select-TestWindow 2
    # Synthetic PNG dimensions, no desktop pixels or clipboard access.
    $bitmap=[Drawing.Bitmap]::new($width,$height)
    try{$bitmap.Save("$inbox\$name.png",[Drawing.Imaging.ImageFormat]::Png)}finally{$bitmap.Dispose()}
    Wait-Check "Indexed $name" {(Invoke-Library).items | Where-Object name -eq "$name.png"}
    $item=(Invoke-Library).items | Where-Object name -eq "$name.png"
    if($item.app -ne $expected -or $item.appReason -ne $reason){throw "$name got $($item.app) $($item.appReason)"}
    "PASS $name $expected $reason"
}
try{
    $names='TestDraft','TestCanvas','TestOverlay'
    foreach($name in $names){
        & "$env:windir\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe "/out:$dir\$name.exe" "$PSScriptRoot\ContextFixture.cs"
        if($LASTEXITCODE){throw 'Compiler failed'}
    }
    Copy-Item "$PSScriptRoot\fixtures\Alpine.png" "$inbox\import.png"
    Start-Gallery '1 screenshot'
    Find-Tray
    Close-Gallery
    $prior=[HybridTest]::SetThreadDpiAwarenessContext(-4)
    try{
        $w=[HybridTest]::GetSystemMetrics(0)
        $h=[HybridTest]::GetSystemMetrics(1)
        foreach($name in $names){
            $p=Start-Process "$dir\$name.exe" -PassThru -WindowStyle Hidden
            $apps+=$p
            [void]$p.WaitForInputIdle(5000)
            Start-Sleep -Milliseconds 550
            $p.Refresh()
            $x=@(80,340,100)[$apps.Count-1]
            if(![HybridTest]::SetWindowPos($p.MainWindowHandle,0,$x,100,400,300,0)){throw 'Layout failed'}
        }
    }finally{[void][HybridTest]::SetThreadDpiAwarenessContext($prior)}
    [void](New-Object -ComObject WScript.Shell).AppActivate($apps[1].Id)
    Start-Sleep -Milliseconds 450
    Select-TestWindow 1
    $null=Invoke-Library context.configure @{enabled=$true;excludedApps=''}
    Test-Capture 'overlap' 400 180 120 TestDraft agreement
    # Place the canvas above the overlay, then bring Draft back to foreground.
    Select-TestWindow 1
    if($CanvasOffsetX -or $CanvasOffsetY){
        $prior=[HybridTest]::SetThreadDpiAwarenessContext(-4)
        try{
            foreach($step in 1,2){
                if(![HybridTest]::SetWindowPos($apps[1].MainWindowHandle,0,(340+$CanvasOffsetX),(100+$CanvasOffsetY),400,300,0x14)){throw 'Secondary placement failed'}
                Start-Sleep -Milliseconds 350
            }
        }finally{[void][HybridTest]::SetThreadDpiAwarenessContext($prior)}
    }
    Test-Capture 'passive' (620+$CanvasOffsetX) 200 100 TestCanvas pointer (220+$CanvasOffsetY)
    Test-Capture 'oversize' 200 455 330 TestDraft agreement
    Test-Capture 'full' (620+$CanvasOffsetX) $w $h TestDraft screen (220+$CanvasOffsetY)
    $null=Invoke-Library context.configure @{enabled=$true;excludedApps='TestCanvas.exe'}
    Test-Capture 'excluded' (620+$CanvasOffsetX) 200 100 $null blocked (220+$CanvasOffsetY)
    $null=Invoke-Library context.configure @{enabled=$false;excludedApps=''}
    foreach($app in $apps){$app.Kill();$app.WaitForExit()}
    Stop-TestAgent
    $script:ui=Start-Process $exe -PassThru -WindowStyle Hidden
    Start-Sleep -Milliseconds 900
    $ui.Refresh()
    [void][TrayTest]::ShowWindow($ui.MainWindowHandle,5)
    Check-Status '6 screenshots'
    Find-Tray
    $shot=(Invoke-Library).items | Where-Object name -eq 'passive.png'
    if($shot.appReason -ne 'pointer' -or $shot.appSource -ne 'estimated'){throw 'Evidence lost on restart'}
    foreach($entry in (Invoke-Library).items){
        $image=[Drawing.Image]::FromFile($entry.path)
        $thumb=[Drawing.Image]::FromFile("$dir\cache\$($entry.thumbnail)")
        try{
            $scale=480/[Math]::Max($image.Width,$image.Height)
            if([Math]::Abs($image.Width*$scale-$thumb.Width) -gt 1 -or [Math]::Abs($image.Height*$scale-$thumb.Height) -gt 1){throw "Aspect ratio lost for $($entry.name)"}
        }finally{$image.Dispose();$thumb.Dispose()}
    }
    'PASS variable thumbnail sizes and persisted attribution'
    Set-Text 'Search filenames' 'passive'
    Check-Only 'passive.png'
    Open-Image 'passive.png'
    Wait-Check 'Inspector explains pointer confidence' {Get-Elements | Where-Object {$_.Current.Name -like 'TestCanvas · Estimated*Low confidence*'}}
}finally{
    foreach($app in $apps){if(!$app.HasExited){$app.Kill()}}
    [HybridTest]::Restore($xy)
    try{Close-Gallery}finally{Stop-TestAgent}
}
