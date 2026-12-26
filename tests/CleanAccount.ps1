# Windows PowerShell x64. Requires explicit administrator approval.
#Requires -RunAsAdministrator
param([switch]$OcrValidation,[switch]$Offline,[switch]$UseFixture,[switch]$Interactive)
$ErrorActionPreference='Stop'
$name='ShotTest'+[guid]::NewGuid().ToString('N').Substring(0,10)
$stage=Join-Path $env:ProgramData $name
$log=Join-Path $PSScriptRoot "..\artifacts\$name.log"
$sid=$null
$rule=$null
try{
    New-Item $stage -ItemType Directory|Out-Null
    Copy-Item "$PSScriptRoot\Install.ps1","$PSScriptRoot\fixtures\Alpine.png" -Destination $stage
    if($OcrValidation -and $UseFixture){throw 'Use the real Preview 4 baseline'}
    $preview4="$PSScriptRoot\..\artifacts\release-0.1.3-preview.4\Shotbase-0.1.3-preview.4-x64.msi"
    $baseline=if($OcrValidation){$preview4}elseif($UseFixture){"$PSScriptRoot\..\artifacts\UpgradeFixture.msi"}else{"$PSScriptRoot\..\artifacts\release-0.1.2-preview.3\Shotbase-0.1.2-preview.3-x64.msi"}
    if($OcrValidation -and (Get-FileHash $baseline).Hash -ne 'e4246a19f8a464f62f0e0184c234d958312159462df4c6886ce134901e8d738f'){throw 'Wrong Preview 4 baseline'}
    if(!$OcrValidation -and !$UseFixture -and (Get-FileHash $baseline).Hash -ne 'f6a581eb4fe2123c2a3c80389c513060673bced3b56ab14e97d4606bc9dd613e'){throw 'Wrong Preview 3 baseline'}
    Copy-Item $baseline "$stage\Baseline.msi"
    $package=if($OcrValidation){"$PSScriptRoot\..\artifacts\validation-0.2.0-validation.2\Shotbase-0.2.0-validation.2-x64.msi"}else{"$PSScriptRoot\..\artifacts\release-0.4.0\Shotbase-0.4.0-x64.msi"}
    Copy-Item $package "$stage\Package.msi"
    $extra=if($UseFixture){''}else{'-FullLifecycle'}
    if($OcrValidation){$extra+=' -OcrValidation'}
    if($Interactive){$extra+=' -Interactive'}
    $password=ConvertTo-SecureString ('Aa1!'+[guid]::NewGuid().ToString('N')) -AsPlainText -Force
    $user=New-LocalUser -Name $name -Password $password -AccountExpires (Get-Date).AddHours(1) -Description 'Temporary Shotbase offline installer test'
    $sid=$user.SID.Value
    $group=Get-LocalGroup -SID 'S-1-5-32-545'
    if(!($user.SID -in (Get-LocalGroupMember -Group $group).SID)){Add-LocalGroupMember -Group $group -Member $user}
    $credential=New-Object Management.Automation.PSCredential("$env:COMPUTERNAME\$name",$password)
    $params=@{
        FilePath="$PSHOME\powershell.exe"
        ArgumentList=('-NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "{0}\Install.ps1" -Baseline "{0}\Baseline.msi" -Package "{0}\Package.msi" -Image "{0}\Alpine.png" {1}' -f $stage,$extra)
        Credential=$credential;LoadUserProfile=$true;WorkingDirectory=$stage;WindowStyle='Hidden'
        RedirectStandardOutput="$stage\out.txt";RedirectStandardError="$stage\err.txt";PassThru=$true;Wait=$true
    }
    if($Offline){
        if((Get-NetFirewallProfile -PolicyStore ActiveStore|Where-Object Enabled -ne 'True')){throw 'Firewall not enabled on every profile'}
        $rule=New-NetFirewallRule -Name $name -DisplayName "$name temporary offline MSI test" -Direction Outbound -Action Block -LocalUser "D:(A;;CC;;;$sid)" -Profile Any
        $active=Get-NetFirewallRule -PolicyStore ActiveStore -Name $name
        $filter=$active | Get-NetFirewallSecurityFilter
        if($active.Enabled -ne 'True' -or $active.Action -ne 'Block' -or !$filter.LocalUser.Contains($sid)){throw 'Could not verify scoped firewall rule'}
        "PASS outbound block verified for temporary SID" | Out-File $log
    }
    $process=Start-Process @params
    Get-Content "$stage\out.txt","$stage\err.txt"|Out-File $log -Append
    if($process.ExitCode -ne 0){throw "Test exited $($process.ExitCode)"}
} catch {
    $_ |Out-File $log -Append
    throw
} finally {
    if($rule){
        Remove-NetFirewallRule -Name $name -ErrorAction Continue
        if(Get-NetFirewallRule -Name $name -ErrorAction SilentlyContinue){"Firewall cleanup failed: $name"|Out-File $log -Append}
        else{"PASS temporary firewall rule removed"|Out-File $log -Append}
    }
    if($sid -and (Get-LocalUser -Name $name).SID.Value -eq $sid){
        Disable-LocalUser -Name $name
        Remove-LocalUser -SID $user.SID
        for($i=0;$i -lt 20;$i++){
            $profile=Get-CimInstance Win32_UserProfile -Filter "SID='$sid'"
            if(!$profile -or !$profile.Loaded){break}
            Start-Sleep -Seconds 1
        }
        if($profile){
            if($profile.Loaded -or $profile.Special -or $profile.LocalPath -ne (Join-Path "$env:SystemDrive\Users" $name)){throw "Check temporary profile $name"}
            Remove-CimInstance -InputObject $profile
        }
        "Removed $name and temporary profile" | Out-File $log -Append
    }
    if((Test-Path $stage) -and (Resolve-Path -LiteralPath $stage).Path -eq (Join-Path $env:ProgramData $name)){
        foreach($file in 'Alpine.png','Install.ps1','Baseline.msi','Package.msi','out.txt','err.txt'){
            $path=Join-Path $stage $file
            if(Test-Path -LiteralPath $path -PathType Leaf){Remove-Item -LiteralPath $path}
        }
        [IO.Directory]::Delete($stage,$false)
    }
}
