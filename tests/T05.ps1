param([string]$BuildFolder="$PSScriptRoot\..\desktop\bin\x64\Debug\*\win-x64")
. "$PSScriptRoot\M12.ps1" -BuildFolder $BuildFolder -LibraryHelpersOnly
Add-Type @'
using System;
using System.Runtime.InteropServices;
public class FocusProbe {
 [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h,int msg,int id,IntPtr next);
}
'@
$apps=@()
$names='TestDraft','TestCanvas','TestLedger','TestChat'
function Select-Fixture($n){
    $target=$apps[$n].MainWindowHandle
    $current=[FocusProbe]::GetForegroundWindow()
    if($current -notin $apps.MainWindowHandle){throw 'Another application has focus. Retry without switching windows.'}
    if($target -ne $current){
        [void][FocusProbe]::PostMessage($current,0x8001,0,$target)
    }
    Start-Sleep -Milliseconds 450
    if([FocusProbe]::GetForegroundWindow() -ne $target){throw 'Fixture focus lost'}
}
function Save-Fixture($n,$id){
    $h=$apps[$n].MainWindowHandle
    if([FocusProbe]::GetForegroundWindow() -ne $h){throw 'Fixture focus lost'}
    [void][FocusProbe]::PostMessage($h,0x8002,$id,[IntPtr]::Zero)
    Start-Sleep -Milliseconds 150
}
try {
    $dir=$env:SHOTBASE_HOME
    $env:SHOTBASE_FIXTURE_ROOT=$dir
    foreach($name in $names){
        & "$env:windir\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe "/out:$dir\$name.exe" "$PSScriptRoot\ContextFixture.cs"
        if($LASTEXITCODE){throw 'Fixture compilation failed'}
    }
    Copy-Item "$PSScriptRoot\fixtures\Alpine.png" "$inbox\import.png"
    Start-Gallery '1 screenshot'
    Find-Tray
    Close-Gallery
    foreach($name in $names){
        $p=Start-Process "$dir\$name.exe" -PassThru -WindowStyle Hidden
        $apps+=$p
        [void]$p.WaitForInputIdle(5000)
        $p.Refresh()
        [void][TrayTest]::ShowWindow($p.MainWindowHandle,5)
        Start-Sleep -Milliseconds 500
        $p.Refresh()
    }
    [void](New-Object -ComObject WScript.Shell).AppActivate($apps[0].Id)
    Start-Sleep -Milliseconds 400
    Select-Fixture 0
    $null=Invoke-Library context.configure @{enabled=$true;excludedApps=''}
    foreach($n in 0..3){
        Select-Fixture $n
        Start-Sleep -Milliseconds 5400
        foreach($i in 1..10){Save-Fixture $n ($n*10+$i)}
    }
    Wait-Check '40 indexed' {(Invoke-Library).items.Count -eq 41}
    $correct=$wrong=$unknown=0
    foreach($shot in (Invoke-Library).items){
        if($shot.name -eq 'import.png'){if($shot.appSource -ne 'unknown'){throw 'Import'};continue}
        $id=[int]($shot.name.Split('.')[0])
        if($shot.appSource -eq 'unknown'){$unknown++}
        elseif($shot.appSource -eq 'estimated' -and $shot.app -eq $names[[math]::Floor(($id-1)/10)]){$correct++}
        else{$wrong++}
    }
    "Correct $correct wrong $wrong Unknown $unknown"
    # Stitch only two rendered test windows, with a single stable foreground.
    $a=[Drawing.Image]::FromFile("$inbox\1.png")
    $b=[Drawing.Image]::FromFile("$inbox\31.png")
    $wide=[Drawing.Bitmap]::new(($a.Width+$b.Width),$a.Height)
    $g=[Drawing.Graphics]::FromImage($wide)
    try{
        $g.DrawImageUnscaled($a,0,0)
        $g.DrawImageUnscaled($b,$a.Width,0)
        foreach($i in 41..45){$wide.Save("$inbox\$i.png",[Drawing.Imaging.ImageFormat]::Png)}
    }finally{$g.Dispose();$wide.Dispose();$a.Dispose();$b.Dispose()}
    Copy-Item "$PSScriptRoot\fixtures\Lagoon.png" "$inbox\old.png"
    [IO.File]::SetLastWriteTimeUtc("$inbox\old.png",[datetime]::UtcNow.AddDays(-10))
    foreach($i in 46..50){
        $n=$i%2
        Select-Fixture $n
        Save-Fixture $n $i
    }
    Wait-Check 'Ambiguous and old files indexed' {(Invoke-Library).items.Count -eq 52}
    $null=Invoke-Library context.configure @{enabled=$true;excludedApps='TestDraft.exe'}
    Start-Sleep -Seconds 1
    Save-Fixture 0 51
    Wait-Check 'Excluded indexed' {(Invoke-Library).items.Count -eq 53}
    $null=Invoke-Library indexing.pause @{paused=$true}
    $null=Invoke-Library context.configure @{enabled=$false;excludedApps=''}
    $null=Invoke-Library indexing.pause @{paused=$false}
    $data=Invoke-Library
    $bad=$data.items | Where-Object {$_.name -match '^(4[1-9]|5[01]|old|import)\.' -and $_.appSource -ne 'unknown'}
    foreach($item in $data.items){
        if($item.name -match '^4[1-5]\.' -and $item.appReason -ne 'dimensions'){throw "Unexpected geometry reason $($item.appReason)"}
        if($item.name -match '^(4[6-9]|50)\.' -and $item.appReason -ne 'ambiguous'){throw "Unexpected switch reason $($item.appReason)"}
        if($item.name -eq '51.png' -and $item.appReason -ne 'blocked'){throw 'Missing exclusion reason'}
        if($item.name -eq 'old.png' -and $item.appReason -ne 'timestamp'){throw 'Missing time reason'}
    }
    if($bad){throw "Expected Unknown for $($bad.name)"}
    if(($data | ConvertTo-Json -Depth 8) -match 'T05-PRIVATE-TITLE' -or
        (Get-ChildItem $dir -Recurse -Filter *.log | Select-String 'T05-PRIVATE-TITLE')){throw 'Title leaked'}
    if($correct+$wrong -lt 28 -or $correct/($correct+$wrong) -lt .95){throw 'Below T05 threshold'}
    'PASS T05, 10/10 ambiguous Unknown, imports, exclusion and title check'
} finally {
    if($key){try{$null=Invoke-Library context.configure @{enabled=$false;excludedApps=''}}catch{}}
    foreach($app in $apps){if(!$app.HasExited){$app.Kill()}}
    try{Close-Gallery}finally{Stop-TestAgent}
}
