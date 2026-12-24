param([ValidateSet('light','dark','contrast','system')][string]$Theme='system')
$ErrorActionPreference='Stop'
if($env:USERNAME -ne 'WDAGUtilityAccount'){throw 'Guest only'}
if(!(Test-Path C:\G1\Pattern.exe)){throw 'Prepare the G2 guest before testing'}
$env:SHOTBASE_TEST_THEME=$null
if($Theme -ne 'system'){$env:SHOTBASE_TEST_THEME=$Theme}
try{
 & powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\Input\EditorTest.ps1
 if($LASTEXITCODE){throw "Editor failed $Theme"}
}finally{
 $out=New-Item "C:\Results\$Theme" -ItemType Directory -Force
 Copy-Item C:\Results\editor.log,C:\Results\model.log,C:\Results\interaction.txt $out -ErrorAction SilentlyContinue
 if(!$LASTEXITCODE){Copy-Item C:\Results\editor.png,C:\Results\export.png $out}
}
