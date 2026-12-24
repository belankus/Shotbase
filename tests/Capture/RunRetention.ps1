# Run as LogonCommand in a fresh Windows Sandbox for each order.
# Map test scripts, Pattern.cs, signing tools and verified G1.msi/G1.msix to
# read-only C:\Input. Use a separate empty C:\Results mapping per guest.
param([switch]$StoreFirst)
$ErrorActionPreference='Stop'
if($env:USERNAME -ne 'WDAGUtilityAccount' -or (Test-Path C:\G1)){throw 'Fresh Sandbox only'}
if(Get-ChildItem C:\Results -Force){throw 'Expected a new results directory'}
New-Item C:\G1 -ItemType Directory|Out-Null
Set-Location C:\G1
& C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe /nologo /target:winexe /out:Pattern.exe C:\Input\Pattern.cs
if($LASTEXITCODE){throw 'Pattern compilation failed'}
$order=if($StoreFirst){'MSIX','MSI'}else{'MSI','MSIX'}
foreach($edition in $order){
    & C:\Input\Install.ps1 -Edition $edition
    & C:\Input\PackageRetention.ps1 -Edition $edition -StoreFirst:$StoreFirst
}
& C:\Input\PackageRetention.ps1 -Edition Remove -StoreFirst:$StoreFirst
