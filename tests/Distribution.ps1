param([switch]$OcrValidation,[ValidatePattern('^[a-fA-F0-9]{40}$')][string]$Thumbprint)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\..\packaging\Signing.ps1"
$version=([xml](Get-Content "$PSScriptRoot\..\desktop\Shotbase.csproj" -Raw)).Project.PropertyGroup.Version
if($OcrValidation){$version='0.2.0-validation.2'}
$tag="Shotbase-$version-x64"
$kind=if($OcrValidation){'validation'}elseif($Thumbprint){'signed'}else{'release'}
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
# Verify the compiled MSI without installing into the developer profile.
$installer=New-Object -ComObject WindowsInstaller.Installer
$db=$installer.OpenDatabase((Resolve-Path "$out\$tag.msi").Path,0)
function Assert-MsiField($sql,$expected){
    $view=$db.OpenView($sql)
    try{
        $view.Execute()
        $row=$view.Fetch()
        if(!$row -or $row.StringData(1) -ne $expected){throw "Expected $expected from $sql"}
    }finally{$view.Close()}
}
Assert-MsiField "SELECT Value FROM Property WHERE Property='ProductVersion'" $version.Split('-')[0]
Assert-MsiField "SELECT Directory_ FROM Shortcut WHERE Shortcut='DesktopLink'" 'DesktopFolder'
Assert-MsiField "SELECT Directory_ FROM Shortcut WHERE Shortcut='MenuLink'" 'ProgramMenuFolder'
Assert-MsiField "SELECT Sequence FROM InstallUISequence WHERE Action='SuccessDlg'" '-1'
Assert-MsiField "SELECT Property FROM Control WHERE Dialog_='SuccessDlg' AND Control='Start'" 'LaunchOnFinish'
Assert-MsiField "SELECT Argument FROM ControlEvent WHERE Dialog_='SuccessDlg' AND Control_='Finish' AND Event='DoAction'" 'OpenGallery'
'PASS MSI version, shortcut locations and Finish action'
$zipRoot=Join-Path "$PSScriptRoot\.runs" ([guid]::NewGuid().ToString())
[IO.Compression.ZipFile]::ExtractToDirectory("$out\$tag.zip",$zipRoot)
foreach($binary in 'Shotbase.exe','Shotbase.dll','shotbase-agent.exe'){
    Assert-ShotbaseSignature "$zipRoot\$binary" $signer
}
foreach($file in 'Rust-notices.txt','Runtime-notices.txt','Install-EnhancedOCR.ps1','enhanced.lock','THIRD-PARTY.md','README.md','GUIDE.md','LICENSE','Shotbase.pri','Gallery.xbf','coreclr.dll','Assets\tray-active.ico','Assets\tray-paused.ico'){
    if(!(Get-Item "$zipRoot\$file").Length){throw "Missing or empty $file"}
}
foreach($file in 'Install-EnhancedOCR.ps1','enhanced.lock','THIRD-PARTY.md'){
    if((Get-FileHash "$zipRoot\$file").Hash -ne (Get-FileHash "$PSScriptRoot\..\packaging\$file").Hash){throw "Changed optional setup file $file"}
}
if(Get-ChildItem $zipRoot -File -Recurse | Where-Object Name -Match '^(python.*\.exe|.*\.onnx)$'){throw 'Unexpected optional runtime in base package'}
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
