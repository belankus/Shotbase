# Interactive Windows geometry probe. No screen capture, clipboard or desktop enumeration.
param([switch]$RequireExtended)
$ErrorActionPreference='Stop'
$exe=(Get-Item "$PSScriptRoot\..\engine\target\debug\examples\region.exe").FullName
Add-Type @'
using System;
using System.Runtime.InteropServices;
using System.Collections.Generic;
public static class RegionProbe {
 [StructLayout(LayoutKind.Sequential)] public struct Rect {
   public int L,T,R,B;
   public int[] Pixels(){return new int[]{L,T,R,B};}
 }
 public class Screen { public int[] Bounds; public int Scale; }
 delegate bool MonitorCallback(IntPtr monitor,IntPtr dc,ref Rect rect,IntPtr data);
 [DllImport("user32.dll")] static extern bool EnumDisplayMonitors(IntPtr dc,IntPtr clip,MonitorCallback cb,IntPtr data);
 [DllImport("shcore.dll")] static extern int GetScaleFactorForMonitor(IntPtr m,out int scale);
 [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr c);
 [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h,IntPtr after,int x,int y,int w,int height,int flags);
 [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h,int attr,out Rect r,int bytes);
 [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr h,int flag);
 [DllImport("user32.dll")] static extern IntPtr WindowFromPhysicalPoint(long point);
 public static Screen[] Screens(){
    var all=new List<Screen>();
    var old=SetThreadDpiAwarenessContext((IntPtr)(-4));
    if(old==IntPtr.Zero)throw new Exception("No physical coordinate context");
    try{
      MonitorCallback cb=delegate(IntPtr m,IntPtr dc,ref Rect r,IntPtr data){
        int scale;
        if(GetScaleFactorForMonitor(m,out scale)!=0)scale=0;
        all.Add(new Screen{Bounds=r.Pixels(),Scale=scale});
        return true;
      };
      if(!EnumDisplayMonitors(IntPtr.Zero,IntPtr.Zero,cb,IntPtr.Zero))throw new Exception("Display enumeration failed");
      return all.ToArray();
    } finally {SetThreadDpiAwarenessContext(old);}
 }
 public static void Place(IntPtr h,int x,int y,int w,int height){
    var old=SetThreadDpiAwarenessContext((IntPtr)(-4));
    try{
      if(h==IntPtr.Zero || !SetWindowPos(h,(IntPtr)(-1),x,y,w,height,0x50))throw new Exception("Placement failed");
    } finally {SetThreadDpiAwarenessContext(old);}
 }
 public static int[] Frame(IntPtr h){
    Rect r;
    if(DwmGetWindowAttribute(h,9,out r,16)!=0)throw new Exception("Frame unavailable");
    return r.Pixels();
 }
 public static IntPtr Hit(int x,int y){
    var old=SetThreadDpiAwarenessContext((IntPtr)(-4));
    try{return GetAncestor(WindowFromPhysicalPoint(((long)y<<32)|(uint)x),2);}
    finally{SetThreadDpiAwarenessContext(old);}
 }
}
'@
$screens=[RegionProbe]::Screens()
$bounds=[Collections.Generic.List[object]]::new()
foreach($s in $screens){
    $bounds.Add($s.Bounds)
    "Display [$($s.Bounds -join ',')] scale $($s.Scale)%"
}
if($RequireExtended -and $screens.Length -lt 2){throw 'Two extended displays required'}
$dir=New-Item -ItemType Directory "$PSScriptRoot\.runs\$([guid]::NewGuid())" -Force
$apps=@()
function Place-Window($index,$x,$y,$width=500,$height=340){
    [RegionProbe]::Place($apps[$index].MainWindowHandle,$x,$y,$width,$height)
    Start-Sleep -Milliseconds 350
    # A system-aware form can be resized by Windows during the monitor transition.
    [RegionProbe]::Place($apps[$index].MainWindowHandle,$x,$y,$width,$height)
    Start-Sleep -Milliseconds 250
}
function Test-Region($label,$drag,$top,$expected,$source=''){
    $windows=foreach($i in $top,(1-$top)){
        $p=$apps[$i]
        @{app=$p.ProcessName;rect=[RegionProbe]::Frame($p.MainWindowHandle)}
    }
    $inputData=@{monitors=$bounds;drag=$drag;windows=$windows}|ConvertTo-Json -Depth 6 -Compress
    $output=$inputData | & $exe
    if($LASTEXITCODE){throw 'Geometry probe failed'}
    $result=$output | ConvertFrom-Json
    if($result.kind -ne $expected -or ($source -and $result.app -ne $source)){throw "$label failed $output $inputData"}
    "PASS $label $output"
}
try{
    foreach($name in 'TestDraft','TestCanvas'){
        & "$env:windir\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe "/out:$dir\$name.exe" "$PSScriptRoot\ContextFixture.cs"
        if($LASTEXITCODE){throw 'Compiler failed'}
        $p=Start-Process "$dir\$name.exe" -PassThru -WindowStyle Hidden
        $apps+=$p
        [void]$p.WaitForInputIdle(5000)
        Start-Sleep -Milliseconds 600
        $p.Refresh()
    }
    foreach($s in $screens){
        $x=$s.Bounds[0]+80
        $y=$s.Bounds[1]+100
        Place-Window 0 $x $y
        Place-Window 1 ($x+200) $y
        $drag=@(($x+250),($y+60),($x+430),($y+240))
        foreach($i in 1,0){
            if($i -eq 0){Place-Window 0 $x $y}
            $owner=[RegionProbe]::Hit(($x+300),($y+140))
            if($owner -ne $apps[$i].MainWindowHandle){throw "Unexpected top window ($($apps.MainWindowHandle.IndexOf($owner))) at $x,$y. Frames $([RegionProbe]::Frame($apps[0].MainWindowHandle)) and $([RegionProbe]::Frame($apps[1].MainWindowHandle))"}
            Test-Region "overlap $($s.Scale)% top $i" $drag $i single $apps[$i].ProcessName
        }
        Test-Region 'reverse selection' @(($x+630),($y+230),($x+370),($y+60)) 0 multiple
        Test-Region 'dominant' @(($x+200),($y+60),($x+540),($y+240)) 0 single TestDraft
    }
    if($screens.Length -ge 2){
        $pair=@($screens|Sort-Object {$_.Bounds[0]})
        $a=$pair[0].Bounds
        $b=$pair[1].Bounds
        $y=[Math]::Max($a[1],$b[1])+60
        $x=[Math]::Max($a[0],$b[0])+60
        if($a[2] -eq $b[0] -and ($y+340) -lt [Math]::Min($a[3],$b[3])){
            $edge=$a[2]
            Place-Window 0 ($edge-500) $y
            Place-Window 1 $edge $y
            $drag=@(($edge-200),($y+60),($edge+200),($y+240))
            Test-Region 'extended desktop, two windows' $drag 1 multiple
            Place-Window 0 ($edge-250) $y
            Test-Region 'one window spanning both displays' $drag 0 single TestDraft
        }elseif(($a[3] -eq $b[1] -or $b[3] -eq $a[1]) -and ($x+500) -lt [Math]::Min($a[2],$b[2])){
            $edge=[Math]::Max($a[1],$b[1])
            Place-Window 0 $x ($edge-340)
            Place-Window 1 $x $edge
            $drag=@(($x+60),($edge-120),($x+360),($edge+120))
            Test-Region 'vertical extended desktop' $drag 1 multiple
            Place-Window 0 $x ($edge-170)
            Test-Region 'one window spanning both displays' $drag 0 single TestDraft
        }else{throw 'No shared edge long enough for these test windows'}
    }
}finally{
    foreach($p in $apps){if(!$p.HasExited){$p.Kill();$p.WaitForExit()}}
}
