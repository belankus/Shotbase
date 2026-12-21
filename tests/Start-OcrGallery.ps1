# Use the experimental agent only with the dedicated OCR profile.
$ErrorActionPreference='Stop'
$exe=(Resolve-Path "$PSScriptRoot\..\artifacts\M46\Shotbase.exe").Path
$profilePath=Join-Path $PSScriptRoot '.runs\ocr-gallery'
New-Item -ItemType Directory -Path "$profilePath\Inbox" -Force | Out-Null
$start=[Diagnostics.ProcessStartInfo]::new($exe)
$start.UseShellExecute=$false
$start.WorkingDirectory=Split-Path $exe
$start.EnvironmentVariables['SHOTBASE_HOME']=$profilePath
$python=Join-Path $PSScriptRoot '..\artifacts\ocr-env\Scripts\python.exe'
if(Test-Path $python){$start.EnvironmentVariables['SHOTBASE_ENHANCED_PYTHON']=(Resolve-Path $python).Path}
[void][Diagnostics.Process]::Start($start)
