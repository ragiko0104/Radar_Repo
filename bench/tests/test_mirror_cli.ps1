#requires -Version 5.1
Set-StrictMode -Version 2
$ErrorActionPreference='Stop'
$cli = "$PSScriptRoot\..\exp.ps1"
$dir = "$env:TEMP\mirror dry run $([guid]::NewGuid().ToString('N'))"
foreach ($action in 'prepare','simulate','calibrate','verify') {
    $options = @{SessionRoot=$dir;DryRun=$true}
    if ($action -in 'prepare','simulate') {
        $options.StartUs = 64.0225
        $options.ProbeGain = 0.35
    } else {
        $options.Session = "$dir\input"
        $options.CaptureManifest = "$dir\shots.json"
    }
    $text = & $cli mirror $action @options 6>&1 | Out-String -Width 8000
    foreach ($key in 'MIRROR_SESSION=','bench_mirror','MATLAB JSON',$action) {
        if (!$text.Contains($key)) { throw "Missing $key" }
    }
    if ($text -match 'raw_rx|--push|bench_config_dds|bench_raw_capture|bench_replay|bench_awg|board\.upload') {
        throw 'Unexpected hardware path'
    }
    if ($action -in 'prepare','simulate' -and $text -notmatch '"probeGain":0.35') { throw 'Probe override lost' }
}
foreach ($options in @(@{ProbeGain=0},@{ProbeGain=1.5},@{ProbeGain=.5;MaxAuxGain=.4},
    @{AuxStopUs=47},@{AuxStartUs=46.4},@{ColdBoot=$true},@{CalibrationJson='old.json'})) {
    $rejected=$false
    try { & $cli mirror simulate -DryRun -SessionRoot $dir @options } catch { $rejected=$true }
    if (!$rejected) { throw "Unexpected options accepted: $($options.Keys)" }
}
foreach ($action in 'run','calibrate','verify') {
    $rejected=$false
    try { & $cli mirror $action -DryRun -SessionRoot $dir } catch { $rejected=$true }
    if (!$rejected) { throw "Accepted $action without the required files" }
}
if (Test-Path -LiteralPath $dir) { throw 'DryRun wrote files' }
Write-Output 'MIRROR_CLI_OK'
