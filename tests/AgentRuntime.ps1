param([Parameter(Mandatory)][string]$Agent)
$ErrorActionPreference='Stop'

# Inspect the staged PE, even on build machines with the redistributable installed.
$stream=[IO.File]::OpenRead((Resolve-Path -LiteralPath $Agent).Path)
try {
    $pe=[System.Reflection.PortableExecutable.PEReader]::new($stream)
    $imports=$pe.PEHeaders.PEHeader.ImportTableDirectory
    if(!$imports.RelativeVirtualAddress){throw 'Missing agent import table'}
    $table=$pe.GetSectionData($imports.RelativeVirtualAddress).GetReader()
    # IMAGE_IMPORT_DESCRIPTOR has five DWORDs. The fourth is the DLL name RVA.
    while($table.RemainingBytes -ge 20){
        $table.Offset+=12
        $nameRva=$table.ReadInt32()
        $table.Offset+=4
        if(!$nameRva){break}
        $name=$pe.GetSectionData($nameRva).GetReader()
        $dll=$name.ReadUTF8([Math]::Min(128,$name.RemainingBytes)).Split([char]0)[0]
        if($dll -match '^(vcruntime|msvcp|concrt|vcomp)14.*\.dll$'){
            throw "Agent requires external VC++ runtime: $dll"
        }
    }
} finally {
    if($pe){$pe.Dispose()}
    $stream.Dispose()
}
