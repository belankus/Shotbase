param([string]$BuildFolder="$PSScriptRoot\..\desktop\bin\x64\Debug\*\win-x64")
. "$PSScriptRoot\M11.ps1" -BuildFolder $BuildFolder -TrayHelpersOnly
$env:SHOTBASE_TEST_NOW='2026-12-18T01:00:00Z'
$env:SHOTBASE_TEST_ZONE='UTC'
function Add-Image($name,$utc){
 $target=Join-Path $inbox $name
 Copy-Item "$PSScriptRoot\fixtures\Alpine.png" $target
 [IO.File]::SetCreationTimeUtc($target,[DateTimeOffset]::Parse($utc).UtcDateTime)
}
function Names { Get-Elements | ForEach-Object {$_.Current.Name} }
function Items { Get-Elements | Where-Object {$_.Current.ControlType -eq [Windows.Automation.ControlType]::ListItem} }
function Press([int]$keyCode){[TestWindow]::Key($ui.MainWindowHandle,$keyCode);Start-Sleep -Milliseconds 250}
function Verify-Preview($file){
 Wait-Check "Preview $file" {
  $names=Names
  ($names -contains '800 × 450 px') -and ($names -contains 'Estimated from file creation time') -and
   (Get-Elements | Where-Object {$_.Current.AutomationId -eq 'FileNameText' -and $_.Current.Name -eq $file})
 }
}
function Check-Calendar {
 $names=Names
 $labels=@($names | Where-Object {$_ -in 'Today','Yesterday'} | Select-Object -Unique)
 if(($labels -join ',') -ne 'Today,Yesterday' -or $names -notcontains '00:01' -or $names -notcontains '23:59'){throw "Bad labels: $names"}
 $visible=@(Items)
 if($visible[0].Current.Name -ne 'Latest.png' -or $visible[1].Current.Name -ne 'Earlier.png'){throw 'Bad order'}
 'PASS Local midnight and newest first'
 Wait-Check 'Thumbnail actually decoded' {
  $pic=Get-Elements | Where-Object {$_.Current.Name -eq 'Latest.png' -and $_.Current.ControlType -eq [Windows.Automation.ControlType]::Image} | Select-Object -First 1
  if($pic.Current.HelpText -like 'Preview unavailable*'){throw $pic.Current.HelpText}
  $pic.Current.HelpText -match '^Preview [1-9][0-9]* × [1-9][0-9]*$'
 }
 $visible[0].SetFocus()
 Press 13
 Verify-Preview 'Latest.png'
 Press 39
 Verify-Preview 'Earlier.png'
 Press 37
 Verify-Preview 'Latest.png'
 Press 27
 Wait-Check 'Esc restores original focus' { [Windows.Automation.AutomationElement]::FocusedElement.Current.Name -eq 'Latest.png' }
}
try{
 Add-Image 'Latest.png' '2026-12-18T00:01Z'
 Add-Image 'Earlier.png' '2026-12-17T23:59Z'
 Add-Image 'Archive.png' '2026-12-08T01:00Z'
 Start-Gallery '3 screenshots'
 Check-Calendar
 Close-Gallery
 $env:SHOTBASE_TEST_ZONE='SE Asia Standard Time'
 Start-Gallery '3 screenshots'
 $names=Names
 if($names -contains 'Yesterday' -or $names -notcontains '07:01' -or $names -notcontains '06:59'){throw "Local timezone mismatch $names"}
 'PASS UTC+7 regroups both images under Today'
 Close-Gallery
 foreach($scale in 125,200){
  $env:SHOTBASE_TEST_SCALE="$scale"
  $env:SHOTBASE_TEST_THEME=if($scale -eq 125){'Light'}else{'Dark'}
  Start-Gallery '3 screenshots'
  $tiles=@(Items)
  $sameRow=$tiles[0].Current.BoundingRectangle.Top -eq $tiles[1].Current.BoundingRectangle.Top
  if($sameRow -ne ($scale -eq 125)){throw "Incorrect column count at $scale"}
  $tiles[0].SetFocus()
  Press 13
  Wait-Check 'Compact preview' { (Names) -contains 'Details' }
  $details=Get-Elements | Where-Object {$_.Current.Name -eq 'Details'} | Select-Object -First 1
  $details.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
  Verify-Preview 'Latest.png'
  Press 27
  Wait-Check 'Compact Esc' { [Windows.Automation.AutomationElement]::FocusedElement.Current.Name -eq 'Latest.png' }
  Close-Gallery
 }
 $env:SHOTBASE_TEST_SCALE=''
 $env:SHOTBASE_TEST_THEME=''
 Stop-TestAgent
 $env:SHOTBASE_TEST_ZONE='UTC'
 $tiny=[System.Drawing.Bitmap]::new(160,90)
 try{
  foreach($n in 1..52){
   $file=Join-Path $inbox ("Tile-{0:00}.png" -f $n)
   $tiny.Save($file,[System.Drawing.Imaging.ImageFormat]::Png)
   [IO.File]::SetCreationTimeUtc($file,[DateTimeOffset]::Parse('2026-12-18T00:30Z').UtcDateTime.AddSeconds($n))
  }
 }finally{$tiny.Dispose()}
 $script:ui=Start-Process $exe -PassThru
 Wait-Check 'Large group indexed' { (Names) -contains '55 screenshots' }
 Wait-Check 'First viewport loaded' {
   Get-Elements|Where-Object {$_.Current.Name -eq 'Tile-52.png' -and $_.Current.HelpText -like 'Preview *'}
 }
 $decoded=@(Get-Elements|Where-Object {$_.Current.HelpText -like 'Preview *'}).Count
 if($decoded -ge 55){throw 'All offscreen images loaded at startup'}
 "PASS $decoded realized previews out of 55"
 $list=Get-Elements | Where-Object {$_.Current.AutomationId -eq 'Shots'} | Select-Object -First 1
 $scroll=$list.GetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern)
 $scroll.SetScrollPercent(-1,52)
 Start-Sleep -Milliseconds 700
 $viewport=$list.Current.BoundingRectangle
 $first=Items | Where-Object {
   $rect=$_.Current.BoundingRectangle
   $rect.Top -gt $viewport.Top+70 -and $rect.Bottom -lt $viewport.Bottom -and $_.Current.Name -like 'Tile-*'
 } | Select-Object -First 1
 if(!$first){throw 'No tile at midpoint'}
 $first.SetFocus()
 Start-Sleep -Milliseconds 200
 $origin=$first.Current.Name
 $before=$scroll.Current.VerticalScrollPercent
 if($before -lt 15){throw 'Not scrolled'}
 Press 13
 Wait-Check 'Full preview at midpoint' { (Names) -contains '160 × 90 px' }
 Press 39
 Press 27
 Wait-Check 'Esc restores scrolled item' { [Windows.Automation.AutomationElement]::FocusedElement.Current.Name -eq $origin }
 $after=$scroll.Current.VerticalScrollPercent
 if([Math]::Abs($before-$after) -gt 0.5){throw "Scroll changed $before -> $after"}
 "PASS scroll $before -> $after"
 Close-Gallery
}finally{try{Close-Gallery}finally{Stop-TestAgent}}
