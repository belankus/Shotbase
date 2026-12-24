param([Parameter(Mandatory)][string]$Results,[string]$Run='series')
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Drawing
$png=[Drawing.Bitmap]::new((Resolve-Path "$Results\$Run.png").Path)
try{
 if($png.Width -ne 256 -or $png.Height -ne 192){throw 'Invalid crop size'}
 foreach($y in 0..191){
  foreach($x in 0..255){
   $c=$png.GetPixel($x,$y)
   if($c.R -ne $x -or $c.G -ne $y -or $c.B -ne ($x -bxor $y) -or $c.A -ne 255){throw "Mismatch $x,$y"}
  }
 }
 'PASS 49,152 pixels, 256x192'
}finally{$png.Dispose()}
$rows=Import-Csv "$Results\$Run.csv"
if($rows.Count -ne 100 -or ($rows.mode -eq 'cancel').Count -ne 50){throw 'Incomplete series'}
if(!(Select-String -Path "$Results\$Run.log" -Pattern 'DONE Portable 100' -Quiet)){throw 'Missing completion'}
function Get-Percentile($group,$property,$p){
 $values=@($group | ForEach-Object {[double]$_.$property} | Sort-Object)
 $values[[Math]::Ceiling($values.Count*$p)-1]
}
foreach($i in 1..100){
 $row=$rows[$i-1]
 if([int]$row.iteration -ne $i -or $row.trigger -ne 'hotkey' -or
   [int]$row.startupMs+[int]$row.frameMs+[int]$row.previewMs -ne [int]$row.readyMs -or
   [int]$row.exitMs -lt [int]$row.readyMs){throw "Invalid timing $i"}
}
 $missed=$false
foreach($i in 1,0){
 $set=@($rows|Where-Object {[int]$_.iteration%2 -eq $i})
 $limit=if($i){1500}else{700}
 if((Get-Percentile $set readyMs 0.95) -gt $limit){$missed=$true}
 [pscustomobject]@{
  class=if($i){'first after tray startup'}else{'repeat'}
  n=$set.Count
  p50=Get-Percentile $set readyMs 0.5
  p95=Get-Percentile $set readyMs 0.95
  startupP95=Get-Percentile $set startupMs 0.95
  captureP95=Get-Percentile $set frameMs 0.95
  initP95=Get-Percentile $set deviceMs 0.95
  waitP95=Get-Percentile $set waitMs 0.95
  copyP95=Get-Percentile $set copyMs 0.95
  disposeP95=Get-Percentile $set disposeMs 0.95
  previewP95=Get-Percentile $set previewMs 0.95
  exitP95=Get-Percentile $set exitMs 0.95
  maxPeakMiB=[Math]::Round((Get-Percentile $set peakWS 1)/1MB,2)
  maxPrivateMiB=[Math]::Round((Get-Percentile $set privateBytes 1)/1MB,2)
 }|Format-List
}

if($missed){throw "Latency exceeded G1 budget"}
"PASS G1 Sandbox latency"
