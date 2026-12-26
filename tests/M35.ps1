param([string]$BuildFolder="$PSScriptRoot\..\desktop\bin\x64\Debug\*\win-x64")
. "$PSScriptRoot\M14.ps1" -BuildFolder $BuildFolder -OrganizerHelpersOnly
try {
    Copy-Item "$PSScriptRoot\fixtures\Alpine.png" "$inbox\Example.png"
    Start-Gallery '1 screenshot'
    Find-Tray
    $null=Invoke-Library context.configure @{enabled=$false;excludedApps=''}
    Click-Button Settings
    Wait-Check 'Scan completed' {(Find-Control Button 'Refresh app icons').Current.IsEnabled}
    $status=Get-Elements | Where-Object {$_.Current.AutomationId -eq 'CatalogStatus'} | Select-Object -First 1
    "$($status.Current.Name) $($status.Current.HelpText)"
    $apps=(Invoke-Library catalog.get).apps
    $edge=$apps | Where-Object id -eq MSEdge
    if(!$edge -or !($apps | Where-Object id -like '*!*')){throw 'Expected desktop Edge and packaged apps'}
    if($apps | Where-Object {($_.name+$_.exe+$_.id) -match '[/\\]'}){throw 'Path stored'}
    if((Invoke-Library).contextEnabled -or (Invoke-Library).items[0].app){throw 'Unexpected attribution'}
    Click-Button 'Back to gallery'
    Open-Image 'Example.png'
    Click-Button 'Edit app'
    Set-Text 'Application name' 'msedge.exe'
    Click-Button "Choose $($edge.name)"
    Set-Text 'Application name' 'My browser'
    Click-Button Save
    Wait-Check 'Manual label' {Find-Control Text 'My browser · Manual'}
    $iconHash=[BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes('MSEDGE'))).Replace('-','')
    $png="$env:SHOTBASE_HOME\icons\32\$iconHash.png"
    Wait-Check 'Cache on disk' {Test-Path $png}
    Wait-Check 'Inspector icon' {Find-Control Image 'App icon: My browser'}
    Click-Button Back
    Wait-Check 'Sidebar and thumbnail' {@(Get-Elements | Where-Object {$_.Current.Name -eq 'App icon: My browser'}).Count -ge 2}
    Close-Gallery
    Stop-TestAgent
    Start-Gallery '1 screenshot'
    Find-Tray
    Wait-Check 'Persistent mapping' {(Invoke-Library catalog.get).mappings[0].id -eq 'MSEdge'}
    Click-Button Settings
    Wait-Check 'Ready' {(Find-Control Button 'Refresh app icons').Current.IsEnabled}
    $old="$env:SHOTBASE_HOME\icons\32\$('A'*64).png"
    Copy-Item $png $old
    Click-Button 'Refresh app icons'
    Wait-Check 'Prune' {!(Test-Path $old) -and (Test-Path $png)}
    Click-Button 'Back to gallery'
    Open-Image 'Example.png'
    Click-Button 'Edit app'
    Click-Button 'Use automatic icon'
    Click-Button Save
    Wait-Check 'Reset mapping' {!((Invoke-Library catalog.get).mappings.Count)}
    $packaged=$apps | Where-Object id -like '*WindowsCalculator*!*' | Select-Object -First 1
    if(!$packaged){$packaged=$apps | Where-Object id -like '*!*' | Select-Object -First 1}
    Click-Button 'Edit app'
    Set-Text 'Application name' $packaged.id
    Click-Button "Choose $($packaged.name)"
    Click-Button Save
    $appHash=[BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($packaged.id.ToUpperInvariant()))).Replace('-','')
    Wait-Check 'Packaged app icon' {Test-Path "$env:SHOTBASE_HOME\icons\32\$appHash.png"}
    $image=[Drawing.Image]::FromFile("$env:SHOTBASE_HOME\icons\32\$appHash.png")
    try{if($image.Width -ne 32 -or $image.Height -ne 32){throw 'Incorrect PNG size'}}finally{$image.Dispose()}
} finally {try{Close-Gallery}finally{Stop-TestAgent}}
