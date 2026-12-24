$ErrorActionPreference='Stop'
if($env:USERNAME -ne 'WDAGUtilityAccount'){throw 'Sandbox only'}
Start-Transcript C:\Results\audit.log
$root='C:\Results'
$hash='B7DD6214B03DC6C5EA70A6B296CCDD0AF7A2DFC9C1042A36B2E3529B980165D3'
foreach($name in 'series','portable','pause','collision','smoke-MSI','smoke-MSIX'){
 $rows=@(Import-Csv "$root\$name.csv")
 $expected=if($name -eq 'series'){100}elseif($name -eq 'collision'){1}else{4}
 if($rows.Count -ne $expected -or !(Select-String -Path "$root\$name.log" -Pattern "DONE \w+ $expected$" -Quiet)){throw "Incomplete $name"}
 if((Get-FileHash "$root\$name.png").Hash -ne $hash){throw "Unexpected pixels $name"}
 foreach($row in $rows){
  if([long]$row.deviceMs+[long]$row.waitMs+[long]$row.copyMs+[long]$row.disposeMs -ne [long]$row.frameMs){throw "Timing $name"}
  if($name -eq 'smoke-MSIX' -and $row.packaged -ne 'True'){throw 'Missing identity'}
 }
 if($expected -eq 4 -and (($rows.trigger -eq 'tray').Count -ne 2 -or ($rows.mode -eq 'cancel').Count -ne 2)){throw "Wrong trial mix $name"}
 Write-Host PASS $name $rows.Count $hash
}
& C:\Input\Verify.ps1 $root series
Stop-Transcript
