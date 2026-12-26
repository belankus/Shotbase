param([string]$BuildFolder="$PSScriptRoot\..\artifacts\M46",[switch]$Dense,[switch]$InstalledRuntime,[switch]$DirectEnhanced,[switch]$TestClipboard)
. "$PSScriptRoot\M14.ps1" -BuildFolder $BuildFolder -OrganizerHelpersOnly
$previousPython=$env:SHOTBASE_ENHANCED_PYTHON
if($InstalledRuntime){$env:SHOTBASE_ENHANCED_PYTHON=$null}
else{$env:SHOTBASE_ENHANCED_PYTHON=(Resolve-Path "$PSScriptRoot\..\artifacts\ocr-env\Scripts\python.exe").Path}
try{
    $image=[Drawing.Bitmap]::new(1280,720)
    $g=[Drawing.Graphics]::FromImage($image)
    $font=[Drawing.Font]::new('Segoe UI',32)
    try{
        $g.Clear([Drawing.Color]::White)
        $image.Save("$inbox\Blank.png",[Drawing.Imaging.ImageFormat]::Png)
        $g.DrawString('Search screenshots',$font,[Drawing.Brushes]::Black,30,30)
        $g.DrawString('Project notes',$font,[Drawing.Brushes]::Black,30,115)
        $image.Save("$inbox\Sample.png",[Drawing.Imaging.ImageFormat]::Png)
    }finally{$font.Dispose();$g.Dispose();$image.Dispose()}
    if($Dense){Copy-Item "$PSScriptRoot\..\artifacts\ocr-comparison\dense-light.png" "$inbox\Sample.png" -Force}
    $before=Get-Hashes
    Start-Gallery '2 screenshots'
    Find-Tray
    Open-Image 'Sample.png'
    Wait-Check 'Recognition off by default' {Find-Control Button 'Set up text recognition'}
    Click-Button 'Set up text recognition'
    Wait-Check 'Consent from preview' {Find-Control RadioButton 'New screenshots only'}
    (Find-Control RadioButton 'New screenshots only').GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select()
    Click-Button Save
    Wait-Check 'Manual extraction available' {Find-Control Button 'Extract text'}
    $id=((Invoke-Library shots.list).items|Where-Object name -eq 'Sample.png').id
    if(!$DirectEnhanced){
        Click-Button 'Extract text'
        Wait-Check 'Indexed' {(Invoke-Library ocr.get @{shotId=$id}).status -eq 'indexed'}
    }
    Wait-Check 'Enhanced available' {Find-Control Button 'Enhanced OCR'}
    $baseline=(Get-Process -Id $agent.ProcessId).WorkingSet64
    $peak=0
    $timer=[Diagnostics.Stopwatch]::StartNew()
    Click-Button 'Enhanced OCR'
    do {
        $workers=Get-CimInstance Win32_Process -Filter "Name='python.exe'" -Property ParentProcessId,ProcessId,WorkingSetSize
        $roots=@($workers | Where-Object ParentProcessId -eq $agent.ProcessId)
        $bytes=0
        foreach($worker in $workers){
            if($worker.ParentProcessId -eq $agent.ProcessId -or $worker.ParentProcessId -in $roots.ProcessId){
                $bytes+=[long]$worker.WorkingSetSize
            }
        }
        $peak=[Math]::Max([long]$peak,[long]$bytes)
        Start-Sleep -Milliseconds 100
        $row=Invoke-Library ocr.get @{shotId=$id}
    }while($row.status -in 'processing','queued' -and $timer.Elapsed.TotalSeconds -lt 100)
    "Worker sampled peak {0:N1} MiB, elapsed {1:N1}s, agent before {2:N1} MiB after {3:N1} MiB" -f ($peak/1MB),$timer.Elapsed.TotalSeconds,($baseline/1MB),((Get-Process -Id $agent.ProcessId).WorkingSet64/1MB)
    if($row.engine -ne 'paddle/v5-latin' -or $row.text -notmatch 'Project (notes|planning)' -or !$peak){throw "Enhanced failed $($row.error)"}
    Wait-Check 'Paddle preview' {Get-Elements | Where-Object {$_.Current.Name -like 'PaddleOCR Mobile*'}}
    Wait-Check 'Worker exited' {!(Get-CimInstance Win32_Process -Filter "Name='python.exe' AND ParentProcessId=$($agent.ProcessId)")}
    Wait-Check 'Copy text available' {Find-Control Button 'Copy text'}
    if($TestClipboard){
        Add-Type -AssemblyName System.Windows.Forms
        if($env:USERNAME -ne 'WDAGUtilityAccount' -or $env:SHOTBASE_PRIVATE_TEST_CLIPBOARD -ne '1'){
            throw 'Copy test requires an isolated guest clipboard'
        }
        [Windows.Forms.Clipboard]::SetText('OCR clipboard sentinel')
        if([Windows.Forms.Clipboard]::GetText() -ne 'OCR clipboard sentinel'){throw 'Guest clipboard unavailable'}
        Click-Button 'Copy text'
        Wait-Check 'Enhanced text copied' {[Windows.Forms.Clipboard]::GetText() -match 'Project notes'}
        [Windows.Forms.Clipboard]::Clear()
    }
    Click-Button Back
    Set-Text 'Search filenames' 'proj'
    Check-Only 'Sample.png'
    if((Get-Hashes) -ne $before){throw 'Images changed'}
    'PASS originals unchanged'
}finally{
    $env:SHOTBASE_ENHANCED_PYTHON=$previousPython
    try{Close-Gallery}finally{Stop-TestAgent}
}
