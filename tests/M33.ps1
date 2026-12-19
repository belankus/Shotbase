# Visual regression on an interactive Windows desktop. Captures only this test process.
param([string]$BuildFolder="$PSScriptRoot\..\desktop\bin\x64\Debug\*\win-x64",
      [switch]$Record,[switch]$RecordCatalog,[switch]$RecordFolders,[switch]$DesktopOnly,[switch]$CompactOnly)
. "$PSScriptRoot\M14.ps1" -BuildFolder $BuildFolder -OrganizerHelpersOnly
$baseline=Join-Path $PSScriptRoot 'visual\M33'
$actual=Join-Path $env:SHOTBASE_HOME 'renders'
New-Item $actual -ItemType Directory | Out-Null
if($Record -or $RecordCatalog -or $RecordFolders){New-Item $baseline -ItemType Directory -Force | Out-Null}
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class GalleryRender {
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr window,IntPtr dc,uint flags);
    [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr window,out Rect rect);
    [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [StructLayout(LayoutKind.Sequential)]public struct Rect { public int x,y,width,height; }
    // Confirm that the expanded tree, including its nested rows, is actually in the captured area.
    public static int FolderRows(int[] pixels,int width){
        int last=-10,rows=0;
        for(int i=0;i<pixels.Length;i++){
            int c=pixels[i];
            if(((c>>16)&255)<185 || ((c>>8)&255)<120 || ((c>>8)&255)>195 || (c&255)>75)continue;
            if(i/width-last>6)rows++;
            last=i/width;
        }
        return rows;
    }
    public static double[] Difference(int[] a,int[] b,int width){
        if(a.Length!=b.Length)throw new Exception("Wrong image size");
        int changed=0,peak=0,columns=(width+191)/192;
        var blocks=new int[columns*((a.Length/width+191)/192)];
        for(int i=0;i<a.Length;i++){
            int x=a[i], y=b[i];
            if(Math.Abs((x&255)-(y&255))<=32 && Math.Abs(((x>>8)&255)-((y>>8)&255))<=32 &&
               Math.Abs(((x>>16)&255)-((y>>16)&255))<=32)continue;
            changed++;
            int index=(i/width/192)*columns+(i%width)/192;
            peak=Math.Max(peak,++blocks[index]);
        }
        return new[]{100.0*changed/a.Length,100.0*peak/(192*192)};
    }
}
'@
function Get-Pixels($image) {
    $area=[Drawing.Rectangle]::new(0,0,$image.Width,$image.Height)
    $bits=$image.LockBits($area,[Drawing.Imaging.ImageLockMode]::ReadOnly,[Drawing.Imaging.PixelFormat]::Format32bppRgb)
    try{
        $pixels=[int[]]::new($image.Width*$image.Height)
        [Runtime.InteropServices.Marshal]::Copy($bits.Scan0,$pixels,0,$pixels.Length)
        return ,$pixels
    }finally{$image.UnlockBits($bits)}
}
function Test-Match($diff){$diff[0] -le 1.0 -and $diff[1] -le 8.0}
function Save-View($name) {
    Start-Sleep -Milliseconds 950
    $ui.Refresh()
    $handle=$ui.MainWindowHandle
    if(!$handle -or $ui.HasExited){throw 'No fixture window'}
    $ctx=[GalleryRender]::SetThreadDpiAwarenessContext([IntPtr](-1))
    try{
        $rect=New-Object GalleryRender+Rect
        if(![GalleryRender]::GetClientRect($handle,[ref]$rect)){throw 'No client size'}
        if($rect.width -ne $w -or $rect.height -ne $h){throw "Unexpected size $($rect.width)x$($rect.height), expected $w x $h"}
        $bmp=[Drawing.Bitmap]::new($w,$h,[Drawing.Imaging.PixelFormat]::Format32bppRgb)
        $g=[Drawing.Graphics]::FromImage($bmp)
        $dc=$g.GetHdc()
        try{if(![GalleryRender]::PrintWindow($handle,$dc,3)){throw 'Window capture failed'}}
        finally{$g.ReleaseHdc($dc);$g.Dispose()}
    }finally{[void][GalleryRender]::SetThreadDpiAwarenessContext($ctx)}
    $file="$theme-$scale-$name.png"
    try{
        $bmp.Save("$actual\$file",[Drawing.Imaging.ImageFormat]::Png)
        $pixels=Get-Pixels $bmp
        if($name -eq 'folders' -and [GalleryRender]::FolderRows($pixels,$w) -lt 4){
            throw "Expected at least four visible folder icons in $file"
        }
        $sample=for($i=0;$i -lt $pixels.Length;$i+=177){$pixels[$i]}
        if(@($sample | Sort-Object -Unique).Count -lt 25){throw "Blank capture $file"}
        if($Record -or ($RecordFolders -and $name -in "settings","folders") -or ($RecordCatalog -and $file -match '-(preview|settings)\.png$')){
            Copy-Item "$actual\$file" "$baseline\$file"
            "Recorded $file"
        }else{
            $original=[Drawing.Bitmap]::new("$baseline\$file")
            try{
                if($original.Width -ne $w -or $original.Height -ne $h){throw "Baseline dimensions changed $file"}
                $diff=[GalleryRender]::Difference((Get-Pixels $original),$pixels,$w)
                $summary='{0}: {1:N3}% changed, peak {2:N2}%' -f $file,$diff[0],$diff[1]
                if(!(Test-Match $diff)){throw "Visual regression $summary"}
                "PASS $summary"
            }finally{$original.Dispose()}
        }
    }finally{$bmp.Dispose()}
}
$a=[int[]]::new(384*384)
$b=$a.Clone()
foreach($row in 0..79){[Array]::Fill[int]($b,0xffffff,($row*384),80)}
if(Test-Match ([GalleryRender]::Difference($a,$b,384))){throw 'Missed visual change'}
'PASS negative control detects 80x80 patch'
"Renders $actual"
$env:SHOTBASE_VISUAL='1'
$env:SHOTBASE_TEST_ZONE='UTC'
$env:SHOTBASE_TEST_NOW='2026-01-22T17:00:00Z'
$labels='Microsoft Edge','VS Code','Figma','Notion','Spotify','File Explorer'
try {
    foreach($dir in 'Design','Work\Private','Work\Projects','Reference'){
        New-Item "$inbox\$dir" -ItemType Directory | Out-Null
    }
    foreach($n in 0..11){
        $src=@('Lagoon','Alpine','Orchid')[$n%3]
        $file=Copy-Item "$PSScriptRoot\fixtures\$src.png" "$inbox\Visual-$n.png" -PassThru
        $time=[datetime]::new(2026,1,22,15,0,0,[DateTimeKind]::Utc).AddDays(-[math]::Floor($n/6)).AddMinutes(-5*$n)
        $file.CreationTimeUtc=$time
        $file.LastWriteTimeUtc=$time
    }
    $cases=if($DesktopOnly){'Light-100'}elseif($CompactOnly){'Light-125','Dark-200'}else{'Light-100','Dark-100','Light-125','Dark-200'}
    foreach($case in $cases){
        $theme,$scale=$case.Split('-')
        $env:SHOTBASE_TEST_THEME=$theme
        if($scale -eq '100'){$w=1536;$h=1024;$env:SHOTBASE_TEST_SCALE=''}
        else{$w=680;$h=920;$env:SHOTBASE_TEST_SCALE=$scale}
        Start-Gallery '12 screenshots'
        if(!$seeded){
            Find-Tray
            foreach($item in (Invoke-Library).items){
                $index=[int]($item.name -replace '\D','')
                $null=Invoke-Library shots.app @{shotId=$item.id;app=$labels[$index%6]}
            }
            foreach($album in 'Work','Inspiration','Personal'){$null=Invoke-Library collections.create @{name=$album}}
            $null=Invoke-Library exclusions.add @{path="$inbox\Work\Private"}
            $seeded=$true
        }
        Wait-Check 'Fixture sources' { Find-Control Text 'Microsoft Edge' }
        if(@(Get-Elements | Where-Object {$_.Current.AutomationId -eq 'Brand'}).Count -ne 1){throw 'Expected one brand'}
        $first=Find-Control ListItem 'Visual-0.png'
        $first.SetFocus()
        Wait-Check 'Quick actions ready' {Find-Control Button More}
        if($scale -eq '100'){
            $top=$first.Current.BoundingRectangle.Top
            foreach($i in 1,2){
                if((Find-Control ListItem "Visual-$i.png").Current.BoundingRectangle.Top -ne $top){throw 'Expected three columns'}
            }
            if((Find-Control ListItem 'Visual-3.png').Current.BoundingRectangle.Top -le $top){throw 'Expected row two'}
        }
        Save-View gallery
        Open-Image 'Visual-0.png'
        Save-View preview
        Click-Button Back
        if($scale -ne '100'){Click-Button 'Toggle sidebar'}
        Click-Button Settings
        Wait-Check 'Settings visible' {Find-Control Button 'Back to gallery'}
        Save-View settings
        Click-Button 'Folder actions for Inbox'
        $expand=Find-Control MenuItem 'Expand all'
        $expand.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
        Wait-Check 'Nested folder visible' {Find-Control CheckBox 'Monitor Private'}
        $privateNode=Find-Control CheckBox 'Monitor Private'
        if($scale -ne '100'){
            $viewport=Get-Elements | Where-Object {$_.Current.AutomationId -eq 'SettingsScroll'} | Select-Object -First 1
            $scroller=$viewport.GetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern)
            $percent=if($scale -eq '200'){32}else{28}
            $scroller.SetScrollPercent(-1,$percent)
            Start-Sleep -Milliseconds 650
            if([Math]::Abs($scroller.Current.VerticalScrollPercent-$percent) -gt 1){throw 'Settings scroll did not settle'}
        }
        Save-View folders
        Close-Gallery
    }
}finally{try{Close-Gallery}finally{Stop-TestAgent}}
