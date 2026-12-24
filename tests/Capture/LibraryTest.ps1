$ErrorActionPreference='Stop'
if($env:USERNAME -ne 'WDAGUtilityAccount' -or !(Test-Path C:\G1\Pattern.exe)){throw 'Prepared guest only'}
$base="C:\G1\Library-$([DateTime]::UtcNow.Ticks)"
New-Item $base -ItemType Directory|Out-Null
New-Item "$base\capture-preview.enabled" -ItemType File|Out-Null
$env:SHOTBASE_HOME=$base
$env:SHOTBASE_LIBRARY_TEST='1'
$hash=[BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($base))).Replace('-','').Substring(0,16)
$key="Shotbase-$([Security.Principal.WindowsIdentity]::GetCurrent().User.Value)-$hash"
function Read-Library($method='library.snapshot',$params=@{}) {
 $pipe=New-Object IO.Pipes.NamedPipeClientStream('.', $key,[IO.Pipes.PipeDirection]::InOut)
 try{
  $pipe.Connect(5000)
  $writer=New-Object IO.StreamWriter($pipe)
  $writer.WriteLine((@{v=1;id='g3';method=$method;params=$params}|ConvertTo-Json -Compress))
  $writer.Flush()
  $reader=New-Object IO.StreamReader($pipe)
  $reply=$reader.ReadLine() | ConvertFrom-Json
  if($reply.error){throw ($reply.error|ConvertTo-Json -Compress)}
  $reply.result
 }finally{$pipe.Dispose()}
}
$agent=Start-Process C:\G1\AppC\shotbase-agent.exe -WindowStyle Hidden -WorkingDirectory $base -ArgumentList "$key --tray" -PassThru
try{
 Start-Sleep 2
 (Read-Library)|ConvertTo-Json -Depth 6|Set-Content C:\Results\before.json
 $dest=Join-Path ([Environment]::GetFolderPath('MyPictures')) 'Screenshots\Shotbase'
 $state=Read-Library
 if(!$state.contextEnabled -or $dest -notin $state.roots){throw 'Initial settings mismatch'}
 $prior=@(Get-ChildItem "$dest\*.png" -ErrorAction SilentlyContinue).FullName
 & C:\Input\EditorTest.ps1
 Start-Sleep 4
 $lib=Read-Library
 $lib|ConvertTo-Json -Depth 6|Set-Content C:\Results\after.json
 $files=@(Get-ChildItem "$dest\*.png"|Where-Object {$_.FullName -notin $prior}|Sort-Object CreationTime)
 if($files.Count -ne 2){throw "Expected 2 files, got $($files.Count)"}
 if((Get-FileHash $files[0].FullName).Hash -ne (Get-FileHash C:\Results\export.png).Hash){throw 'PNG mismatch'}
 foreach($file in $files){
  if($file.Name -notmatch '^Shotbase_\d{4}-\d{2}-\d{2}_\d{6}_[0-9A-F]{8}\.png$'){throw "Unexpected capture name $($file.Name)"}
  if(@($lib.items|Where-Object {$_.path -eq $file.FullName}).Count -ne 1){throw 'Index mismatch'}
 }
 if(Get-ChildItem "$dest\*.shotbase-tmp"){throw 'Temporary file left'}
 function Assert-Locked($path){
  try{Read-Library 'roots.remove' @{path=$path}|Out-Null;throw 'Unexpected removal'}
  catch{if($_ -notmatch 'Change the capture folder first'){throw}}
 }
 Assert-Locked $dest
 $other="C:\G1\New-$([DateTime]::UtcNow.Ticks)"
 New-Item $other -ItemType Directory|Out-Null
 $state=Read-Library 'capture.destination' @{path=$other}
 if($other -notin $state.roots){throw 'New destination not monitored'}
 Assert-Locked $other
 $state=Read-Library 'roots.remove' @{path=$dest}
 if($dest -in $state.roots){throw 'Previous folder still locked'}
 $state=Read-Library 'capture.destination' @{path=''}
 if($dest -notin $state.roots){throw 'Default not restored'}
 Assert-Locked $dest
 'PASS app context, default folder, two PNGs, matching Save As, one entry per file, locked destination, switch, removal and reset'|Set-Content C:\Results\library.log
}catch{$_|Out-String|Set-Content C:\Results\library.log;throw}
finally{if(!$agent.HasExited){$agent.Kill()}}
