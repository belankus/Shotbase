param([Parameter(Mandatory)][string]$Package)
$ErrorActionPreference='Stop'
$mt=Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\*\x64\mt.exe" |
    Sort-Object { [version]$_.Directory.Parent.Name } -Descending | Select-Object -First 1
if(!$mt){throw 'Windows SDK mt.exe not found'}
$archive=[IO.Compression.ZipFile]::OpenRead((Resolve-Path -LiteralPath $Package).Path)
$temp=New-Item -ItemType Directory -Path (Join-Path $env:TEMP "Shotbase-DPI-$([guid]::NewGuid())")
try {
    foreach($name in 'Shotbase.exe','shotbase-agent.exe','resources.pri','AppxManifest.xml','Microsoft.UI.Xaml.dll'){
        if($archive.Entries.FullName -notcontains $name){throw "Missing $name"}
    }
    if($archive.Entries.FullName -match '^Microsoft\.[^/]+\.winmd$'){
        throw 'Unexpected SDK metadata in Store package'
    }
    if($archive.Entries.Name -match '^(Install-EnhancedOCR\.ps1|enhanced\.lock|python\.exe)$'){
        throw 'Unexpected Enhanced OCR payload'
    }
    $agent=$archive.GetEntry('shotbase-agent.exe').Open()
    try {
        $reader=[IO.StreamReader]::new($agent,[Text.Encoding]::Latin1)
        if($reader.ReadToEnd() -match 'SHOTBASE_ENHANCED_PYTHON|ppocr-v5-0\.2\.0|paddle/v5-latin'){
            throw 'Store package contains the external OCR agent'
        }
    } finally { $agent.Dispose() }
    [IO.Compression.ZipFileExtensions]::ExtractToFile($archive.GetEntry('Shotbase.exe'),"$temp/Shotbase.exe")
    & $mt.FullName -nologo "-inputresource:$temp/Shotbase.exe;#1" "-out:$temp/app.xml"
    if($LASTEXITCODE){throw 'Cannot read embedded desktop manifest'}
    $xml=[xml](Get-Content "$temp/app.xml" -Raw)
    $ns=[Xml.XmlNamespaceManager]::new($xml.NameTable)
    $ns.AddNamespace('v3','urn:schemas-microsoft-com:asm.v3')
    $ns.AddNamespace('dpi','http://schemas.microsoft.com/SMI/2016/WindowsSettings')
    if($xml.SelectSingleNode('//v3:application/v3:windowsSettings/dpi:dpiAwareness',$ns).InnerText -ne 'PerMonitorV2'){
        throw 'Missing PerMonitorV2 in Shotbase.exe'
    }
    'PASS MSIX payload and embedded DPI manifest'
} finally {
    $archive.Dispose()
    foreach($name in 'Shotbase.exe','app.xml'){
        $path=Join-Path $temp $name
        if(Test-Path -LiteralPath $path){Remove-Item -LiteralPath $path}
    }
    [IO.Directory]::Delete($temp.FullName)
}
