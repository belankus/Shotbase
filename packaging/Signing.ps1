# Sign from CurrentUser\My without exporting private keys.
function Get-ShotbaseSigner([string]$Thumbprint,[uri]$TimestampUrl) {
    if($Thumbprint -notmatch '^[0-9A-Fa-f]{40}$' -or !$TimestampUrl.IsAbsoluteUri -or
       $TimestampUrl.Scheme -ne 'https' -or $TimestampUrl.UserInfo){throw 'Provide a certificate thumbprint and HTTPS RFC 3161 timestamp URL together.'}
    $cert=Get-ChildItem Cert:\CurrentUser\My -CodeSigningCert | Where-Object Thumbprint -eq $Thumbprint
    if(!$cert -or !$cert.HasPrivateKey -or $cert.NotBefore -gt (Get-Date) -or $cert.NotAfter -le (Get-Date)){
        throw 'No current code signing certificate with a private key matches the selected thumbprint.'
    }
    [pscustomobject]@{Tool=Find-ShotbaseSignTool;Thumbprint=$cert.Thumbprint;Timestamp=$TimestampUrl.AbsoluteUri}
}
function Find-ShotbaseSignTool {
    $sdk=Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Windows Kits\10\bin\*\x64\signtool.exe'
    $tool=Get-ChildItem $sdk | Sort-Object {[version]$_.Directory.Parent.Name} -Descending | Select-Object -First 1
    if(!$tool){throw 'Windows SDK x64 SignTool is required.'}
    $tool.FullName
}
function Assert-ShotbaseSignature([string]$Path,$Signer){
    $signature=Get-AuthenticodeSignature -LiteralPath $Path
    if(!$Signer){
        if($signature.Status -ne 'NotSigned'){throw "Expected unsigned preview file $Path"}
        return
    }
    if($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Thumbprint -ne $Signer.Thumbprint -or
        !$signature.TimeStamperCertificate){throw "Invalid signature, signer or timestamp on $Path"}
    & $Signer.Tool verify /pa /all /tw /v $Path
    if($LASTEXITCODE){throw "SignTool verification failed for $Path"}
}
function Set-ShotbaseSignature([string]$Path,$Signer){
    if($Signer){
        & $Signer.Tool sign /s My /sha1 $Signer.Thumbprint /fd SHA256 /tr $Signer.Timestamp /td SHA256 /d Shotbase $Path
        if($LASTEXITCODE){throw "Signing failed for $Path"}
    }
    Assert-ShotbaseSignature $Path $Signer
}
