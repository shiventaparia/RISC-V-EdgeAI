param([string]$VivadoBin = 'C:\Vivado\2022.2\bin')
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
if (!$env:PROCESSOR_ARCHITECTURE -and [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture -eq 'X64') {
    $env:PROCESSOR_ARCHITECTURE = 'AMD64'
}
$Build = Join-Path $Root 'build\xsim'
New-Item -ItemType Directory -Force -Path $Build | Out-Null
$oldTemp = $env:TEMP
$oldTmp = $env:TMP
$env:TEMP = $env:TMP = $Build
Push-Location $Build
try {
    $sources = (Get-ChildItem "$Root\rtl\*.sv","$Root\tb\*.sv").FullName
    & "$VivadoBin\xvlog.bat" -sv @sources
    if ($LASTEXITCODE) { throw 'xvlog failed' }
    foreach ($top in @('rv32_alu_tb','core_tb')) {
        & "$VivadoBin\xelab.bat" $top -timescale 1ns/1ps -s "${top}_sim"
        if ($LASTEXITCODE) { throw "Elaboration failed for $top" }
        $log = & "$VivadoBin\xsim.bat" "${top}_sim" -runall
        $code = $LASTEXITCODE
        $log | Write-Output
        $marker = if ($top -eq 'rv32_alu_tb') { 'ALU PASS: 38 checks' } else { 'PASS: DOT4 vectors' }
        if ($code -or !($log -match $marker) -or ($log -match 'Fatal:|FAIL|ERROR:')) { throw "$top failed" }
    }
} finally {
    Pop-Location
    $env:TEMP = $oldTemp
    $env:TMP = $oldTmp
}
