<#
    Start test runner (not in the release). Makes made-up test music, then runs the app twice (light, then dark)
    with tools\Test-StartHook.ps1, and prints the TEST lines from its log. The app's real settings are never used:
    everything is kept in -Root. Pictures of every window are saved in -Root\Data-<Look>.
        .\tools\Test-Start.ps1 -Root "$env:TEMP\McbTest"
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Root, [string[]]$Look = @('Light', 'Dark'))
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$app = Join-Path (Split-Path -Parent $here) 'src\Mix-CD-USB-Builder.ps1'
$ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$fails = 0
foreach ($l in $Look) {
    & (Join-Path $here 'New-TestData.ps1') -Root $Root | Out-Null
    $data = Join-Path $Root "Data-$l"
    Move-Item -LiteralPath (Join-Path $Root 'Data') -Destination $data
    $env:MCB_DATA_DIR = $data; $env:MCB_LOOK = $l; $env:MCB_FAKE_DRIVE = Join-Path $Root 'Stick'
    $env:MCB_SELFTEST = Join-Path $here 'Test-StartHook.ps1'
    $p = Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', "`"$app`"") -PassThru
    if (-not $p.WaitForExit(240000)) { $p.Kill(); Write-Output "FAIL: $l start test didn't finish in 4 minutes"; $fails++ }
    $log = Join-Path $data 'Mix CD & USB Builder.log'
    $lines = @(Get-Content -LiteralPath $log | Where-Object { $_ -match 'TEST|Error' })
    $lines | ForEach-Object { "[$l] $_" }
    $fails += @($lines | Where-Object { $_ -match 'TEST FAIL|Error' }).Count
    if (-not ($lines | Where-Object { $_ -match 'TEST DONE' })) { $fails++; Write-Output "[$l] no TEST DONE line" }
    # Keep this look's pictures beside the next run's data.
    $keep = Join-Path (Split-Path -Parent $Root) ("McbShots-$l")
    if (Test-Path -LiteralPath $keep) { Remove-Item -LiteralPath $keep -Recurse -Force }
    New-Item -ItemType Directory -Path $keep | Out-Null
    Copy-Item -Path (Join-Path $data 'shot-*.png') -Destination $keep
}
foreach ($v in 'MCB_DATA_DIR', 'MCB_LOOK', 'MCB_FAKE_DRIVE', 'MCB_SELFTEST') { Remove-Item "env:$v" -ErrorAction SilentlyContinue }
Write-Output "DONE: $fails failed"
if ($fails) { exit 1 }
