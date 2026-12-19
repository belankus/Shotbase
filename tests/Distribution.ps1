param([ValidatePattern('^[a-fA-F0-9]{40}$')][string]$Thumbprint)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\..\packaging\Signing.ps1"
$version=([xml](Get-Content "$PSScriptRoot\..\desktop\Shotbase.csproj" -Raw)).Project.PropertyGroup.Version
$tag="Shotbase-$version-x64"
$kind=if($Thumbprint){'signed'}else{'release'}
$signer=if($Thumbprint){[pscustomobject]@{Tool=Find-ShotbaseSignTool;Thumbprint=$Thumbprint}}
$out="$PSScriptRoot\..\artifacts\$kind-$version"
$manifest=@(Get-Content "$out\SHA256SUMS.txt")
if($manifest.Count -ne 2 -or @(Get-ChildItem $out -Force).Count -ne 3){throw 'Unexpected release contents'}
foreach($file in "$tag.msi","$tag.zip"){
    $digest=(Get-FileHash -LiteralPath "$out\$file" -Algorithm SHA256).Hash.ToLowerInvariant()
    if($manifest -cnotcontains "$digest  $file"){throw "SHA-256 mismatch on $file"}
    "PASS $file SHA-256"
}
Assert-ShotbaseSignature "$out\$tag.msi" $signer
$zipRoot=Join-Path "$PSScriptRoot\.runs" ([guid]::NewGuid().ToString())
[IO.Compression.ZipFile]::ExtractToDirectory("$out\$tag.zip",$zipRoot)
foreach($binary in 'Shotbase.exe','Shotbase.dll','shotbase-agent.exe'){
    Assert-ShotbaseSignature "$zipRoot\$binary" $signer
}
foreach($file in 'Rust-notices.txt','README.md','LICENSE','Shotbase.pri','Gallery.xbf','coreclr.dll','Assets\tray-active.ico','Assets\tray-paused.ico'){
    if(!(Get-Item "$zipRoot\$file").Length){throw "Missing or empty $file"}
}
if((Get-Item "$zipRoot\Shotbase.dll").VersionInfo.ProductVersion.Split('+')[0] -ne $version){throw 'Portable version mismatch'}
if(Get-ChildItem $zipRoot -File -Recurse | Where-Object Extension -in '.db','.pfx','.key','.p12'){throw 'Private files in archive'}
if(!$signer){
    foreach($config in @(@{Thumbprint='invalid'},@{Thumbprint='0'*40;TimestampUrl='https://example.invalid'})){
        $rejected=$false
        try{Get-ShotbaseSigner @config | Out-Null}catch{$rejected=$_.Exception.Message -match 'Provide a certificate|No current code signing'}
        if(!$rejected){throw 'Invalid signing setup not rejected'}
    }
    $rejected=$false
    try{Assert-ShotbaseSignature "$out\$tag.msi" ([pscustomobject]@{Thumbprint='0'*40})}catch{$rejected=$_.Exception.Message -like 'Invalid signature*'}
    if(!$rejected){throw 'Unsigned MSI passed signed verification'}
    'PASS invalid signer settings and unsigned MSI rejected in signing mode'
}
"PASS $kind ZIP contents, version and Authenticode checks"
"Extracted $zipRoot"
