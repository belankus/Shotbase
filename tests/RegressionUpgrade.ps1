param([ValidateSet('Upgrade','Remove')][string]$Phase='Upgrade')
$ErrorActionPreference='Stop'
if($env:USERNAME -ne 'WDAGUtilityAccount'){throw 'Only run inside Windows Sandbox'}
trap { "$_ at $($_.InvocationInfo.ScriptLineNumber)" | Add-Content C:\Results\progress.log; if($agent -and !$agent.HasExited){$agent.Kill()}; break }
$root="$env:LOCALAPPDATA\Programs\Shotbase"
$data="$env:LOCALAPPDATA\Shotbase"
$login=Join-Path ([Environment]::GetFolderPath('Startup')) 'Shotbase Tray.lnk'
$desktop=Join-Path ([Environment]::GetFolderPath('DesktopDirectory')) 'Shotbase.lnk'
$menu=Join-Path ([Environment]::GetFolderPath('Programs')) 'Shotbase.lnk'
function Install-TestMsi($name,$file,$operation='/i',$extra=''){
    "START MSI $name" | Add-Content C:\Results\progress.log
    $msi=[Diagnostics.Process]::Start('msiexec.exe',"$operation C:\Tests\$file.msi /qn /norestart $extra /L*v C:\Tests\$name-msi.txt")
    if(!$msi.WaitForExit(300000)){throw "$name timeout"}
    Copy-Item "C:\Tests\$name-msi.txt" C:\Results
    if($name -eq 'downgrade'){
        if(!$msi.ExitCode -or !(Select-String 'A newer Shotbase version is installed' -SimpleMatch -Path C:\Results\downgrade-msi.txt)){throw 'Downgrade not rejected'}
    }elseif($msi.ExitCode){throw "$name exited $($msi.ExitCode)"}
    "PASS MSI $name" | Add-Content C:\Results\progress.log
    "PASS MSI $name"
}
function Test-Installed($version){
    if((Get-Item "$root\Shotbase.dll").VersionInfo.ProductVersion -notlike "$version*"){throw 'Wrong product version'}
    foreach($path in $desktop,$menu){
        $link=(New-Object -ComObject WScript.Shell).CreateShortcut($path)
        if(!(Test-Path $path) -or $link.TargetPath -ne "$root\Shotbase.exe"){throw "Broken shortcut $path"}
    }
    "PASS $version shortcuts and version"
}
function Open-InstalledAgent {
    $script:key='Shotbase-Regression-'+[guid]::NewGuid()
    $script:agent=Start-Process "$root\shotbase-agent.exe" -WorkingDirectory $data -ArgumentList $key -WindowStyle Hidden -PassThru
}
function Request-State($method='shots.list',$params=@{}){
    $pipe=[IO.Pipes.NamedPipeClientStream]::new('.',$key,[IO.Pipes.PipeDirection]::InOut)
    try{
        $pipe.Connect(15000)
        $writer=[IO.StreamWriter]::new($pipe,[Text.UTF8Encoding]::new($false))
        $writer.WriteLine((@{v=1;id=1;method=$method;params=$params}|ConvertTo-Json -Compress));$writer.Flush()
        $reply=([IO.StreamReader]::new($pipe)).ReadLine() | ConvertFrom-Json
        if($reply.error){throw $reply.error.message}
        $reply.result
    }finally{$pipe.Dispose()}
}
$sample="$data\Inbox\Alpine.png"
if($Phase -eq 'Remove'){
    Install-TestMsi uninstall candidate /x
    foreach($path in "$root\Shotbase.exe",$login,$menu,$desktop){if(Test-Path $path){throw "Uninstall left $path"}}
    if(!(Test-Path "$data\library.db") -or (Get-FileHash $sample).Hash -ne (Get-FileHash C:\Tests\fixtures\Alpine.png).Hash){throw 'Lost original or library'}
    'PASS uninstall retained original and library'
    Install-TestMsi reinstall candidate
    Test-Installed '0.4.0'
    Open-InstalledAgent
    if(!((Request-State).items|Where-Object favorite)){throw 'Lost favorite on reinstall'}
    'PASS reinstall retained favorites'
    Install-TestMsi remove candidate /x
    return
}
if((Test-Path $root) -or (Test-Path $data)){throw 'Expected fresh guest'}
Install-TestMsi baseline baseline
Test-Installed '0.3.6'
New-Item "$data\Inbox\Private" -ItemType Directory -Force | Out-Null
Copy-Item C:\Tests\fixtures\Alpine.png $sample
Copy-Item C:\Tests\fixtures\Orchid.png "$data\Inbox\Private"
$before=(Get-FileHash $sample).Hash
'Dark'|Set-Content "$data\theme.txt" -Encoding ascii -NoNewline
'310'|Set-Content "$data\thumbnail-size.txt" -Encoding ascii -NoNewline
'5'|Set-Content "$data\capture-shortcut.txt" -Encoding ascii -NoNewline
$shortcut=(New-Object -ComObject WScript.Shell).CreateShortcut($login)
$shortcut.TargetPath="$root\Shotbase.exe";$shortcut.Arguments='--tray';$shortcut.WorkingDirectory=$root;$shortcut.Save()
Open-InstalledAgent
$state=Request-State
$state|ConvertTo-Json -Depth 5|Set-Content C:\Results\before-upgrade.json
$id=($state.items|Where-Object name -eq 'Alpine.png').id
if(!$id -or !$state.ocrSupported -or $state.items.Count -ne 2){throw 'Expected two indexed baseline images and OCR'}
$null=Request-State shots.favorite @{shotId=$id;enabled=$true}
$null=Request-State collections.create @{name='Regression';shotId=$id}
$null=Request-State shots.app @{shotId=$id;app='Design'}
$null=Request-State exclusions.add @{path="$data\Inbox\Private"}
$null=Request-State ocr.configure @{mode='new'}
$null=Request-State ocr.pause @{paused=$true}
$null=Request-State ocr.enqueue @{shotId=$id}
$old=$agent
"PASS v0.3.6 library populated with ID $id"
Install-TestMsi upgrade candidate
Test-Installed '0.4.0'
if(!$old.HasExited){throw 'Old agent still running'}
if(!(Test-Path $login) -or (Get-Content "$data\theme.txt") -ne 'Dark' -or (Get-Content "$data\thumbnail-size.txt") -ne '310' -or (Get-Content "$data\capture-shortcut.txt") -ne '5'){throw 'Lost preferences'}
'PASS old agent closed, login and preferences preserved'
Open-InstalledAgent
$state=Request-State
$state|ConvertTo-Json -Depth 6|Set-Content C:\Results\after-upgrade.json
$shot=$state.items|Where-Object id -eq $id
if(!$shot.favorite -or $shot.app -ne 'Design' -or $shot.name -ne 'Alpine.png' -or $state.items.Count -ne 1 -or $state.collections[0].shotIds -notcontains $id -or $state.collections[0].name -ne 'Regression'){throw 'Library metadata changed'}
if((Get-FileHash $sample).Hash -ne $before -or (Get-FileHash "$data\Inbox\Private\Orchid.png").Hash -ne (Get-FileHash C:\Tests\fixtures\Orchid.png).Hash){throw 'Source changed'}
'PASS exact IDs, favorite, app label, collection membership, exclusion and original hashes'
$ocr=Request-State ocr.status
if(!$state.ocrSupported -or !$ocr.ocrPaused -or $ocr.mode -ne 'new' -or $ocr.queued -ne 1){throw 'OCR state lost'}
'PASS OCR available, mode, paused state and queued work preserved'
$agent.Kill();$agent.WaitForExit()
Install-TestMsi downgrade baseline
Test-Installed '0.4.0'
