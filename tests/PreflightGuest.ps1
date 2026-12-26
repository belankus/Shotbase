param([switch]$Resume)
$ErrorActionPreference='Stop'
if($env:USERNAME -ne 'WDAGUtilityAccount' -or !(Test-Path C:\Input\PreflightGuest.ps1)){throw 'Guest only'}
function Log($s){"$(Get-Date -Format T) $s" | Add-Content C:\Results\status.log}
$root="$env:LOCALAPPDATA\Programs\Shotbase"
$exe="$root\Shotbase.exe"
$login=Join-Path ([Environment]::GetFolderPath('Startup')) 'Shotbase Tray.lnk'
$boot=(Get-CimInstance Win32_OperatingSystem).LastBootUpTime.Ticks
if($Resume -or (Test-Path C:\Tests\boot.txt)){
 if(Test-Path C:\Tests\resumed){return}
 New-Item C:\Tests\resumed -ItemType File|Out-Null
 Log "Restart boot $boot"
 if($boot -eq (Get-Content C:\Tests\boot.txt)){Log 'FAIL unchanged boot';return}
 for($i=0;$i -lt 60;$i++){
  $a=Get-CimInstance Win32_Process -Filter "Name='shotbase-agent.exe'"|Where-Object {$_.ExecutablePath -eq "$root\shotbase-agent.exe" -and $_.CommandLine -match '--tray'}
  if($a){break}
  Start-Sleep 1
 }
 if($a){Log "PASS automatic startup after reboot PID $($a.ProcessId)"}else{Log 'FAIL no startup agent'}
 if($a){
  Start-Sleep 5
  try {
   $test=Start-Process powershell.exe -ArgumentList '-NoProfile -STA -ExecutionPolicy Bypass -File C:\Tests\Toast.ps1' -WindowStyle Hidden -Wait -PassThru -RedirectStandardOutput C:\Tests\after.out -RedirectStandardError C:\Tests\after.err
   Get-Content C:\Tests\after.out,C:\Tests\after.err | Set-Content C:\Results\after-reboot-toast.log
   if($test.ExitCode -ne 0 -or (Get-Item C:\Tests\after.err).Length){Log 'FAIL Toast after restart'}else{Log 'PASS Toast after restart'}
  }catch{Log "FAIL Toast after restart $_"}
 }
 Log 'DONE'
 shutdown.exe /s /t 0
 return
}
function Run($name,$options){
 Log "RUN $name"
 $info=[Diagnostics.ProcessStartInfo]::new('powershell.exe',"-NoProfile -STA -ExecutionPolicy Bypass -File C:\Tests\$name.ps1 $options")
 $info.UseShellExecute=$false
 $info.CreateNoWindow=$true
 $info.RedirectStandardOutput=$true
 $info.RedirectStandardError=$true
 $p=[Diagnostics.Process]::Start($info)
 $stdout=$p.StandardOutput.ReadToEndAsync()
 $stderr=$p.StandardError.ReadToEndAsync()
 if(!$p.WaitForExit(900000)){throw "$name timeout"}
 $stdout.Result | Set-Content "C:\Results\$name.out"
 $stderr.Result | Set-Content "C:\Results\$name.err"
 if($p.ExitCode -ne 0 -or $stderr.Result.Trim()){Log "FAIL $name"}else{Log "PASS $name"}
}
try{
 Log "Boot $boot"
 $langs=[Windows.Media.Ocr.OcrEngine,Windows.Foundation,ContentType=WindowsRuntime]::AvailableRecognizerLanguages
 Log "OCR languages $($langs.LanguageTag -join ',')"
 Copy-Item C:\Input C:\Tests -Recurse
 New-Item C:\Tests\.runs -ItemType Directory | Out-Null
 robocopy C:\DebugSource C:\Debug /E /NFL /NDL /R:1 /W:1 | Out-Null
 if($LASTEXITCODE -ge 8){throw 'Debug copy failed'}
 Run M14 '-BuildFolder C:\Debug'
 Run M31 '-BuildFolder C:\Debug'
 if(Test-Path C:\Tests\ScaleOnly){Log 'DONE';shutdown.exe /s /t 0;return}
 Run RegressionUpgrade ''
 if(!(Test-Path $exe) -or (Get-Item "$root\Shotbase.dll").VersionInfo.ProductVersion -notlike '0.4.0*'){throw 'Missing upgrade'}
 if($langs.Count){Run M44 "-BuildFolder $root -TestClipboard"}
 $link=(New-Object -ComObject WScript.Shell).CreateShortcut($login)
 if($link.TargetPath -ne $exe -or $link.Arguments -ne '--tray'){throw 'Invalid startup shortcut'}
 Start-Process -FilePath $login
 Start-Sleep 6
 $a=Get-CimInstance Win32_Process -Filter "Name='shotbase-agent.exe'" | Where-Object {$_.ExecutablePath -eq "$root\shotbase-agent.exe" -and $_.CommandLine -match '--tray'}
 if($a){Log "PASS startup link PID $($a.ProcessId)"}else{Log 'FAIL startup link'}
 Run Toast ''
 Get-Process Shotbase,shotbase-agent -ErrorAction SilentlyContinue | Stop-Process -Force
 $boot | Set-Content C:\Tests\boot.txt
 if(!(Test-Path HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce)){New-Item HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce | Out-Null}
 New-ItemProperty HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce -Name ShotbaseValidation -Value 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\Tests\PreflightGuest.ps1 -Resume' -Force | Out-Null
 Log 'Restart guest'
 shutdown.exe /r /t 0
}catch{Log "ERROR $_ $($_.ScriptLineNumber)";shutdown.exe /s /t 0}
