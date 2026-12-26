$ErrorActionPreference='Stop'
if($env:USERNAME -ne 'WDAGUtilityAccount' -or !(Test-Path C:\G1\Pattern.exe)){throw 'Prepared guest only'}
$hash=(Get-FileHash C:\Input\shotbase-capture.exe).Hash
$expected='1A6943B816421645B6A46FC73205D983B945EFEB0CBE6591049D453FDFC3569F'
foreach($theme in 'light','dark','contrast','system'){
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\Input\ToolbarTest.ps1 -Theme $theme
    if($LASTEXITCODE){throw "Editor failed in $theme"}
    $root="C:\Results\$theme"
    foreach($required in $hash,'PASS full screen selection','PASS Save As cancel'){
        if(!(Select-String -SimpleMatch $required -Path "$root\editor.log" -Quiet)){throw "$theme missing $required"}
    }
    if(!(Select-String -SimpleMatch '23 tooltip registrations' -Path "$root\model.log" -Quiet)){throw 'Missing tooltip checks'}
    if((Get-FileHash "$root\export.png").Hash -ne $expected){throw "G2 PNG mismatch for $theme"}
}
& C:\Input\Run.ps1 -Trials 100 -Pairs -Run series
& C:\Input\Verify.ps1 C:\Results series *> C:\Results\summary.txt
Start-Sleep 2
& C:\Input\Check.ps1
