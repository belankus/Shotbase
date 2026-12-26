$ErrorActionPreference='Stop'
if($env:USERNAME -ne 'WDAGUtilityAccount'){throw 'Guest only'}
New-Item C:\G1\AppC -ItemType Directory -Force | Out-Null
Set-Location C:\G1
Copy-Item C:\App\shotbase-capture.exe C:\G1\AppC
Get-FileHash C:\G1\AppC\shotbase-capture.exe | Format-List Hash
$fx='C:\Windows\Microsoft.NET\Framework64\v4.0.30319'
& "$fx\csc.exe" /nologo /target:winexe /out:Pattern.exe C:\Input\Pattern.cs
if($LASTEXITCODE){throw 'Pattern compile failed'}
& "$fx\csc.exe" /nologo /out:EditorTest.exe "/r:$fx\WPF\UIAutomationClient.dll" "/r:$fx\WPF\UIAutomationTypes.dll" "/r:$fx\WPF\WindowsBase.dll" C:\Input\EditorTest.cs
if($LASTEXITCODE){throw 'Driver compile failed'}
$env:SHOTBASE_ANNOTATIONS_TEST='1'
$env:SHOTBASE_EDITOR_SCENARIO='1'
& .\EditorTest.exe
if($LASTEXITCODE){throw 'Annotations failed'}
