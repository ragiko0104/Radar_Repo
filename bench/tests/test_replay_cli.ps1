#requires -Version 5.1
# Exercise the public CLI without accessing any hardware or creating sessions.
$ErrorActionPreference='Stop'
$cli = "$PSScriptRoot\..\exp.ps1"
$base = Join-Path $env:TEMP ("replay preview " + [guid]::NewGuid())
function Get-Preview($operation,$arguments) {
    $s = (& $cli replay $operation -DryRun -SessionRoot $base @arguments 6>&1 | Out-String -Width 8000)
    if ($s -match 'COM23|47DRCOUNT|count_board_arm|--push-to both') { throw 'Unwanted board or bias access' }
    return $s
}
function Require-Text($value,$tokens) {
    foreach ($s in $tokens) { if (!$value.Contains($s)) { throw "Missing $s" } }
}
Require-Text (Get-Preview lo @{}) @('dds','--push-lo-truth','markers','bench_lo_eval','stop','REPLAY_LO')
Require-Text (Get-Preview calibrate @{DdsSelfTestSession="$base\lo"}) @('cpis=2 edges=3 periodUs=32000','--count 2 --lead-us 0')
$run = @{CalibrationJson="$base\cal.json";LibraryDir="$base\lib"}
Require-Text (Get-Preview run $run) @('cpis=18 edges=19 periodUs=32000 samples=115200000','--count 18 --lead-us 0','raw_rx.exe','eval','REPLAY_FOCUS=robust','"focus":"robust"')
Require-Text (Get-Preview run ($run+@{LeadUs=1200})) @('periodUs=33200 samples=119520000','--count 18 --lead-us 1200')
Require-Text (Get-Preview eval @{Session="$base\capture";ReplayFocus='Legacy';PhaseMinPowerDb=-12}) @('check_151.py','-12','bench_replay','REPLAY_FOCUS=legacy','"focus":"legacy"')
Require-Text (Get-Preview eval @{Session="$base\capture"}) @('REPLAY_FOCUS=robust','"focus":"robust"')
Require-Text (Get-Preview run ($run+@{ReplayFocus='Legacy'})) @('"focus":"legacy"')
Require-Text (Get-Preview prepare @{LibraryDir="$base\lib"}) @('echoCache','prepare')
$sim = Get-Preview simulate @{LibraryDir="$base\lib"}
Require-Text $sim @('REPLAY_SIMULATION=','"focus":"robust"','simulate','bench_replay','chassis18_H.mat','libraryDir')
if ($sim -match 'raw_rx.exe|--count|--push-lo-truth|LaserConfirmed|bench_raw_capture') { throw 'Simulation touched capture path' }
Require-Text (Get-Preview check @{}) @('bench_replay','check')
Require-Text (Get-Preview stop @{}) @('bench_replay','stop')
$raw = (& $cli raw run -CpiCount 520 -LeadUs 10 -SessionRoot $base -DryRun 6>&1 |Out-String -Width 8000)
Require-Text $raw @('cpis=520 edges=521 periodUs=32010','--count 520 --lead-us 10')
foreach ($bad in @(@{CpiCount=17},@{CpiCount=1024},@{LeadUs=11},@{ReplayFocus='Legacy';PhaseMinPowerDb=3},@{PhaseMinPowerDb=-12},@{ReplayFocus='invalid'},@{LeadUs=-1})) {
    $failed=$false
    try { $null=Get-Preview run ($run+$bad) } catch { $failed=$true }
    if (!$failed) { throw "Accepted invalid argument $($bad.Keys)" }
}
if (Test-Path -LiteralPath $base) { throw 'DryRun wrote a directory' }
Write-Host REPLAY_CLI_PASS
