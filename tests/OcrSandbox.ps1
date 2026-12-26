param([string]$BuildFolder="$PSScriptRoot\.runs\shotbase-040-ocr",[switch]$Enhanced,[string]$Baseline,[string]$Candidate,[switch]$LegacyOnly)
$ErrorActionPreference='Stop'
$root=Join-Path $PSScriptRoot ('.runs\ocr-guest-'+(Get-Date -Format yyyyMMdd-HHmmss))
$inputFolder=New-Item -ItemType Directory "$root\Input" -Force
$results=New-Item -ItemType Directory "$root\Results"
foreach($name in 'M0','M11','M12','M14','M43','M44','M45','M46','OcrAgent','OcrGuest'){
    Get-Content "$PSScriptRoot\$name.ps1" -Raw | Set-Content "$inputFolder\$name.ps1" -Encoding utf8BOM
}
foreach($file in 'Pattern.cs','EditorTest.cs','AnnotationsGuest.ps1'){
    Copy-Item "$PSScriptRoot\Capture\$file" $inputFolder
}
& "$PSScriptRoot\..\packaging\BuildCapture.ps1" -Destination "$inputFolder\model.exe" -Instrument true
if($LegacyOnly -and ($Baseline -or $Candidate)){throw 'LegacyOnly uses an extracted build'}
if($LegacyOnly){New-Item "$inputFolder\legacy.only" -ItemType File | Out-Null}
if($Baseline -or $Candidate){
    if(!$Baseline -or !$Candidate){throw 'Both MSI paths are required'}
    Copy-Item -LiteralPath $Baseline -Destination "$inputFolder\baseline.msi"
    Copy-Item -LiteralPath $Candidate -Destination "$inputFolder\candidate.msi"
}
if($Baseline -or $LegacyOnly){
    Copy-Item "$PSScriptRoot\fixtures" $inputFolder -Recurse
    foreach($name in 'RegressionUpgrade','M31','M32','M35','M36','QuickStart'){
        Get-Content "$PSScriptRoot\$name.ps1" -Raw | Set-Content "$inputFolder\$name.ps1" -Encoding utf8BOM
    }
    foreach($name in 'EditorTest','LibraryTest'){
        Copy-Item "$PSScriptRoot\Capture\$name.ps1" $inputFolder
    }
    Copy-Item "$BuildFolder\shotbase-capture.exe" $inputFolder
}
function Map-TestFolder($path,$dest,$ro='true'){
    $path=[Security.SecurityElement]::Escape((Resolve-Path $path).Path)
    "<MappedFolder><HostFolder>$path</HostFolder><SandboxFolder>C:\$dest</SandboxFolder><ReadOnly>$ro</ReadOnly></MappedFolder>"
}
$maps=@(Map-TestFolder $inputFolder Input
    Map-TestFolder $results Results false
    Map-TestFolder $BuildFolder Build)
if($Enhanced){
    $runtime=Join-Path $PSScriptRoot '..\artifacts\ocr-env'
    $base=((Get-Content "$runtime\pyvenv.cfg" | Where-Object {$_ -match '^home = '}) -replace '^home = ','')
    if(!(Test-Path "$base\python.exe") -or !(Test-Path "$runtime\Scripts\python.exe")){throw 'Missing Enhanced OCR runtime'}
    $maps+=Map-TestFolder $runtime Env
    $maps+=Map-TestFolder $base PythonSource
    $crt=Get-Item "$env:ProgramFiles\Microsoft Visual Studio\*\*\VC\Redist\MSVC\*\x64\Microsoft.VC*.CRT" -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | Select-Object -First 1
    if($crt){Copy-Item $crt.FullName "$inputFolder\VC" -Recurse}
}
@"
<Configuration>
<Networking>Disable</Networking><ClipboardRedirection>Disable</ClipboardRedirection>
<MappedFolders>$($maps -join [Environment]::NewLine)</MappedFolders>
<LogonCommand><Command>powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\Input\OcrGuest.ps1</Command></LogonCommand>
</Configuration>
"@ | Set-Content "$root\Test.wsb"
$root
Start-Process WindowsSandbox.exe -ArgumentList ('"'+$root+'\Test.wsb"') -WindowStyle Hidden

$deadline=(Get-Date).AddMinutes(35)
$log=Join-Path $results 'status.log'
$started=(Get-Date).AddMinutes(3)
$count=0
do{
    Start-Sleep -Seconds 3
    if(!(Test-Path $log)){
        if((Get-Date) -gt $started){throw "No guest startup log in $results"}
        continue
    }
    $lines=@(Get-Content $log)
    foreach($line in ($lines | Select-Object -Skip $count)){
        $line
        if($line -like 'ERROR *'){throw "OCR suite failed. See $results"}
        if($line -eq 'COMPLETE'){
            $expected=@('Model','AnnotationsGuest','OcrAgent','M43','M44','M45')
            if($Baseline){$expected+=@('RegressionUpgrade','M11','M12','M14','M31','M32','M35','M36','QuickStart','LibraryTest','Remove')}
            if($LegacyOnly){$expected=@('Model','AnnotationsGuest','QuickStart','M11','M12','M14','M31','M32','M35','M36','LibraryTest')}
            if($Enhanced -and !$LegacyOnly){$expected+='M46'}
            foreach($test in $expected){
                if($lines -notcontains "PASS $test"){throw "Missing result for $test"}
            }
            return
        }
    }
    $count=$lines.Count
}while((Get-Date) -lt $deadline)
throw "Sandbox timed out. Check $results"
