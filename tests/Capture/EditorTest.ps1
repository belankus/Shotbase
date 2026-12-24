param([switch]$CheckShare,[switch]$Installed)
$ErrorActionPreference='Stop'
if($env:USERNAME -ne 'WDAGUtilityAccount' -or !(Test-Path C:\G1\Pattern.exe)){throw 'Prepared guest only'}
Set-Location C:\G1
if($CheckShare){$env:SHOTBASE_CHECK_SHARE="1"}
Start-Transcript C:\Results\editor.log -Force
if($Installed -and $env:SHOTBASE_LIBRARY_TEST -ne "1"){throw "Installed tests require the tray driver"}
if(!$Installed){
    Copy-Item C:\Input\shotbase-capture.exe C:\G1\AppC -Force
    Get-FileHash C:\G1\AppC\shotbase-capture.exe|Format-List Hash
}
$fx='C:\Windows\Microsoft.NET\Framework64\v4.0.30319'
$env:SHOTBASE_EDITOR_SCENARIO='1'
& "$fx\csc.exe" /nologo /target:winexe /out:Pattern.exe C:\Input\Pattern.cs
if($LASTEXITCODE){throw 'Pattern compile failed'}
& "$fx\csc.exe" /nologo /out:EditorTest.exe "/r:$fx\WPF\UIAutomationClient.dll" "/r:$fx\WPF\UIAutomationTypes.dll" "/r:$fx\WPF\WindowsBase.dll" C:\Input\EditorTest.cs
if($LASTEXITCODE){throw 'Driver compile failed'}
try{
 Set-Content C:\G1\mode editor -Encoding ascii
 New-Item C:\G1\editor.test -ItemType File -Force|Out-Null
 & .\EditorTest.exe |Tee-Object C:\Results\interaction.txt
 if($LASTEXITCODE){throw 'Editor test failed'}
}finally{
 Remove-Item -LiteralPath C:\G1\editor.test
 Stop-Transcript
}
