param([string]$BuildFolder="$PSScriptRoot\..\desktop\bin\x64\Debug\*\win-x64",[switch]$LibraryHelpersOnly)
. "$PSScriptRoot\M11.ps1" -BuildFolder $BuildFolder -TrayHelpersOnly
function Invoke-Library($method='library.snapshot',$params=@{},[switch]$ExpectError){
 $pipe=[IO.Pipes.NamedPipeClientStream]::new('.',$key,[IO.Pipes.PipeDirection]::InOut)
 try{
  $pipe.Connect(5000)
  $writer=[IO.StreamWriter]::new($pipe,[Text.UTF8Encoding]::new($false))
  $writer.WriteLine((@{v=1;id='test';method=$method;params=$params}|ConvertTo-Json -Compress))
  $writer.Flush()
  $reader=[IO.StreamReader]::new($pipe)
  $reply=$reader.ReadLine() | ConvertFrom-Json
  if($ExpectError){if(!$reply.error){throw 'Folder should have been rejected'};return}
  if(!$reply.result){throw "Agent error: $($reply.error.message)"}
  $reply.result
 } finally {$pipe.Dispose()}
}
function Test-GalleryText($text){
 return ((Get-Elements | ForEach-Object {$_.Current.Name}) -contains $text)
}
function Invoke-Button($name){
 $button=Get-Elements | Where-Object {$_.Current.Name -eq $name} | Select-Object -First 1
 $button.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
}
function Connect-FixtureDrive {
 if(Test-Path "$letter\"){throw 'Drive letter no longer free'}
 subst.exe $letter $external.FullName
 if($LASTEXITCODE){throw 'Could not map fixture drive'}
 $script:mapped=$true
}
function Disconnect-FixtureDrive {
 if(!$script:mapped){return}
 if(!(subst.exe | Where-Object { $_.StartsWith($letter) -and $_.EndsWith($external.FullName) })){throw 'Unexpected mapping'}
 subst.exe $letter /D
 if($LASTEXITCODE){throw 'Could not unmap fixture drive'}
 $script:mapped=$false
}
if($LibraryHelpersOnly){return}
$mapped=$false
try{
 Copy-Item "$PSScriptRoot\fixtures\Alpine.png" $inbox
 Start-Gallery '1 screenshot'
 Find-Tray
 if(!(Test-GalleryText 'Add folder')){throw 'Missing folder picker button'}
 $nested=New-Item "$inbox\Nested" -ItemType Directory
 $bytes=[IO.File]::ReadAllBytes("$PSScriptRoot\fixtures\Orchid.png")
 $file="$nested\Partial.png"
 $stream=[IO.File]::Open($file,'Create','Write','None')
 try{
  $stream.Write($bytes,0,100)
  $stream.Flush()
  Start-Sleep -Milliseconds 850
  $stream.Write($bytes,100,$bytes.Length-100)
 }finally{$stream.Dispose()}
 for($i=0;$i -lt 4;$i++){[IO.File]::SetLastWriteTimeUtc($file,[DateTime]::UtcNow)}
 Assert-Gallery '2 screenshots'
 $first=Invoke-Library
 $id=($first.items|Where-Object Name -eq 'Partial.png').id
 if(!$id){throw 'No new row'}
 Rename-Item -LiteralPath $file -NewName 'Renamed.png'
 Wait-Check 'Rename keeps ID after repeated events' {
  $data=Invoke-Library
  $data.items.Count -eq 2 -and ($data.items|Where-Object Name -eq 'Renamed.png').id -eq $id
 }
 if((Get-FileHash "$nested\Renamed.png").Hash -ne (Get-FileHash "$PSScriptRoot\fixtures\Orchid.png").Hash){throw 'Source changed'}
 Invoke-Library roots.add @{path=$nested.FullName} -ExpectError
 Invoke-Library roots.add @{path=$env:SHOTBASE_HOME} -ExpectError
 'PASS overlapping roots rejected'
 $null=Invoke-Library exclusions.add @{path=$nested.FullName}
 Assert-Gallery '1 screenshot'
 $null=Invoke-Library exclusions.remove @{path=$nested.FullName}
 Assert-Gallery '2 screenshots'
 Invoke-Tray 6
 Wait-Check 'Tray pause propagated to UI' { (Test-GalleryText 'Resume') -and (Test-GalleryText 'Paused') }
 $null=Invoke-Library exclusions.add @{path=$nested.FullName}
 Assert-Gallery '1 screenshot'
 $null=Invoke-Library exclusions.remove @{path=$nested.FullName}
 Copy-Item "$PSScriptRoot\fixtures\Dusk.jpg" $inbox
 Start-Sleep -Seconds 1
 if((Invoke-Library).items.Count -ne 1){throw 'Indexed while paused'}
 Invoke-Button 'Resume'
 Assert-Gallery '3 screenshots'
 Close-Gallery
 Copy-Item "$PSScriptRoot\fixtures\Mint.jpeg" $inbox
 Wait-Check 'Watcher adds file while UI is closed, no manual scan' {(Invoke-Library).items.Count -eq 4}
 $external=New-Item "$env:SHOTBASE_HOME-drive" -ItemType Directory
 $folder=New-Item "$external\Screens" -ItemType Directory
 Copy-Item "$PSScriptRoot\fixtures\Alpine.png" $folder
 $letter=90..68 | ForEach-Object {"$([char]$_):"} | Where-Object {$_ -notin [IO.DriveInfo]::GetDrives().Name.TrimEnd('\')} | Select-Object -First 1
 if(!$letter){throw 'No free test drive letter'}
 Connect-FixtureDrive
 $path="$letter\Screens"
 $data=Invoke-Library roots.add @{path=$path}
 if($data.items.Count -ne 5){throw 'Same filename in second folder not indexed'}
 Disconnect-FixtureDrive
 Wait-Check 'Disconnected volume preserves rows and previews' {
  $data=Invoke-Library
  $data.offline -contains $path -and $data.items.Count -eq 5 -and @(Get-ChildItem "$env:SHOTBASE_HOME\cache\*.png").Count -eq 5
 }
 Start-Gallery '5 screenshots'
 Wait-Check 'Offline folder offers Retry' { Test-GalleryText 'Retry' }
 Invoke-Button Settings
 Wait-Check 'Offline root disabled in Settings' {
  (Test-GalleryText 'Offline · 1 screenshot') -and (Get-Elements | Where-Object {$_.Current.Name -eq 'Folders in Screens' -and !$_.Current.IsEnabled})
 }
 Copy-Item "$PSScriptRoot\fixtures\Orchid.png" $folder
 Connect-FixtureDrive
 Wait-Check 'Reconnect reconciles missed change' {
  $data=Invoke-Library
  !$data.offline.Count -and $data.items.Count -eq 6
 }
 Wait-Check 'Reconnected root enabled' {
  (Test-GalleryText 'Active · 2 screenshots') -and (Get-Elements | Where-Object {$_.Current.Name -eq 'Folders in Screens' -and $_.Current.IsEnabled})
 }
 Invoke-Button 'Back to gallery'
 Assert-Gallery '6 screenshots'
 $null=Invoke-Library roots.remove @{path=$path}
 if(@(Get-ChildItem $folder).Count -ne 2){throw 'Original removed'}
 Disconnect-FixtureDrive
 Assert-Gallery '4 screenshots'
 # Remove only this fixture's icon. A change via IPC must re-register it immediately.
 if(![TrayTest]::Icon($tray,2)){throw 'Failed to remove fixture tray icon'}
 Invoke-Button 'Pause'
 Wait-Check 'UI pause persisted' { (Invoke-Library).paused }
 Wait-Check 'Gallery pause refreshed Shell icon' { [TrayTest]::Icon($tray,1) }
 Send-Tray 32769 1 517
 try {
  Wait-Check 'Tray reports Paused' { [TrayTest]::Menu($agent.ProcessId) -like '*|Paused|Resume Monitoring|*' }
 } finally { Send-Tray 31 0 0 }
 Invoke-Tray 5
 Wait-Check 'Quit while paused' { $ui.HasExited -and !(Get-TestAgent) }
 Start-Gallery '4 screenshots'
 Find-Tray
 Wait-Check 'Pause survives agent restart' { (Test-GalleryText 'Resume') -and (Test-GalleryText 'Paused') }
 Invoke-Tray 6
 Wait-Check 'Tray resume' { (Test-GalleryText 'Pause') -and (Test-GalleryText 'Active') }
 Invoke-Tray 5
 Wait-Check 'Clean exit' { $ui.HasExited -and !(Get-TestAgent) }
}finally{
 try{ Disconnect-FixtureDrive } finally {try{Close-Gallery}finally{Stop-TestAgent}}
}
