param([Parameter(Mandatory)][string]$Fixture,[string]$BuildFolder='artifacts/app')
$ErrorActionPreference='Stop'
$dir=(Resolve-Path $Fixture).Path
if(!$dir.StartsWith((Resolve-Path "$PSScriptRoot\.runs").Path+'\perf-') -or !(Test-Path "$dir\Inbox\Shot-010000.png")){throw 'Expected isolated T07 library'}
Add-Type @'
using System;
using System.Runtime.InteropServices;
public class PrivateWS {
 [DllImport("psapi.dll", SetLastError=true)] static extern bool GetProcessMemoryInfo(IntPtr h,[Out] byte[] data,int size);
 public static long Read(IntPtr h){
    byte[] data=new byte[96]; // PROCESS_MEMORY_COUNTERS_EX2, x64
    if(!GetProcessMemoryInfo(h,data,data.Length))throw new System.ComponentModel.Win32Exception();
    return BitConverter.ToInt64(data,80);
 }
}
'@
$key='Shotbase-bench-'+[guid]::NewGuid()
$p=Start-Process "$BuildFolder\shotbase-agent.exe" -WindowStyle Hidden -WorkingDirectory $dir -ArgumentList $key -PassThru
try{
    $pipe=[IO.Pipes.NamedPipeClientStream]::new('.',$key,[IO.Pipes.PipeDirection]::InOut)
    try{
        $pipe.Connect(15000)
        $writer=[IO.StreamWriter]::new($pipe)
        $writer.WriteLine('{"v":1,"method":"shots.list","id":"bench","params":{}}')
        $writer.Flush()
        $line=([IO.StreamReader]::new($pipe)).ReadLine()
        if([regex]::Matches($line,'"thumbnail":').Count -ne 10000){throw 'Unexpected index count'}
    }finally{$pipe.Dispose()}
    "Initial private bytes in working set $([PrivateWS]::Read($p.Handle))"
    Start-Sleep -Seconds 5
    $p.Refresh()
    $start=$p.TotalProcessorTime.TotalSeconds
    $clock=[Diagnostics.Stopwatch]::StartNew()
    $samples=while($clock.Elapsed.TotalSeconds -lt 300){
        Start-Sleep -Seconds 10
        $bytes=[PrivateWS]::Read($p.Handle)
        if(!$bytes){throw 'Missing private working set'}
        $bytes / 1MB
    }
    $p.Refresh()
    $seconds=$clock.Elapsed.TotalSeconds
    $cpu=($p.TotalProcessorTime.TotalSeconds-$start)*100/$seconds
    $mem=$samples|Measure-Object -Average -Maximum
    [pscustomobject]@{seconds=$seconds;cpuOneCore=$cpu;cpuMachine=$cpu/[Environment]::ProcessorCount;meanMiB=$mem.Average;maxMiB=$mem.Maximum;samples=$mem.Count}|ConvertTo-Json
}finally{if(!$p.HasExited){$p.Kill();$p.WaitForExit()}}
