$ErrorActionPreference='Stop'
if($env:USERNAME -ne 'WDAGUtilityAccount' -or !(Test-Path C:\G1\Pattern.exe)){throw 'Sandbox only'}
Start-Transcript C:\Results\cleanup.log
$env:SHOTBASE_HOME='C:\G1\disabled'
$env:SHOTBASE_CAPTURE_PREVIEW=$null
if(Test-Path "$env:SHOTBASE_HOME\capture-preview.enabled"){throw 'Profile is enabled'}
New-Item $env:SHOTBASE_HOME -ItemType Directory -Force | Out-Null
$off=Start-Process C:\G1\AppC\shotbase-capture.exe -WorkingDirectory $env:SHOTBASE_HOME -ArgumentList '--capture Shotbase-disabled' -PassThru
if(!$off.WaitForExit(8000) -or $off.ExitCode){throw 'Disabled capture did not exit cleanly'}
'PASS disabled preview'
$live=@(Get-Process Shotbase,shotbase-agent,shotbase-capture,Pattern -ErrorAction SilentlyContinue)
Write-Host 'Remaining Shotbase or Pattern processes' $live.Count
if($live.Count){throw 'Unexpected process'}
$ids=@((Import-Csv C:\Results\series.csv).id)
try{
 $gpu=@(Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine)
 $matchesFound=@($gpu | Where-Object {$_.Name -match '^pid_(\d+)_' -and $ids -contains $Matches[1]})
 Write-Host 'GPU counters' $gpu.Count 'entries matching series PIDs' $matchesFound.Count
}catch{Write-Host 'GPU counters unavailable' $_}
Get-FileHash C:\G1\AppC\shotbase-capture.exe,C:\G1\AppC\shotbase-agent.exe |Format-List Hash
Stop-Transcript
