# Launch the complete desktop test build with an isolated gallery.
param([string]$BuildFolder="$PSScriptRoot\.runs\shotbase-040-ocr")
$ErrorActionPreference='Stop'
$exe=(Resolve-Path "$BuildFolder\Shotbase.exe").Path
$profilePath=Join-Path $PSScriptRoot '.runs\ocr-gallery'
New-Item -ItemType Directory -Path "$profilePath\Inbox" -Force | Out-Null
$sample=Join-Path $profilePath 'Inbox\OCR Sample.png'
if(!(Test-Path $sample)){
    Add-Type -AssemblyName System.Drawing
    $bmp=[Drawing.Bitmap]::new(1280,720)
    $graphics=[Drawing.Graphics]::FromImage($bmp)
    $font=[Drawing.Font]::new('Segoe UI',32)
    try{
        $graphics.Clear([Drawing.Color]::White)
        $graphics.DrawString("Search screenshots"+[Environment]::NewLine+"Project notes",$font,[Drawing.Brushes]::Black,50,50)
        $bmp.Save($sample,[Drawing.Imaging.ImageFormat]::Png)
    }finally{$font.Dispose();$graphics.Dispose();$bmp.Dispose()}
}
$start=[Diagnostics.ProcessStartInfo]::new($exe)
$start.UseShellExecute=$false
$start.WorkingDirectory=Split-Path $exe
$start.EnvironmentVariables['SHOTBASE_HOME']=$profilePath
$python=Join-Path $PSScriptRoot '..\artifacts\ocr-env\Scripts\python.exe'
if(Test-Path $python){$start.EnvironmentVariables['SHOTBASE_ENHANCED_PYTHON']=(Resolve-Path $python).Path}
[void][Diagnostics.Process]::Start($start)
