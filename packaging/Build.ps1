param([switch]$UpgradeFixture)
$ErrorActionPreference='Stop'
$PSNativeCommandUseErrorActionPreference=$true
Set-Location "$PSScriptRoot\.."
$tag='Shotbase-0.1.0-preview.1-x64'
$stage=Join-Path $PWD "artifacts\stage-$([guid]::NewGuid())"
$out=Join-Path $PWD 'artifacts\release'
New-Item $out -ItemType Directory -Force | Out-Null
if(!(Test-Path artifacts/tools/wix.exe)){
    dotnet tool install wix --version 5.0.2 --tool-path artifacts/tools
}
cargo build --manifest-path engine/Cargo.toml --release --locked
dotnet build desktop/Shotbase.csproj -c Release -p:Platform=x64 -p:SelfContained=true -r win-x64 -o $stage -v:q
foreach($item in 'Shotbase.exe','shotbase-agent.exe','Shotbase.pri','Gallery.xbf','App.xbf','coreclr.dll','Assets\shotbase.ico'){
    if(!(Test-Path "$stage\$item")){throw "Missing $item"}
}
Copy-Item LICENSE,README.md -Destination $stage
$metadata=cargo metadata --manifest-path engine/Cargo.toml --locked --format-version 1 --filter-platform x86_64-pc-windows-msvc | ConvertFrom-Json -Depth 100
$notices=foreach($pkg in $metadata.packages){
    if(!$pkg.source){continue}
    "$($pkg.name) $($pkg.version)  $($pkg.license)  $($pkg.repository)"
    Get-ChildItem (Split-Path $pkg.manifest_path) -File | Where-Object Name -Match '^(LICENSE|COPYING|NOTICE)' | ForEach-Object {Get-Content -LiteralPath $_.FullName -Raw}
}
$notices | Set-Content "$stage\Rust-notices.txt"
$tool="$PWD\artifacts\tools\wix.exe"
if($UpgradeFixture){
    $old=New-Item -ItemType Directory "$stage-old"
    Copy-Item "$stage\Shotbase.exe",LICENSE -Destination $old
    & $tool build packaging/Shotbase.wxs -arch x64 -d Version=0.0.99 -d "Payload=$old" -o artifacts/UpgradeFixture.msi
}
& $tool build packaging/Shotbase.wxs -arch x64 -d Version=0.1.0 -d "Payload=$stage" -o "$out\$tag.msi" -pdbtype none
$zip="$out\$tag.zip"
if(Test-Path $zip){throw 'Move the previous ZIP out of artifacts/release before rebuilding'}
[IO.Compression.ZipFile]::CreateFromDirectory($stage,$zip)
$checksums=foreach($file in "$out\$tag.msi",$zip){
    $hash=Get-FileHash -LiteralPath $file -Algorithm SHA256
    "$($hash.Hash.ToLower())  $(Split-Path $file -Leaf)"
}
$checksums | Set-Content "$out\SHA256SUMS.txt" -Encoding ascii
Get-Content "$out\SHA256SUMS.txt"
