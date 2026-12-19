# Rebuild both multi-resolution Windows icons from the original Shotbase geometry.
# Run with pwsh -STA -File assets/BuildTray.ps1
using namespace System.Windows
using namespace System.Windows.Media
using namespace System.Windows.Media.Imaging
using namespace System.IO
$ErrorActionPreference='Stop'
Add-Type -AssemblyName PresentationCore,WindowsBase
$logo=[xml](Get-Content "$PSScriptRoot/shotbase.svg" -Raw)
function Paint([string]$hex) { [SolidColorBrush]::new([ColorConverter]::ConvertFromString($hex)) }
function Draw-Tray([int]$size,[bool]$paused) {
    $visual=[DrawingVisual]::new()
    $dc=$visual.RenderOpen()
    $dc.PushTransform([ScaleTransform]::new($size/320.0,$size/320.0))
    $dc.PushTransform([TranslateTransform]::new(-33,0))
    foreach($path in $logo.svg.path){
        $id=$path.fill.Substring(5).TrimEnd(')')
        $gradient=$logo.svg.defs.linearGradient | Where-Object id -eq $id
        $brush=[LinearGradientBrush]::new()
        $brush.StartPoint=[Point]::new($gradient.x1,$gradient.y1)
        $brush.EndPoint=[Point]::new($gradient.x2,$gradient.y2)
        foreach($stop in $gradient.stop){
            $color=if(!$paused){$stop.'stop-color'}elseif($id -eq 'fold'){'#505E72'}else{'#939EAF'}
            $brush.GradientStops.Add([GradientStop]::new([ColorConverter]::ConvertFromString($color),$stop.offset))
        }
        $dc.DrawGeometry($brush,$null,[Geometry]::Parse($path.d))
    }
    $dc.Pop()
    # A light keyline keeps the status glyph distinct from the fold and the taskbar.
    $fill=if($paused){'#69778A'}else{'#069B52'}
    $dc.DrawEllipse((Paint $fill),[Pen]::new((Paint '#F4FAFF'),13),[Point]::new(228,226),82,82)
    if($paused){
        foreach($x in 191,239){$dc.DrawRoundedRectangle((Paint '#FFFFFF'),$null,[Rect]::new($x,190,26,72),5,5)}
    }else{
        $pen=[Pen]::new((Paint '#FFFFFF'),23)
        $pen.LineJoin=$pen.StartLineCap=$pen.EndLineCap='Round'
        $dc.DrawGeometry($null,$pen,[Geometry]::Parse('M185 225 L215 254 L269 198'))
    }
    $dc.Pop()
    $dc.Close()
    $bitmap=[RenderTargetBitmap]::new($size,$size,96,96,[PixelFormats]::Pbgra32)
    $bitmap.Render($visual)
    $encoder=[PngBitmapEncoder]::new()
    $encoder.Frames.Add([BitmapFrame]::Create($bitmap))
    $stream=[MemoryStream]::new()
    try{$encoder.Save($stream);return ,$stream.ToArray()}finally{$stream.Dispose()}
}
$sizes=16,20,24,28,32,40,48,64,96,128
foreach($state in 'active','paused'){
    $images=foreach($size in $sizes){Draw-Tray $size ($state -eq 'paused')}
    $bytes=[MemoryStream]::new()
    $writer=[BinaryWriter]::new($bytes)
    try{
        $writer.Write([uint16]0)
        $writer.Write([uint16]1)
        $writer.Write([uint16]$sizes.Count)
        $offset=6+16*$sizes.Count
        for($i=0;$i -lt $sizes.Count;$i++){
            $writer.Write([byte[]]@($sizes[$i],$sizes[$i],0,0))
            $writer.Write([uint16]1)
            $writer.Write([uint16]32)
            $writer.Write([int]$images[$i].Length)
            $writer.Write([int]$offset)
            $offset+=$images[$i].Length
        }
        foreach($image in $images){$writer.Write([byte[]]$image)}
        [File]::WriteAllBytes("$PSScriptRoot/tray-$state.ico",$bytes.ToArray())
    }finally{$writer.Dispose();$bytes.Dispose()}
}
