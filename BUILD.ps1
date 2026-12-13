param([string]$Nasm = 'nasm')
$ErrorActionPreference = 'Stop'
$releaseRoot = $PSScriptRoot
function Invoke-Nasm([string[]]$Arguments) {
    & $Nasm @Arguments
    if ($LASTEXITCODE -ne 0) { throw 'NASM failed' }
}
Push-Location (Join-Path $releaseRoot 'SRC')
try {
    Invoke-Nasm -Arguments @('-f','bin','YEFDD.ASM','-o','YEFDD.SYS')
    Invoke-Nasm -Arguments @('-f','bin','LOADER-COM.ASM','-o','../YEFDD.COM')
} finally { Pop-Location }
Push-Location (Join-Path $releaseRoot 'TOOLS/SRC')
try {
    Invoke-Nasm -Arguments @('-f','bin','SPDCFG.ASM','-o','../../SPDCFG.COM')
    foreach ($toolName in @('FILEBEN','RAWBEN','FMTQUERY','MULTIRD','FATBAD','FINALCHK','BPBREF','SEEKTEST','SEEKMAX')) {
        Invoke-Nasm -Arguments @('-f','bin',($toolName + '.ASM'),'-o',('../' + $toolName + '.COM'))
    }
    Invoke-Nasm -Arguments @('-f','bin','YFSTATE.ASM','-o','../../YFSTATE.COM')
} finally { Pop-Location }
Write-Output 'Driver and tools built. Build does not run disk tests.'
