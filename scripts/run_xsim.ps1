param([string]$VivadoBin = 'C:\Vivado\2022.2\bin')
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$Build = Join-Path $Root 'build\xsim'
New-Item -ItemType Directory -Force -Path $Build | Out-Null

function Invoke-Tool([string]$Name, [string[]]$ArgsList) {
    $Tool = Join-Path $VivadoBin ($Name + '.bat')
    if (-not (Test-Path -LiteralPath $Tool)) { throw "Tool not found: $Tool" }
    & $Tool @ArgsList
    if ($LASTEXITCODE -ne 0) { throw "$Name failed (exit $LASTEXITCODE)" }
}

Push-Location $Build
try {
    Invoke-Tool 'xvlog' @('-sv', (Join-Path $Root 'rtl\rv32_alu.sv'), (Join-Path $Root 'tb\rv32_alu_tb.sv'))
    Invoke-Tool 'xelab' @('rv32_alu_tb', '-s', 'alu_sim')
    $Output = & (Join-Path $VivadoBin 'xsim.bat') 'alu_sim' '-runall' 2>&1
    $Code = $LASTEXITCODE
    $Output | ForEach-Object { Write-Host $_ }
    if ($Code -ne 0 -or ($Output -join "`n") -notmatch 'ALU PASS: 38 checks' -or ($Output -join "`n") -match 'ALU FAIL') {
        throw 'ALU simulation did not produce the expected pass marker'
    }
}
finally { Pop-Location }
