param([Parameter(Mandatory)][string]$Destination)
$ErrorActionPreference='Stop'
$restore=Get-Content "$PSScriptRoot/../desktop/obj/project.assets.json" -Raw | ConvertFrom-Json -AsHashtable
$deps=Get-Content (Join-Path (Split-Path $Destination) 'Shotbase.deps.json') -Raw | ConvertFrom-Json -AsHashtable
$names=@($restore.libraries.Keys)+@($deps.libraries.Keys -replace '^runtimepack\.','')
$seen=@{}
$lines=foreach($name in ($names | Sort-Object -Unique)){
    if($name -like 'Shotbase/*'){continue}
    "===== $name ====="
    $folder=$restore.packageFolders.Keys | ForEach-Object {Join-Path $_ $name} | Where-Object {Test-Path $_} | Select-Object -First 1
    if(!$folder){
        if($name -like 'Microsoft.NETCore.App.Runtime.win-x64/*'){throw "Missing runtime notices for $name"}
        continue
    }
    foreach($file in (Get-ChildItem $folder -File -Recurse | Where-Object Name -Match '^(license|copying|notice|third.party|thirdparty).*\.(txt|md|rtf)$' | Sort-Object FullName)){
        $hash=(Get-FileHash -LiteralPath $file.FullName).Hash
        if($seen[$hash]){"$($file.Name) same as $($seen[$hash])";continue}
        $seen[$hash]="$name / $($file.Name)"
        $file.Name
        Get-Content -LiteralPath $file.FullName -Raw
    }
}
if(!$seen.Count){throw 'No runtime license files found'}
$lines | Set-Content -Encoding utf8 $Destination
