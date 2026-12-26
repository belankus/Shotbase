param([string]$BuildFolder="$PSScriptRoot\..\artifacts\M44",[switch]$TestClipboard,[switch]$NoLanguage)
. "$PSScriptRoot\M14.ps1" -BuildFolder $BuildFolder -OrganizerHelpersOnly
function Read-PreviewText {
    $field=Find-Control Edit 'Recognized text'
    if(!$field){return ''}
    $field.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value
}
function Test-PreviewMessage($pattern){
    Get-Elements | Where-Object {$_.Current.AutomationId -eq 'OcrPreviewStatus' -and $_.Current.Name -match $pattern}
}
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
    $before=Get-Hashes
    Start-Gallery '2 screenshots'
    Find-Tray
    Open-Image 'Sample.png'
    Wait-Check 'Recognition off by default' {Test-PreviewMessage 'recognition is off'}
    Click-Button 'Set up text recognition'
    Wait-Check 'Consent from preview' {Find-Control RadioButton 'New screenshots only'}
    (Find-Control RadioButton 'New screenshots only').GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select()
    Click-Button Save
    Wait-Check 'Manual extraction available' {Find-Control Button 'Extract text'}
    Click-Button 'Extract text'
    $sampleId=((Invoke-Library shots.list).items | Where-Object name -eq 'Sample.png').id
    if($NoLanguage){
        Wait-Check 'Missing language reported in preview' {Test-PreviewMessage 'No supported Windows OCR language'}
        Wait-Check 'Retry available' {Find-Control Button 'Retry OCR'}
        if((Invoke-Library ocr.get @{shotId=$sampleId}).error -ne 'language_unavailable'){throw 'Wrong error'}
        if(Find-Control Button 'Copy text'){throw 'Unexpected stale OCR output'}
        return
    }
    Wait-Check 'Recognition result' {
        $sample=Invoke-Library ocr.get @{shotId=$sampleId}
        if($sample.status -eq 'failed'){throw "Windows OCR failed: $($sample.error)"}
        $sample.status -eq 'indexed'
    }
    (Invoke-Library ocr.get @{shotId=$sampleId}) | ConvertTo-Json -Compress
    Wait-Check 'Multiline OCR preview' {(Read-PreviewText) -match 'Search screenshots[\r\n]+Project notes'}
    Wait-Check 'Windows engine displayed' {Test-PreviewMessage 'Windows OCR'}
    Wait-Check 'Copy text action available' {Find-Control Button 'Copy text'}
    if($TestClipboard){
        Add-Type -AssemblyName System.Windows.Forms
        if($null -eq [Windows.Forms.Clipboard]::GetDataObject()){
            Click-Button 'Copy text'
            Wait-Check 'Copied multiline text' {([Windows.Forms.Clipboard]::GetText() -replace '\r','') -eq "Search screenshots`nProject notes"}
            if(([Windows.Forms.Clipboard]::GetText() -replace '\r','') -eq "Search screenshots`nProject notes"){[Windows.Forms.Clipboard]::Clear()}
        }else{'SKIP clipboard already occupied'}
    }
    $id=((Invoke-Library shots.list).items|Where-Object name -eq 'Sample.png').id
    $null=Invoke-Library ocr.pause @{paused=$true}
    Click-Button 'Run OCR again'
    Wait-Check 'Rerun queued while paused' {Test-PreviewMessage 'OCR paused'}
    if((Read-PreviewText) -notmatch 'Project notes'){throw 'Lost prior text during rerun'}
    $null=Invoke-Library ocr.pause @{paused=$false}
    Wait-Check 'Rerun finished' {(Invoke-Library ocr.get @{shotId=$id}).status -eq 'indexed'}
    $direction=if((Find-Control Button Next).Current.IsEnabled){'Next'}else{'Previous'}
    $reverse=if($direction -eq 'Next'){'Previous'}else{'Next'}
    Click-Button $direction
    Wait-Check 'New image has no stale text' {(Find-Control Button 'Extract text') -and !(Read-PreviewText)}
    Click-Button 'Extract text'
    Wait-Check 'Empty OCR result' {Test-PreviewMessage 'No text found'}
    if(Find-Control Button 'Copy text'){throw 'Unexpected copy button'}
    Click-Button $reverse
    Wait-Check 'Saved OCR after navigation' {(Read-PreviewText) -match 'Project notes'}
    Click-Button Back
    Close-Gallery
    Stop-TestAgent
    Start-Gallery '2 screenshots'
    Find-Tray
    Open-Image 'Sample.png'
    Wait-Check 'OCR survives restart' {(Read-PreviewText) -match 'Project notes'}
    if((Get-Hashes) -ne $before){throw 'Images changed'}
    'PASS originals unchanged'
}finally{try{Close-Gallery}finally{Stop-TestAgent}}
