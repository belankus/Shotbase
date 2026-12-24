param([switch]$SetupPreview,[switch]$OcrValidation,[switch]$UpgradeFixture,[string]$Thumbprint,[uri]$TimestampUrl,[switch]$Store,[switch]$CaptureCandidate)
$ErrorActionPreference='Stop'
$PSNativeCommandUseErrorActionPreference=$true
Set-Location "$PSScriptRoot\.."
. "$PSScriptRoot\Signing.ps1"
$signer=if($PSBoundParameters.ContainsKey('Thumbprint') -or $PSBoundParameters.ContainsKey('TimestampUrl')){
    Get-ShotbaseSigner $Thumbprint $TimestampUrl
}
$version=([xml](Get-Content desktop/Shotbase.csproj -Raw)).Project.PropertyGroup.Version
$cargoOptions=@('--features','ocr')
$desktopOptions=@()
$targetOptions=@()
if($SetupPreview){
    if($OcrValidation -or $signer){throw 'Setup preview is unsigned'}
    $version='0.2.1-setup.1'
    $desktopOptions=@("-p:Version=$version")
}
if($OcrValidation){
    if($signer -or $UpgradeFixture){throw 'Validation packages are unsigned and use a real upgrade baseline'}
    $version='0.2.0-validation.2'
    $targetOptions=@('--target-dir','engine/target/ocr')
    $desktopOptions=@('-p:AgentProfile=ocr/release',"-p:Version=$version",'--no-restore')
}
$msiVersion=$version.Split('-')[0]
$tag="Shotbase-$version-x64"
$stage=Join-Path $PWD "artifacts\stage-$([guid]::NewGuid())"
if($Store){
    if(@($PSBoundParameters.Keys | Where-Object { $_ -notin 'Store','CaptureCandidate' }).Count){throw 'Use -Store alone'}
    $cargoOptions=@('--features','store')
    $targetOptions=@('--target-dir','engine/target/store')
    $desktopOptions=@('-p:DebugType=None','-p:AgentProfile=store/release')
}
$kind=if($Store){'store'}elseif($SetupPreview){'preview'}elseif($OcrValidation){'validation'}elseif($signer){'signed'}else{'release'}
$out=Join-Path $PWD "artifacts\$kind-$version"
if($CaptureCandidate){
    if($SetupPreview -or $OcrValidation -or $UpgradeFixture -or $signer){throw 'Use CaptureCandidate alone or with Store'}
    $out=Join-Path $PWD "artifacts\g5\$kind-$version"
    $desktopOptions+='-p:ShotbaseCaptureTest=false'
    if(Test-Path "$out\$tag.msix"){throw "Existing candidate in $out"}
}
if((Test-Path "$out\$tag.msi") -or (Test-Path "$out\$tag.zip")){throw "Move the previous packages out of $out before rebuilding"}
New-Item $out -ItemType Directory -Force | Out-Null
if(!$Store -and !(Test-Path artifacts/tools/wix.exe)){
    dotnet tool install wix --version 5.0.2 --tool-path artifacts/tools
}
cargo build --manifest-path engine/Cargo.toml --release --locked @cargoOptions @targetOptions
dotnet build desktop/Shotbase.csproj -c Release -p:Platform=x64 -p:SelfContained=true -r win-x64 -o $stage -v:q @desktopOptions
foreach($item in 'Shotbase.exe','shotbase-agent.exe','shotbase-capture.exe','Shotbase.pri','Gallery.xbf','App.xbf','coreclr.dll','Assets\shotbase.ico','Assets\tray-active.ico','Assets\tray-paused.ico'){
    if(!(Test-Path "$stage\$item")){throw "Missing $item"}
}
& "$PSScriptRoot/../tests/AgentRuntime.ps1" -Agent "$stage/shotbase-agent.exe"
& "$PSScriptRoot/../tests/AgentRuntime.ps1" -Agent "$stage/shotbase-capture.exe"
Copy-Item LICENSE,packaging/THIRD-PARTY.md -Destination $stage
if(!$Store){
    Copy-Item README.md,GUIDE.md,packaging/Install-EnhancedOCR.ps1,packaging/enhanced.lock -Destination $stage
}
& "$PSScriptRoot/RuntimeNotices.ps1" -Destination "$stage/Runtime-notices.txt"
$metadata=cargo metadata --manifest-path engine/Cargo.toml --locked @cargoOptions --format-version 1 --filter-platform x86_64-pc-windows-msvc | ConvertFrom-Json -Depth 100
$notices=foreach($pkg in $metadata.packages){
    if(!$pkg.source){continue}
    "$($pkg.name) $($pkg.version)  $($pkg.license)  $($pkg.repository)"
    Get-ChildItem (Split-Path $pkg.manifest_path) -File | Where-Object Name -Match '^(LICENSE|COPYING|NOTICE)' | ForEach-Object {Get-Content -LiteralPath $_.FullName -Raw}
}
$notices | Set-Content "$stage\Rust-notices.txt"
if($Store){
    & "$PSScriptRoot/Store.ps1" -Stage $stage -Version $version -Output "$out/$tag.msix"
    & "$PSScriptRoot/../tests/StorePackage.ps1" -Package "$out/$tag.msix"
    return
}
$tool="$PWD\artifacts\tools\wix.exe"
$helper="$stage-lifecycle.exe"
& "$env:windir\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe /optimize+ /platform:x64 /win32icon:assets\shotbase.ico "/out:$helper" packaging\Lifecycle.cs
$ui=& "$PSScriptRoot/BuildUI.ps1" -Stage $stage
foreach($path in "$stage\Shotbase.exe","$stage\Shotbase.dll","$stage\shotbase-agent.exe","$stage\shotbase-capture.exe",$helper,$ui){
    Set-ShotbaseSignature $path $signer
}
if($UpgradeFixture){
    $old=New-Item -ItemType Directory "$stage-old"
    Copy-Item "$stage\Shotbase.exe",LICENSE -Destination $old
    & $tool build packaging/Shotbase.wxs -arch x64 -d "Helper=$helper" -d "SetupUI=$ui" -d Version=0.0.99 -d "Payload=$old" -o artifacts/UpgradeFixture.msi
}
& $tool build packaging/Shotbase.wxs -arch x64 -d "Helper=$helper" -d "SetupUI=$ui" -d "Version=$msiVersion" -d "Payload=$stage" -o "$stage.msi" -pdbtype none
Set-ShotbaseSignature "$stage.msi" $signer
Copy-Item -LiteralPath "$stage.msi" -Destination "$out\$tag.msi"
$zip="$out\$tag.zip"

[IO.Compression.ZipFile]::CreateFromDirectory($stage,$zip)
$checksums=foreach($file in "$out\$tag.msi",$zip){
    $hash=Get-FileHash -LiteralPath $file -Algorithm SHA256
    "$($hash.Hash.ToLower())  $(Split-Path $file -Leaf)"
}
$checksums | Set-Content "$out\SHA256SUMS.txt" -Encoding ascii
Get-Content "$out\SHA256SUMS.txt"
