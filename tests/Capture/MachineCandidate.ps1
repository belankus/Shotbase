$ErrorActionPreference='Stop'
if($env:USERNAME -ne 'WDAGUtilityAccount' -or !(Test-Path 'C:\Input\Machine.msi')){throw 'Sandbox only'}
Start-Transcript C:\Results\machine.log -Force
try {
    $root="$env:ProgramFiles\Shotbase"
    $folder=Join-Path ([Environment]::GetFolderPath('MyPictures')) 'Screenshots\Shotbase'
    New-Item $folder -ItemType Directory -Force|Out-Null
    $png="$folder\fixture.png"
    Copy-Item C:\Input\fixture.png $png
    $hash=(Get-FileHash $png).Hash
    Copy-Item C:\Input\Machine.msi C:\Machine.msi
    function Invoke-Candidate($action){
        $p=Start-Process msiexec.exe -ArgumentList "/$action C:\Machine.msi /qn /norestart /l*v C:\$action.log" -Wait -PassThru
        Write-Host $action $p.ExitCode
        if($p.ExitCode){
            Copy-Item "C:\$action.log" C:\Results
            throw "MSI $action failed"
        }
        if((Get-FileHash $png).Hash -ne $hash){throw 'Changed PNG'}
    }
    Invoke-Candidate i
    foreach($name in 'Shotbase.exe','shotbase-agent.exe','shotbase-capture.exe'){
        Get-FileHash "$root\$name"|Format-List Path,Hash
    }
    if(Test-Path "$env:LOCALAPPDATA\Programs\Shotbase\Shotbase.exe"){throw 'Duplicate installation'}
    icacls.exe $root
    $capture="$root\shotbase-capture.exe"
    $original=(Get-FileHash $capture).Hash
    Remove-Item -LiteralPath $capture
    Invoke-Candidate fo
    if((Get-FileHash $capture).Hash -ne $original){throw 'Repair failed'}
    Invoke-Candidate x
    if(Test-Path $root){throw 'Installation folder remains'}
    Write-Host "PASS Program Files, repair, uninstall, preserved fixture $hash"
} finally {Stop-Transcript}
