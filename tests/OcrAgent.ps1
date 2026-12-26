param([switch]$Battery,[switch]$NoLanguage,[string]$Agent="$PSScriptRoot\..\engine\target\ocr\debug\shotbase-agent.exe",
      [ValidateSet('Store','Desktop')][string]$Edition)
$ErrorActionPreference='Stop'
$exe=(Resolve-Path $Agent).Path
$token="Shotbase-Ocr-$([guid]::NewGuid())"
$dir=New-Item -ItemType Directory "$PSScriptRoot\.runs\$token"
$inbox=New-Item -ItemType Directory "$dir\Inbox"
Add-Type -AssemblyName System.Drawing
function New-OcrSample($name,$text){
    $image=[Drawing.Bitmap]::new(900,160)
    $g=[Drawing.Graphics]::FromImage($image)
    $font=[Drawing.Font]::new('Segoe UI',32)
    try{
        $g.Clear([Drawing.Color]::White)
        $g.DrawString($text,$font,[Drawing.Brushes]::Black,30,30)
        $image.Save("$inbox\$name.png",[Drawing.Imaging.ImageFormat]::Png)
    }finally{$font.Dispose();$g.Dispose();$image.Dispose()}
}
function Invoke-OcrTest($method,$data=@{}){
    $pipe=[IO.Pipes.NamedPipeClientStream]::new('.',$token,[IO.Pipes.PipeDirection]::InOut)
    try{
        $pipe.Connect(10000)
        $w=[IO.StreamWriter]::new($pipe,[Text.UTF8Encoding]::new($false))
        $w.WriteLine((@{v=1;id=1;method=$method;params=$data}|ConvertTo-Json -Compress))
        $w.Flush()
        $read=[IO.StreamReader]::new($pipe).ReadLineAsync()
        if(!$read.Wait(15000)){throw "Timeout $method"}
        $reply=$read.Result|ConvertFrom-Json
        if($reply.error){throw $reply.error.message}
        $reply.result
    }finally{$pipe.Dispose()}
}
function Wait-OcrText($id,$pattern){
    $power=Invoke-OcrTest ocr.status
    if($power.lowPower -and (Invoke-OcrTest ocr.get @{shotId=$id}).status -eq 'queued'){
        "INFO low power, prioritizing queued sample $id manually"
        $null=Invoke-OcrTest ocr.enqueue @{shotId=$id}
    }
    foreach($i in 1..100){
        $row=Invoke-OcrTest ocr.get @{shotId=$id}
        if($row.status -eq 'failed'){throw $row.error}
        if($row.status -eq 'indexed' -and $row.text -match $pattern){
            "PASS $id $($row.engine) $($row.text)"
            return
        }
        Start-Sleep -Milliseconds 150
    }
    throw "OCR timeout $($row|ConvertTo-Json -Compress) $((Invoke-OcrTest ocr.status)|ConvertTo-Json -Compress)"
}
function Start-OcrSampleAgent {
    $prior=$env:SHOTBASE_HOME
    try{
        $env:SHOTBASE_HOME=$dir.FullName
        Start-Process $exe -WorkingDirectory $dir.FullName -ArgumentList $token -WindowStyle Hidden -PassThru
    }finally{$env:SHOTBASE_HOME=$prior}
}
if($Battery){
    Copy-Item "$PSScriptRoot\..\artifacts\ocr-comparison\dense-light.png" "$inbox\old.png"
}else{New-OcrSample old 'Search screenshots'}
$previousPython=$env:SHOTBASE_ENHANCED_PYTHON
try {
    # Provide an existing file for discovery only. Never invoke it for Desktop.
    if($Edition){$env:SHOTBASE_ENHANCED_PYTHON="$inbox\old.png"}
    $testProcess=Start-OcrSampleAgent
} finally { $env:SHOTBASE_ENHANCED_PYTHON=$previousPython }
try{
    $snapshot=Invoke-OcrTest library.snapshot
    if(!$snapshot.ocrSupported){throw 'OCR missing from this agent. Build with --features ocr.'}
    'PASS library advertises OCR'
    $old=((Invoke-OcrTest shots.list).items | Where-Object name -eq 'old.png').id
    if(!$old){throw 'Old fixture not indexed'}
    if((Invoke-OcrTest ocr.status).mode -ne 'off'){throw 'Unsafe default'}
    if($Edition){
        $row=Invoke-OcrTest ocr.get @{shotId=$old}
        if($row.enhancedAvailable -ne ($Edition -eq 'Desktop')){throw 'Wrong Enhanced OCR availability'}
        if($Edition -eq 'Store'){
            try {
                $null=Invoke-OcrTest ocr.enhance @{shotId=$old}
                throw 'Enhanced request accepted'
            } catch { if($_.Exception.Message -notmatch 'Enhanced OCR unavailable'){throw} }
        }
        "PASS $Edition Enhanced OCR discovery and policy"
        return
    }
    if($Battery){
        function Read-BatterySample {
            $b=Get-CimInstance -Namespace root/wmi -ClassName BatteryStatus
            if(@($b).Count -ne 1 -or $b.PowerOnline -or !$b.Discharging -or $b.DischargeRate -le 0 -or $b.DischargeRate -ge 4294967295){
                throw 'Need one discharging laptop battery with power telemetry'
            }
            $b
        }
        foreach($phase in 'off','paused','manual'){
            if($phase -eq 'paused'){
                $state=Invoke-OcrTest ocr.configure @{mode='all'}
                if(!$state.onBattery -or $state.waitingFor -ne 'battery' -or $state.queued -ne 1){throw "Expected battery pause $state"}
            }
            if($phase -eq 'manual'){$null=Invoke-OcrTest ocr.configure @{mode='new'}}
            Start-Sleep -Seconds 4
            $initial=Read-BatterySample
            $testProcess.Refresh()
            $cpu=$testProcess.TotalProcessorTime
            $watch=[Diagnostics.Stopwatch]::StartNew()
            $samples=foreach($i in 1..30){
                $state=Invoke-OcrTest ocr.status
                if(!$state.onBattery -or $state.lowPower){throw 'Power state changed'}
                if($phase -eq 'paused' -and ($state.waitingFor -ne 'battery' -or $state.queued -ne 1 -or $state.processing)){throw 'Bulk work started on battery'}
                if($phase -eq 'manual'){
                    $method=if($i -eq 1){'ocr.enqueue'}else{'ocr.rerun'}
                    $null=Invoke-OcrTest $method @{shotId=$old}
                }
                Start-Sleep -Milliseconds ([Math]::Max(0,2000*$i-[int]$watch.ElapsedMilliseconds))
                $reading=Read-BatterySample
                $reading.DischargeRate
            }
            $testProcess.Refresh()
            $used=($testProcess.TotalProcessorTime-$cpu).TotalSeconds
            if($phase -eq 'manual' -and (Invoke-OcrTest ocr.get @{shotId=$old}).status -ne 'indexed'){throw 'Incomplete manual recognition'}
            $samples | ConvertTo-Json | Set-Content "$dir\$phase.json"
            "PASS {0} {1:N1}s mean {2:N2} W capacity delta {3} mWh agent CPU {4:N3}s" -f $phase,$watch.Elapsed.TotalSeconds,(($samples|Measure-Object -Average).Average/1000),([long]$initial.RemainingCapacity-$reading.RemainingCapacity),$used
        }
        return
    }
    Start-Sleep -Milliseconds 1150
    $load=Invoke-OcrTest ocr.status
    if($null -eq $load.systemCpuPercent -or $load.systemCpuPercent -lt 0 -or $load.systemCpuPercent -gt 100 -or $load.bulkCpuLimit -ne 30){
        throw "Invalid system CPU telemetry: $load"
    }
    "PASS Windows system CPU $([Math]::Round($load.systemCpuPercent,2))%, bulk limit $($load.bulkCpuLimit)%"
    $null=Invoke-OcrTest ocr.configure @{mode='new'}
    New-OcrSample latest 'Cari tangkapan layar'
    $latest=((Invoke-OcrTest shots.list).items | Where-Object name -eq 'latest.png').id
    if(!$latest){throw 'New fixture not indexed'}
    if($NoLanguage){
        try{Wait-OcrText $latest 'tangkapan';throw 'Unexpected recognition'}
        catch{if($_.Exception.Message -ne 'language_unavailable'){throw}}
        'PASS no language reported by Windows OCR'
        return
    }
    Wait-OcrText $latest 'tangkapan'
    if((Invoke-OcrTest ocr.get @{shotId=$old}).status -ne 'not_indexed'){throw 'Unexpected backfill'}
    $before=(Invoke-OcrTest ocr.get @{shotId=$latest}).processed
    $null=Invoke-OcrTest ocr.pause @{paused=$true}
    (Get-Item "$inbox\latest.png").LastWriteTimeUtc=[DateTime]::UtcNow.AddSeconds(-10)
    $null=Invoke-OcrTest shots.list
    $same=Invoke-OcrTest ocr.get @{shotId=$latest}
    if($same.status -ne 'indexed' -or $same.processed -ne $before){throw 'Metadata-only change caused OCR'}
    New-OcrSample latest 'Updated document'
    $null=Invoke-OcrTest shots.list
    $changed=Invoke-OcrTest ocr.get @{shotId=$latest}
    if($changed.status -ne 'queued' -or $changed.text){throw 'Stale OCR after replacement'}
    'PASS unchanged bytes retained, changed bytes invalidated while OCR paused'
    if((Invoke-OcrTest ocr.configure @{mode='all'}).queued -ne 2){throw 'Missing queue'}
    $testProcess.Kill()
    $testProcess.WaitForExit()
    $testProcess=Start-OcrSampleAgent
    $state=Invoke-OcrTest ocr.status
    if(!$state.ocrPaused -or $state.monitoringPaused -or $state.queued -ne 2){throw 'Lost OCR pause or queue'}
    $null=Invoke-OcrTest ocr.enqueue @{shotId=$old}
    $null=Invoke-OcrTest ocr.pause @{paused=$false}
    Wait-OcrText $latest 'Updated document'
    Wait-OcrText $old 'screenshots'
    if((Invoke-OcrTest ocr.status).indexed -ne 2){throw 'Lost result'}
    $private=New-Item -ItemType Directory "$inbox\Private"
    Copy-Item "$inbox\old.png" "$private\test.png"
    $extra=((Invoke-OcrTest shots.list).items | Where-Object name -eq 'test.png').id
    if(!$extra){throw 'Missing exclusion test image'}
    Wait-OcrText $extra 'screenshots'
    $null=Invoke-OcrTest indexing.pause @{paused=$true}
    $null=Invoke-OcrTest exclusions.add @{path=$private.FullName}
    if((Invoke-OcrTest ocr.status).indexed -ne 2){throw 'Excluded result retained'}
    'PASS exclusion while paused'
    $null=Invoke-OcrTest ocr.clear
    if((Invoke-OcrTest ocr.get @{shotId=$old}).status -ne 'not_indexed'){throw 'Clear failed'}
    'PASS default off, new, all, pause, restart, resume, clear'
}finally{if(!$testProcess.HasExited){$testProcess.Kill();$testProcess.WaitForExit()}}
