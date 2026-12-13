param(
    [string]$Nasm = 'nasm',
    [string]$Python = 'python',
    [string]$DependencyPath = ''
)
$ErrorActionPreference = 'Stop'
$testRoot = $PSScriptRoot
$savedPythonPath = $env:PYTHONPATH
function Invoke-Checked([string]$Program, [string[]]$Arguments) {
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) { throw ('Failed: ' + $Program + ' ' + ($Arguments -join ' ')) }
}
try {
    if ($DependencyPath) { $env:PYTHONPATH = $DependencyPath }
    & (Join-Path $testRoot 'BUILD.ps1') -Nasm $Nasm
    Push-Location (Join-Path $testRoot 'TESTS')
    try {
        $ramNames = @('TESTBLK','TESTWRT','TESTHMA','FMTTEST','TESTFIFO','TESTGUARD')
        foreach ($name in $ramNames) {
            Invoke-Checked $Nasm @('-I../SRC/','-f','bin',($name+'.ASM'),'-o',($name+'.COM'))
        }
        Invoke-Checked $Python (@('OFFLINE/run_com.py') + @($ramNames | ForEach-Object { $_+'.COM' }))
    } finally { Pop-Location }
    Push-Location (Join-Path $testRoot 'TESTS/PROFILE')
    try {
        Invoke-Checked $Nasm @('-f','bin','COMFAKE.ASM','-o','COMFAKE.SYS')
        foreach ($name in @('TESTCOM','TESTPROF')) {
            Invoke-Checked $Nasm @('-f','bin',($name+'.ASM'),'-o',($name+'.COM'))
        }
        Invoke-Checked $Python @('../OFFLINE/run_com.py','TESTCOM.COM','TESTPROF.COM')
    } finally { Pop-Location }
    Push-Location (Join-Path $testRoot 'TOOLS/SRC')
    try {
        foreach ($name in @('TESTCFG','TESTFAT')) {
            Invoke-Checked $Nasm @('-f','bin',($name+'.ASM'),'-o',($name+'.COM'))
        }
        Invoke-Checked $Python @('../../TESTS/OFFLINE/run_com.py','TESTCFG.COM','TESTFAT.COM')
    } finally { Pop-Location }
    Invoke-Checked $Python @((Join-Path $testRoot 'TESTS/OFFLINE/test_driver.py'),'--nasm',$Nasm)
    Write-Output 'All offline checks passed. No connected computer or physical disk was accessed.'
} finally { $env:PYTHONPATH = $savedPythonPath }
