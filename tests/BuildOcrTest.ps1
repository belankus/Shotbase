# Run from PowerShell 7. Keep the feature-specific Cargo output separate.
param([string]$Destination="$PSScriptRoot\.runs\shotbase-040-ocr",[switch]$Sandbox,[switch]$Enhanced)
$ErrorActionPreference='Stop'
$Destination=[IO.Path]::GetFullPath($Destination)
Push-Location "$PSScriptRoot\.."
try{
    cargo build --manifest-path engine/Cargo.toml --release --locked --features ocr --target-dir engine/target/ocr
    if($LASTEXITCODE){throw 'OCR agent build failed'}
    dotnet build desktop/Shotbase.csproj -c Release -p:Platform=x64 -p:SelfContained=true -p:AgentProfile=ocr/release -r win-x64 -o $Destination -v:q
    if($LASTEXITCODE){throw 'Shotbase build failed'}
    if((Get-FileHash engine/target/ocr/release/shotbase-agent.exe).Hash -ne (Get-FileHash "$Destination\shotbase-agent.exe").Hash){
        throw 'Unexpected agent in build'
    }
    if($Sandbox){& "$PSScriptRoot\OcrSandbox.ps1" -BuildFolder $Destination -Enhanced:$Enhanced}
}finally{Pop-Location}
