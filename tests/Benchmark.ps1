param([Parameter(Mandatory)][string]$Root,[int[]]$Sizes=@(1000,10000,100000))
$ErrorActionPreference='Stop'
$exe=(Get-Item "$PSScriptRoot\..\artifacts\bench\Shotbase.exe").FullName
foreach($n in $Sizes){
    $env:SHOTBASE_HOME=(Resolve-Path "$Root\$n").Path
    if(!$env:SHOTBASE_HOME.StartsWith((Resolve-Path "$PSScriptRoot\.runs").Path+'\perf-') -or !(Test-Path "$env:SHOTBASE_HOME\Inbox\Shot-$('{0:D6}' -f $n).png")){throw 'Missing T07 fixture'}
    $hash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($env:SHOTBASE_HOME))).Substring(0,16)
    function Get-BenchmarkAgent {
        Get-CimInstance Win32_Process -Filter "Name='shotbase-agent.exe'" | Where-Object {$_.CommandLine -like "*$hash*"}
    }
    if(Get-BenchmarkAgent){throw 'Profile already running'}
    try{
        foreach($mode in 'cold','warm'){
            $env:SHOTBASE_BENCH=$mode
            $file="$env:SHOTBASE_HOME\$mode.csv"
            if(Test-Path $file){Move-Item -LiteralPath $file -Destination "$file.$([guid]::NewGuid())"}
            $p=Start-Process $exe -PassThru -WindowStyle Hidden
            if(!$p.WaitForExit(240000)){$p.Kill();throw 'Benchmark timeout'}
            if($p.ExitCode){throw "Gallery exited $($p.ExitCode)"}
            $rows=Import-Csv $file -Header count,query,ms
            if($rows[0].count -ne $n){throw 'Wrong library size'}
            "$n $mode start $($rows[0].ms) ms"
            if($mode -eq 'warm'){
                if($rows.Count -ne 31){throw 'Incomplete search sample'}
                $times=$rows[1..30]|ForEach-Object {[double]$_.ms}|Sort-Object
                "$n search p95 $($times[28]) ms"
            }
        }
    }finally{Get-BenchmarkAgent | ForEach-Object {Stop-Process -Id $_.ProcessId}}
}
