param(
 [Parameter(Mandatory)][string]$DebugFolder,
 [string]$Baseline,[string]$Candidate,[switch]$ScaleOnly
)
$ErrorActionPreference='Stop'
if(!(Test-Path "$DebugFolder\Shotbase.exe")){throw 'Supply a self-contained Debug build'}
if(!$ScaleOnly){
 if(!$Baseline -or !$Candidate){throw 'Supply both MSI packages'}
 if((Get-FileHash $Baseline).Hash -ne '668920bf922d4b930cb22e09c6e81dd7069808e550ace86f413763a7bc464401'){throw 'Expected published 0.3.6 MSI'}
}
$dir=(New-Item "$PSScriptRoot\.runs\preflight-$(Get-Date -Format yyyyMMdd-HHmmss)" -ItemType Directory).FullName
New-Item "$dir\Input","$dir\Results" -ItemType Directory|Out-Null
foreach($name in 'M0','M11','M12','M14','M31','M44','RegressionUpgrade','PreflightGuest'){
 Get-Content "$PSScriptRoot\$name.ps1" -Raw | Set-Content "$dir\Input\$name.ps1" -Encoding utf8BOM
}
Copy-Item "$PSScriptRoot\fixtures" "$dir\Input" -Recurse
Copy-Item "$PSScriptRoot\Capture\UpgradeToast.ps1" "$dir\Input\Toast.ps1"
if($ScaleOnly){New-Item "$dir\Input\ScaleOnly" -ItemType File|Out-Null}
else{
 Copy-Item -LiteralPath $Baseline -Destination "$dir\Input\baseline.msi"
 Copy-Item -LiteralPath $Candidate -Destination "$dir\Input\candidate.msi"
}
function Map-GuestFolder($path,$name,$ro='true'){
 $path=[Security.SecurityElement]::Escape((Resolve-Path $path).Path)
 "<MappedFolder><HostFolder>$path</HostFolder><SandboxFolder>C:\$name</SandboxFolder><ReadOnly>$ro</ReadOnly></MappedFolder>"
}
@"
<Configuration>
<Networking>Disable</Networking><ClipboardRedirection>Disable</ClipboardRedirection>
<MappedFolders>
$(Map-GuestFolder "$dir\Input" Input)
$(Map-GuestFolder "$dir\Results" Results false)
$(Map-GuestFolder $DebugFolder DebugSource)
</MappedFolders>
<LogonCommand><Command>powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\Input\PreflightGuest.ps1</Command></LogonCommand>
</Configuration>
"@ | Set-Content "$dir\Test.wsb"
$dir
Start-Process WindowsSandbox.exe -ArgumentList ('"'+$dir+'\Test.wsb"') -WindowStyle Hidden
