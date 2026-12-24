param([Parameter(Mandatory)][string]$Destination,[string]$Instrument)
$ErrorActionPreference='Stop'
$vswhere=Join-Path "${env:ProgramFiles(x86)}" 'Microsoft Visual Studio\Installer\vswhere.exe'
$vs=& $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if(!$vs){throw 'Visual Studio x64 C++ tools and Windows SDK 26100 or later required'}
$vars=Join-Path $vs 'VC\Auxiliary\Build\vcvars64.bat'
$source=Join-Path $PSScriptRoot '..\desktop\Capture\Capture.cpp'
$object=Join-Path $env:TEMP "shotbase-$([guid]::NewGuid()).obj"
$define=if($Instrument -eq 'true'){'/DCAPTURE_TEST'}else{''}
try {
    & cmd.exe /d /c "call `"$vars`" && cl /nologo /utf-8 /std:c++20 /EHsc /O2 /MT /DUNICODE $define `"$source`" /Fo:`"$object`" /Fe:`"$Destination`" /link /MANIFEST:EMBED /SUBSYSTEM:WINDOWS"
    if($LASTEXITCODE){throw 'Capture compilation failed'}
} finally {
    if(Test-Path -LiteralPath $object){Remove-Item -LiteralPath $object}
}
