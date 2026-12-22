param([string]$Stage,[version]$Version,[string]$Output)
$ErrorActionPreference='Stop'
$PSNativeCommandUseErrorActionPreference=$true
$tool=Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\*\x64\makeappx.exe" |
    Sort-Object { [version]$_.Directory.Parent.Name } -Descending | Select-Object -First 1
if(!$tool){throw 'Install Windows SDK with MakeAppx'}
$manifest=[xml](Get-Content "$PSScriptRoot/Package.appxmanifest" -Raw)
$manifest.Package.Identity.Version=$Version.ToString(3)+'.0'
$manifest.Save("$Stage/AppxManifest.xml")
# Reindex the merged WinUI resources under the Store package name.
$priTool=Join-Path $tool.DirectoryName 'makepri.exe'
$work=New-Item -ItemType Directory "$Stage-pri"
$inputDir=New-Item -ItemType Directory "$work/input"
Copy-Item "$Stage/Shotbase.pri" $inputDir
& $priTool createconfig /cf "$work/config.xml" /dq en-US /o | Out-Null
# Keep all languages and scales in the main package.
(Get-Content "$work/config.xml" -Raw) -replace '(?s)<packaging>.*?</packaging>','' |
    Set-Content "$work/merge.xml"
& $priTool new /pr $inputDir.FullName /cf "$work/merge.xml" /in $manifest.Package.Identity.Name /of "$Stage/resources.pri" /o | Out-Null
if(!(Test-Path "$Stage/resources.pri")){throw 'Missing WinUI package resources'}
Add-Type -AssemblyName System.Drawing
$source=[Drawing.Image]::FromFile("$Stage/Assets/shotbase.png")
try {
    foreach($size in 44,50,150){
        $icon=[Drawing.Bitmap]::new($source,$size,$size)
        try { $icon.Save("$Stage/Assets/Store$size.png",[Drawing.Imaging.ImageFormat]::Png) }
        finally { $icon.Dispose() }
    }
} finally { $source.Dispose() }
# The C# client uses compiled projections. Leave SDK reference metadata
# in the build directory, outside the runtime package.
$mapping=Join-Path $work 'files.map'
$files=foreach($file in Get-ChildItem -LiteralPath $Stage -File -Recurse){
    $relative=[IO.Path]::GetRelativePath($Stage,$file.FullName)
    if($relative -match '^Microsoft\.[^\\]+\.winmd$'){continue}
    '"{0}" "{1}"' -f $file.FullName,$relative
}
@('[Files]') + $files | Set-Content $mapping -Encoding utf8BOM
& $tool.FullName pack /f $mapping /p $Output /no | Out-Host
if($LASTEXITCODE){throw 'MSIX packaging failed'}
$hash=(Get-FileHash $Output).Hash.ToLowerInvariant()
"$hash  $(Split-Path $Output -Leaf)" | Set-Content "$Output.sha256"
