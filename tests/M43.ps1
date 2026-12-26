param([string]$BuildFolder="$PSScriptRoot\..\artifacts\M43",[switch]$NoLanguage)
. "$PSScriptRoot\M14.ps1" -BuildFolder $BuildFolder -OrganizerHelpersOnly

function Toggle-OcrOption($label){
    $box=Find-Control CheckBox $label
    $box.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern).Toggle()
    Start-Sleep -Milliseconds 400
}
function Select-OcrMode($name){
    Wait-Check $name {Find-Control RadioButton $name}
    $item=Find-Control RadioButton $name
    $item.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select()
    Click-Button Save
}
try{
    $image=[Drawing.Bitmap]::new(1280,720)
    $g=[Drawing.Graphics]::FromImage($image)
    $font=[Drawing.Font]::new('Segoe UI',32)
    try{
        $g.Clear([Drawing.Color]::White)
        $image.Save("$inbox\Blank.png",[Drawing.Imaging.ImageFormat]::Png)
        $g.DrawString('Search screenshots',$font,[Drawing.Brushes]::Black,30,30)
        $image.Save("$inbox\Sample.png",[Drawing.Imaging.ImageFormat]::Png)
    }finally{$font.Dispose();$g.Dispose();$image.Dispose()}
    Start-Gallery '2 screenshots'
    Find-Tray
    Wait-Check 'First run OCR setup' {Test-GalleryText 'Set up text recognition'}
    Invoke-Button 'Set up text recognition'
    Wait-Check 'Initial consent' {Find-Control RadioButton Off}
    Click-Button Cancel
    if((Invoke-Library ocr.status).mode -ne 'off'){throw 'OCR enabled without consent'}
    Click-Button Settings
    Wait-Check 'OCR settings available' {Find-Control Button 'Choose OCR mode'}
    Click-Button 'Choose OCR mode'
    Select-OcrMode 'New screenshots only'
    Wait-Check 'New images only' {(Invoke-Library ocr.status).mode -eq 'new'}
    Click-Button 'Pause OCR'
    Wait-Check 'OCR paused' {Find-Control Button 'Resume OCR'}
    Click-Button 'Choose OCR mode'
    Select-OcrMode 'All screenshots, including older images'
    Wait-Check 'Backlog shown while paused' {Test-GalleryText '0 of 2 processed'}
    Toggle-OcrOption 'Always show OCR badges'
    Toggle-OcrOption 'Index older screenshots only when idle'
    Toggle-OcrOption 'Pause bulk indexing on battery'
    $state=Invoke-Library ocr.status
    if($state.idleOnly -or $state.pauseOnBattery -or !$state.ocrPaused){throw 'Unexpected scheduling preferences'}
    Click-Button 'Back to gallery'
    Wait-Check 'Queued badge visible' {Test-GalleryText 'OCR · Queued'}
    Invoke-Button 'OCR paused'
    Wait-Check 'Progress opens OCR settings' {Find-Control Button 'Resume OCR'}
    Click-Button 'Resume OCR'
    Wait-Check 'Resume confirmed' {!(Invoke-Library ocr.status).ocrPaused}
    if((Invoke-Library ocr.status).lowPower){
        'INFO low power, prioritizing pending images after resume'
        foreach($shot in (Invoke-Library shots.list).items){
            if((Invoke-Library ocr.get @{shotId=$shot.id}).status -eq 'queued'){
                $null=Invoke-Library ocr.enqueue @{shotId=$shot.id}
            }
        }
    }
    Wait-Check 'OCR completed in Settings' {Test-GalleryText '2 of 2 processed'}
    Click-Button 'Back to gallery'
    if($NoLanguage){
        Wait-Check 'Unavailable language shows failed badge' {Test-GalleryText 'OCR · Recognition failed'}
        if((Invoke-Library ocr.status).failed -ne 2){throw 'Missing failure counts'}
        return
    }
    Wait-Check 'Indexed badge visible' {Test-GalleryText 'OCR · Text indexed'}
    Wait-Check 'Empty badge visible' {Test-GalleryText 'OCR · No text found'}
    Click-Button Settings
    Toggle-OcrOption 'Always show OCR badges'
    Click-Button 'Back to gallery'
    (Find-Control ListItem 'Sample.png').SetFocus()
    Wait-Check 'Keyboard focus reveals badge' {Test-GalleryText 'OCR · Text indexed'}
    Click-Button Settings
    Toggle-OcrOption 'Always show OCR badges'
    Click-Button 'Back to gallery'
    Close-Gallery
    Stop-TestAgent
    Start-Gallery '2 screenshots'
    Find-Tray
    Wait-Check 'Badge survives restart' {Test-GalleryText 'OCR · Text indexed'}
    Click-Button Settings
    Click-Button 'Clear extracted text'
    Click-Button Cancel
    if((Invoke-Library ocr.status).indexed -ne 1){throw 'Cancelled clear removed text'}
    Click-Button 'Clear extracted text'
    Click-Button 'Clear text'
    Wait-Check 'Clear disables OCR' {(Invoke-Library ocr.status).mode -eq 'off'}
    Click-Button 'Back to gallery'
    if((Test-GalleryText 'OCR · Text indexed') -or !(Test-Path "$inbox\Sample.png")){throw 'Clear left badge or lost image'}
    'PASS badge cleared and original preserved'
}finally{try{Close-Gallery}finally{Stop-TestAgent}}
