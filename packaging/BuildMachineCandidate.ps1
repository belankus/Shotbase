# Internal G4 experiment only. Keep this package out of release output.
$ErrorActionPreference='Stop'
Push-Location "$PSScriptRoot\.."
try {
    $out=Join-Path $PWD 'artifacts\g4\input'
    $stage=Join-Path $PWD "artifacts\g4\stage-$([guid]::NewGuid())"
    New-Item $out -ItemType Directory -Force|Out-Null
    $version=([xml](Get-Content desktop/Shotbase.csproj -Raw)).Project.PropertyGroup.Version.Split('-')[0]
    cargo build --manifest-path engine/Cargo.toml --release --offline --locked --features ocr
    if($LASTEXITCODE){throw 'Agent build failed'}
    dotnet build desktop/Shotbase.csproj -c Release -p:Platform=x64 -p:SelfContained=true -p:ShotbaseCaptureTest=false -r win-x64 --no-restore -o $stage -v:q
    if($LASTEXITCODE){throw 'Desktop build failed'}
    foreach($exe in 'shotbase-agent.exe','shotbase-capture.exe'){
        & ./tests/AgentRuntime.ps1 -Agent "$stage\$exe"
    }
    & ./artifacts/tools/wix.exe build packaging/Shotbase.MachineCandidate.wxs -arch x64 -d "Version=$version" -d "Payload=$stage" -o "$out\Machine.msi" -pdbtype none
    if($LASTEXITCODE){throw 'Machine candidate build failed'}
    Get-FileHash "$out\Machine.msi"
} finally { Pop-Location }
