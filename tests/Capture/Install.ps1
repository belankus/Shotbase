param([ValidateSet('MSI','MSIX')][string]$Edition)
$ErrorActionPreference='Stop'
if($env:USERNAME -ne 'WDAGUtilityAccount' -or !(Test-Path C:\G1\Pattern.exe)){throw 'Sandbox only'}
Start-Transcript "C:\Results\install-$Edition.log" -Append
if($Edition -eq 'MSI'){
 Copy-Item C:\Input\G1.msi C:\G1\G1.msi
 $p=Start-Process msiexec.exe -ArgumentList '/i C:\G1\G1.msi /qn /norestart /l*v C:\G1\install.log' -Wait -PassThru
 Write-Host 'MSI install' $p.ExitCode
 if($p.ExitCode){throw 'MSI installation failed'}
 (Get-FileHash "$env:LOCALAPPDATA\Programs\Shotbase\shotbase-capture.exe").Hash
}else{
 $pkg='C:\G1\G1.msix'
 Copy-Item C:\Input\G1.msix $pkg
 $c=New-SelfSignedCertificate -Type CodeSigningCert -Subject 'CN=DE222FB1-9C02-4967-AAA2-85B45E5B6171' -CertStoreLocation Cert:\CurrentUser\My -NotAfter (Get-Date).AddDays(1)
 & C:\Input\signtool.exe sign /fd SHA256 /sha1 $c.Thumbprint $pkg
 if($LASTEXITCODE){throw 'Signing failed'}
 Export-Certificate -Cert $c -FilePath C:\G1\test.cer | Out-Null
 Import-Certificate -FilePath C:\G1\test.cer -CertStoreLocation Cert:\LocalMachine\TrustedPeople | Out-Null
 Add-AppxPackage $pkg
 $app=Get-AppxPackage BellawanKusuma.Shotbase
 $app.PackageFullName
 (Get-FileHash "$($app.InstallLocation)\shotbase-capture.exe").Hash
}
Stop-Transcript
