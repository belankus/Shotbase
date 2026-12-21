param([string]$BuildFolder="$PSScriptRoot\..\artifacts\M45")
. "$PSScriptRoot\M14.ps1" -BuildFolder $BuildFolder -OrganizerHelpersOnly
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
    Wait-Check 'Recognition off by default' {Find-Control Button 'Set up text recognition'}
    Click-Button 'Set up text recognition'
    Wait-Check 'Consent from preview' {Find-Control RadioButton 'New screenshots only'}
    (Find-Control RadioButton 'New screenshots only').GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select()
    Click-Button Save
    Wait-Check 'Manual extraction available' {Find-Control Button 'Extract text'}
    Click-Button 'Extract text'
    $id=((Invoke-Library shots.list).items|Where-Object name -eq 'Sample.png').id
    Wait-Check 'Indexed' {(Invoke-Library ocr.get @{shotId=$id}).status -eq 'indexed'}
    Click-Button Back
    Set-Text 'Search filenames' 'scree'
    Check-Only 'Sample.png'
    Set-Text 'Search filenames' 'Sample proj'
    Check-Only 'Sample.png'
    Set-Text 'Search filenames' 'Blank proj'
    Check-Status 'No matches'
    Click-Button 'Quick Search'
    Wait-Check 'Quick query' {Find-Control Edit 'Quick Search query'}
    Set-Text 'Quick Search query' 'notes'
    Wait-Check 'Excerpt' {Get-Elements | Where-Object {$_.Current.Name -like 'Sample.png*Project notes*'}}
    Click-Button 'Show in gallery'
    Check-Only 'Sample.png'
    Click-Button 'Clear filters'
    Check-Status '2 screenshots'
    Invoke-Tray 8
    Wait-Check 'Tray query' {Find-Control Edit 'Quick Search query'}
    Set-Text 'Quick Search query' 'proj'
    Wait-Check 'Tray result' {Get-Elements | Where-Object {$_.Current.Name -like 'Sample.png*Project notes*'}}
    (Find-Control Edit 'Quick Search query').SetFocus()
    [TestWindow]::Key($ui.MainWindowHandle,13)
    Wait-Check 'Correct preview' {Find-Control Edit 'Recognized text'}
    if((Get-Hashes) -ne $before){throw 'Images changed'}
    'PASS originals unchanged'
}finally{try{Close-Gallery}finally{Stop-TestAgent}}
