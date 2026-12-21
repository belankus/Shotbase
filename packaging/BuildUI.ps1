param([string]$Stage)
$ErrorActionPreference='Stop'
$PSNativeCommandUseErrorActionPreference=$true
dotnet restore packaging/SetupDeps.csproj -p:NuGetAudit=false | Out-Host
$packages=(Get-Content packaging/obj/project.assets.json -Raw | ConvertFrom-Json -AsHashtable).packageFolders.Keys | Select-Object -First 1
$tools=Join-Path $packages 'wixtoolset.dtf.customaction/5.0.2/tools'
$dtf=Join-Path $packages 'wixtoolset.dtf.windowsinstaller/5.0.2/lib/net20/WixToolset.Dtf.WindowsInstaller.dll'
$dir=New-Item -ItemType Directory -Force "$Stage-ui"
Copy-Item $dtf,packaging/EmbeddedUI.config -Destination $dir
& "$env:windir\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:library /optimize+ "/out:$dir\Signature.dll" "/r:$dtf" /resource:assets\shotbase.png,logo /resource:assets\shotbase.ico,icon packaging\Signature.cs | Out-Host
& "$tools/WixToolset.Dtf.MakeSfxCA.exe" "$dir\Setup.dll" "$tools/x64/SfxCA.dll" "$dir\Signature.dll" $dtf "$dir\EmbeddedUI.config" | Out-Host
"$dir\Setup.dll"
