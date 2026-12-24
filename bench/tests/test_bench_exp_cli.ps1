#requires -Version 5.1
param([string]$OfflinePython, [string]$OfflineFpgaRoot)
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$bench = Split-Path -Parent $PSScriptRoot
$cli = "$bench\exp.ps1"
foreach ($module in 'BenchCommon','BenchParsers','BenchProcess') {
    Import-Module "$bench\lib\$module.psm1" -DisableNameChecking
}
$checks = 0
function Assert-Result {
    param($Condition, [string]$Label)
    if (!$Condition) { throw "FAIL: $Label" }
    $script:checks++
}
function Assert-Rejected {
    param([scriptblock]$Run, [string]$Pattern)
    try { $null = & $Run }
    catch {
        if ($_.Exception.Message -notmatch $Pattern) { throw }
        $script:checks++
        return
    }
    throw "Expected rejection: $Run"
}
function Assert-Preview {
    param([string]$Cmd,[string]$Action,[hashtable]$Opt,[string[]]$Required,[string[]]$Absent)
    if ($Action) { $Opt.SubCommand = $Action }
    if (!$Opt.ContainsKey('SessionRoot')) { $Opt.SessionRoot = $preview }
    $text = & $cli $Cmd @Opt -DryRun 6>&1 | Out-String -Width 8192
    foreach ($token in $Required) { Assert-Result ($text.Contains($token)) "Missing [$token] in $text" }
    foreach ($token in $Absent) { Assert-Result (!$text.Contains($token)) "Unexpected [$token] in $text" }
}

function Assert-PresetOrder {
    param([hashtable]$Options,[string[]]$Steps,[string[]]$Required,[string[]]$Absent)
    $text = & $cli run-preset @Options -SessionRoot $preview -DryRun 6>&1 | Out-String -Width 8192
    $actual = foreach ($match in [regex]::Matches($text,'(?m)^STEP (capture (?:start|stop)|[a-z-]+)\b')) {
        $match.Groups[1].Value
    }
    Assert-Result (($actual -join ',') -eq ($Steps -join ',')) "Wrong order: $actual"
    foreach ($token in $Required) { Assert-Result ($text.Contains($token)) "Missing preset [$token]" }
    foreach ($token in $Absent) { Assert-Result (!$text.Contains($token)) "Unexpected preset [$token]" }
    $text
}

function Test-SelfTestPreviews {
    foreach ($cmd in 'dds-push','eval-latency') { Assert-Preview help $cmd @{} @($cmd) }
    Assert-Preview help lo-eval @{} @('lo-eval','UXR CH2','AUX','40 GSa/s','160 GSa/s','-Channel 1..2','-SampleRateGSa 40')
    Assert-Preview help uxr @{} @('DSOZ592A','50 Mpts','50 MSa/s','CH1,CH2','AUX','-Channels CH2 -Process rv',
        'uxr -CycleEcho -CycleFrames 20 -AllowWithoutRelay -Session $s')
    Assert-Preview help capture @{} @('capture wait -WithUxr -CycleEcho -CycleFrames 20 -AutoStop -Session $s')
    Assert-Preview help preflight @{} @('selftest_dds [-SkipAwg]')
    Assert-Preview help run-preset @{} @('selftest_count','selftest_dds [-Channel 1..2] [-SkipAwg]',
        'UXR CH2','AUX','40 GSa/s','zxt4','33.2 ms','selftest_hrrp','SkipPrereqCheck')
    Assert-Preview preflight '' @{Preset='selftest_dds'} @('Test-Connection 192.168.1.3','Test-Connection 192.168.1.2')
    Assert-Preview preflight '' @{Preset='selftest_dds'; SkipAwg=$true} @('Test-Connection 192.168.1.2') @('192.168.1.3')
    Assert-Preview awg '' @{Waveform='rv_rf'; ApplyMicroMotion=$true} @('"waveform":"rv_rf"','"applyMicroMotion":true') @('"epochSec"')
    Assert-Preview dds '' @{Mode='B'; CycleMode='single'} @('"cycleMode":"single"','"silenceMs":0') @('setBurstCycle')
    Assert-Preview dds-push '' @{} @('--push-lo-truth default10','--lo-push-out','lo_pushed_table.json',
        '--lo-host 192.168.10.1 --lo-port 5000 --lo-board 1','--lo-bind 192.168.10.100 --lo-local-port 12000',
        '--lo-mode step2x10 --lo-pri-sec 0.001 --lo-offset-us -0.095','--lo-sync-status --lo-relock-first --lo-ack-timeout-ms 200'
    ) @('--rv-','--hrrp-','--dry-run')
    Assert-Preview dds-push '' @{Mode='B'; LoOffsetUs=0} @('--lo-mode burst','--lo-offset-us 0')
    $scopeDefaults = @('"dsoIp":"192.168.1.2"','"triggerSource":"AUX"','"triggerSlope":"NEG"','"triggerLevelV":0.4')
    Assert-Preview lo-eval '' @{} ($scopeDefaults + @('bench_lo_eval','"channel":2','"sampleRateHz":40000000000'))
    Assert-Preview lo-eval '' @{SampleRateGSa=160; CaptureDurationMs=0.25} @('"sampleRateHz":160000000000','"captureDurationSec":0.00025')
    Assert-Preview lo-eval '' @{Channel=1; SampleRateGSa=128; CaptureDurationMs=1.25; TimebaseDelayMs=0; NoPlots=$true
        CaptureMat='input data.mat'; PushedTableJson='table.json'} @('bench_lo_eval','"channel":1','"sampleRateHz":128000000000',
        '"captureDurationSec":0.00125','"timebasePositionSec":0','"captureMatPath"','input data.mat','"pushedTableJson"','"noPlots":true')
    Assert-Preview uxr '' @{Process='both'; NoPlots=$true} ($scopeDefaults + @('"channels":["CH1","CH2"]',
        '"processMode":"both"','"noPlots":true','Require running managed relay')) @('"cycleEcho"','"cycleFrames"')
    Assert-Preview uxr '' @{CycleEcho=$true; CycleFrames=19} ($scopeDefaults + @('bench_uxr_capture',
        '"cycleEcho":true','"cycleFrames":19','"channels":["CH1","CH2"]','"processMode":"none"','"doAssess":false'))
    Assert-Preview uxr '' @{CycleEcho=$true; Channels='CH2'} @('"cycleFrames":20','"channels":["CH2"]')
    Assert-Rejected { & $cli uxr -CycleEcho -Assess -DryRun } 'CycleEcho.*Assess'
    Assert-Rejected { & $cli uxr -CycleEcho -Process isar -DryRun } 'CycleEcho.*Process none'
    Assert-Rejected { & $cli uxr -CycleEcho -CycleFrames 0 -DryRun } 'CycleFrames'
    Assert-Rejected { & $cli uxr -CycleEcho -CycleFrames 101 -DryRun } 'CycleFrames'
    Assert-Rejected { & $cli capture wait -CycleEcho -DryRun } 'CycleEcho.*WithUxr'
    Assert-Rejected { & $cli capture start -CycleEcho -DryRun } 'Invalid option'
    Assert-Preview ila '' @{Target='count'; Immediate=$true; TimeoutSec=7} @('47DRCOUNT001A','count_ila_export.tcl',
        "-ltx $($p.CountRoot)\myrftest_udp_vio_v1.ltx",
        '-timeout_ms 7000 -immediate','count_stage_timing.py','--clock-mhz 200.0 --out','--json-out','count_ila_timing.json'
    ) @('47DRHRRP','-program','-timeout_sec')
    Assert-Preview eval-latency '' @{} @('latency_summary.json') @('Start-Process','vivado.bat')
    Assert-Rejected { & $cli ila -Target all -DryRun } 'Target'
    Assert-Rejected { & $cli lo-eval -Channel 0 -DryRun } 'Channel'
    Assert-Rejected { & $cli lo-eval -Channel 4 -DryRun } 'Channel'
    Assert-Rejected { & $cli lo-eval -Channels CH1 -DryRun } 'Invalid option'
    Assert-Rejected { & $cli uxr -Channel 1 -DryRun } 'Invalid option'
    Assert-Rejected { & $cli lo-eval -SampleRateGSa 32 -DryRun } 'SampleRateGSa'
    Assert-Rejected { & $cli lo-eval -CaptureDurationMs 0 -DryRun } 'CaptureDurationMs'
    Assert-Rejected { & $cli dds-push -RangeOffsetM 1 -DryRun } 'Invalid option'
    Assert-Rejected { & $cli dds -CycleMode single -SilenceMs 1.2 -DryRun } 'Single burst'
    Assert-Rejected { & $cli eval-single -Waveform rv_rf -DryRun } 'only with awg'
    Assert-Rejected { & $cli awg -ApplyMicroMotion -DryRun } 'Invalid option'
    Assert-Rejected { & $cli run-preset -Preset selftest_dds -ColdBoot -DryRun } 'Invalid option'
    Assert-Rejected { & $cli run-preset -Preset selftest_count -NoRvError -DryRun } 'Invalid option'
    $null = Assert-PresetOrder @{Preset='selftest_count'; ColdBoot=$true; WithIla=$true} @(
        'init','preflight','boot','arm','awg','uxr','dryrun','ila') @('47DRCOUNT001A','"waveform":"rv_rf"',
        '"applyMicroMotion":false','RV IF tap on UXR CH2','"channels":["CH2"]','"processMode":"rv"','-AllowWithoutRelay',
        '--max-frames 10','count_stage_timing.py','selftest_count_result.json') @('47DRHRRP','STEP dds','Require running managed relay')
    $null = Assert-PresetOrder @{Preset='selftest_count'; SkipAwg=$true} @(
        'init','preflight','arm','uxr','dryrun') @('targets_truth.json') @('192.168.1.3','STEP awg','STEP boot','STEP ila')
    $trace = Assert-PresetOrder @{Preset='selftest_dds'} @('init','preflight','dds','dds-push','awg','lo-eval') @(
        'Test-Connection 192.168.1.3','Test-Connection 192.168.1.2','"waveform":"zxt4"','"channel":2',
        'chassis18_H.mat','--push-lo-truth','targets_truth.json','"sampleRateHz":40000000000',
        '"captureDurationSec":0.001','"timebasePositionSec":0.0012','"pushedTableJson"','selftest_dds_result.json'
    ) @('xsct.bat','COM23','STEP arm','--rv-port','--hrrp-host')
    Assert-Result ($trace -match '(?s)CONFIRM \.1 SD .*B12.*paused.*attenuator.*UXR CH2.*STEP dds ') 'DDS wiring before configuration'
    Assert-Result ($trace -match '(?s)STEP awg .*CONFIRM LO_PUSH_PASS.*AWG CH3\+.*33\.2 ms.*B12.*UXR AUX negative edge at 0\.4 V.*UXR CH2.*STEP lo-eval') 'DDS trigger before capture'
    $null = Assert-PresetOrder @{Preset='selftest_dds'; SkipAwg=$true; Channel=1} @(
        'init','preflight','dds','dds-push','lo-eval') @('Test-Connection 192.168.1.2','attenuator to UXR CH1',
        'CONFIRM LO_PUSH_PASS','33.2 ms','UXR CH1 ready','"channel":1') @('STEP awg','192.168.1.3','UXR CH2 ready')
    $steps = @('init','preflight','boot','arm','dds','awg','dryrun','capture start','uxr','ila','capture stop','eval-single','eval-latency')
    $trace = Assert-PresetOrder @{Preset='selftest_hrrp'; ColdBoot=$true; Mode='B'} $steps @(
        '.1 LO restored to mixer','.3 RV IF restored to UXR CH2','CONFIRM selftest_count','CONFIRM selftest_dds','"waveform":"zxt4"','"channels":["CH1"]','"processMode":"isar"',
        'hrrp_stage_timing.py','selftest_hrrp_result.json','--lo-mode burst','--no-gui') @('-rcmc_radius')
    Assert-Result ($trace -match '(?s)CONFIRM selftest_dds.*STEP init.*WAIT complete_cpi >= 20.*STEP uxr .*?"targetsJson".*?targets_truth.json') 'HRRP wait and truth'
    $null = Assert-PresetOrder @{Preset='selftest_hrrp'; ColdBoot=$true; SkipPrereqCheck=$true} $steps @(
        'SKIP selftest_count','CONFIRM .1 SD') @('CONFIRM selftest_count','CONFIRM selftest_dds')
}

function Test-CalibrationJsonPreviews {
    param([string]$Base, [string]$Offsets)
    $template = "$bench\profiles\selftest_calibration.json"
    $cfg = Read-BenchCalibrationConfig $template
    Assert-Result ($cfg.path -eq $template -and ($cfg.countSession -or $cfg.ddsSession)) 'repository calibration template'

    $path = "$Base\selftest calibration.json"
    $opts = @{SessionRoot=$Base; CalibrationJson=$path}
    Assert-Rejected { & $cli dryrun @opts -DryRun } 'Missing CalibrationJson'
    foreach ($sessions in @{countSession='count'; ddsSession='dds'}, @{countSession="$Base\count"; ddsSession="$Base\dds"}) {
        Write-BenchText $path (ConvertTo-Json $sessions)
        Assert-Preview dryrun '' $opts @("calibrationJson='$path'",$Offsets)
        Assert-Preview capture start ($opts.Clone()) @("calibrationJson='$path'",$Offsets)
        $text = & $cli run-preset -Preset selftest_hrrp @opts -DryRun 6>&1 | Out-String -Width 8192
        Assert-Result ([regex]::Matches($text,[regex]::Escape($Offsets)).Count -eq 2) 'JSON offsets for HRRP dryrun and capture'
        foreach ($side in 'count','dds') {
            Assert-Result ($text.Contains("Only raw calibration data available in $Base\$side")) "confirm raw $side data"
        }
    }
    foreach ($name in 'single_zxt4','single_rcs10','multiframe') {
        Assert-Preview run-preset '' ($opts + @{Preset=$name}) @("calibrationJson='$path'",$Offsets)
    }
    Assert-Preview dryrun '' ($opts + @{AutoCalibrate=$true; LoOffsetUs=0}) @('CLI override','--range-offset-m -32.55 --lo-offset-us 0')
    Write-BenchText $path '{"countSession":"count","ddsSession":"missing"}'
    Assert-Preview dryrun '' ($opts + @{DdsSelfTestSession='dds'}) @($Offsets)
    Write-BenchText $path '{"countSession":"missing","ddsSession":"dds"}'
    Assert-Preview dryrun '' ($opts + @{CountSelfTestSession='count'; RangeOffsetM=0}) @('--range-offset-m 0 --lo-offset-us -0.141')

    Write-BenchText $path '{"countSession":" count ","note":"RV only"}'
    $cfg = Read-BenchCalibrationConfig $path
    Assert-Result ($cfg.countSession -eq 'count' -and $null -eq $cfg.ddsSession) 'trimmed count and absent DDS'
    Assert-Preview dryrun '' $opts @('--range-offset-m -32.55 --lo-offset-us -0.095')
    Write-BenchText $path '{"countSession":"  ","ddsSession":"dds","comment":"LO only"}'
    Assert-Result ($null -eq (Read-BenchCalibrationConfig $path).countSession) 'blank count normalized to null'
    Assert-Preview dryrun '' $opts @('--range-offset-m -90 --lo-offset-us -0.141')

    foreach ($bad in '{}','{"countSession":"","ddsSession":" "}','{"countSession":null}') {
        Write-BenchText $path $bad
        Assert-Rejected { & $cli dryrun @opts -DryRun } 'at least one.*countSession.*ddsSession'
    }
    foreach ($bad in '[{"countSession":"count"}]','[]','null','"count"','42') {
        Write-BenchText $path $bad
        Assert-Rejected { & $cli dryrun @opts -DryRun } 'JSON object'
    }
    Write-BenchText $path '{"countSession":'
    Assert-Rejected { & $cli dryrun @opts -DryRun } 'Cannot read calibration JSON'
    Write-BenchText $path '{"countSession":["count"]}'
    Assert-Rejected { & $cli dryrun @opts -DryRun } 'string.*countSession'
    Write-BenchText $path '{"countSession":"count","ddsSesion":"dds"}'
    Assert-Rejected { & $cli dryrun @opts -DryRun } 'Unknown.*ddsSesion'
    Assert-Rejected { & $cli run-preset -Preset selftest_dds @opts -DryRun } 'Invalid option'
}

function Test-CalibrationPreviews {
    $base = "$root\calibration"
    $count = "$base\count"
    $dds = "$base\dds"
    foreach ($dir in "$count\dryrun_01","$count\dryrun_02",$dds) { [void][IO.Directory]::CreateDirectory($dir) }
    $rvPath = "$count\dryrun_01\rv_error_summary.json"
    $loPath = "$dds\lo_eval_01.json"
    # The newest measurements need not have the highest filename.
    Write-BenchText "$count\dryrun_02\rv_error_summary.json" '{"suggest_range_offset_m":-99}'
    Write-BenchText "$dds\lo_eval_02.json" '{"commonOffsetUs":9}'
    [IO.File]::SetLastWriteTimeUtc("$count\dryrun_02\rv_error_summary.json",[datetime]::UtcNow.AddDays(-1))
    [IO.File]::SetLastWriteTimeUtc("$dds\lo_eval_02.json",[datetime]::UtcNow.AddDays(-1))
    Write-BenchText $rvPath '{"matched_targets":10,"suggest_range_offset_m":-32.55,"suggest_lo_offset_us":-0.358}'
    Write-BenchText $loPath '{"commonOffsetUs":0.141}'
    $opts = @{SessionRoot=$base; AutoCalibrate=$true; CountSelfTestSession='count'; DdsSelfTestSession=$dds}
    $offsets = '--range-offset-m -32.55 --lo-offset-us -0.141'
    Test-CalibrationJsonPreviews $base $offsets
    Assert-Preview dryrun '' $opts @('AUTO_CAL',$rvPath,$loPath,'-commonOffsetUs','RangeOffsetM=-32.55 LoOffsetUs=-0.141',$offsets)
    Assert-Preview capture start ($opts + @{ShowGui=$true}) @($offsets,'hrrp_realtime_isar_viewer.py') @('--no-gui')
    Assert-Preview dryrun '' ($opts + @{LoOffsetUs=-0.2}) @('CLI override','--range-offset-m -32.55 --lo-offset-us -0.2')
    Assert-Preview capture start ($opts + @{RangeOffsetM=0}) @('--range-offset-m 0 --lo-offset-us -0.141','--no-gui')
    foreach ($name in 'selftest_hrrp','single_zxt4','single_rcs10','multiframe') {
        $text = & $cli run-preset -Preset $name @opts -ShowGui -DryRun 6>&1 | Out-String -Width 8192
        Assert-Result ([regex]::Matches($text,'(?m)^AUTO_CAL ').Count -eq 1) "$name calibrates once"
        Assert-Result ([regex]::Matches($text,[regex]::Escape($offsets)).Count -eq 2) "$name dryrun and capture offsets"
        Assert-Result ($text.Contains('hrrp_realtime_isar_viewer.py') -and !$text.Contains('--no-gui')) "$name GUI"
    }

    # Self-test reports take priority over raw files. Zero is a real measurement.
    $countResult = "$count\selftest_count_result.json"
    $ddsResult = "$dds\selftest_dds_result.json"
    Write-BenchText $countResult '{"passed":true}'
    Write-BenchText $ddsResult '{"passed":true}'
    Assert-Preview dryrun '' $opts @($rvPath,$loPath,$offsets)
    Write-BenchText $countResult '{"passed":true,"rv":{"matched_targets":1,"range_err_m":{"mean":12.5}}}'
    Write-BenchText $ddsResult '{"passed":true,"lo":{"commonOffsetUs":0}}'
    $cal = Get-BenchSelfTestCalibration -CountSession $count
    Assert-Result ($cal.countSource -eq $countResult -and $cal.rangeOffsetM -eq -12.5 -and
        $null -eq $cal.loOffsetUs -and $null -eq $cal.commonOffsetUs -and $null -eq $cal.ddsSource) 'count only, negate mean'
    $cal = Get-BenchSelfTestCalibration -DdsSession $dds
    Assert-Result ($cal.ddsSource -eq $ddsResult -and $cal.commonOffsetUs -eq 0 -and $cal.loOffsetUs -eq 0 -and
        $null -eq $cal.rangeOffsetM -and $null -eq $cal.countSource) 'DDS only, zero delay'
    Assert-Preview run-preset '' ($opts + @{Preset='selftest_hrrp'}) @("CHECK $countResult","CHECK $ddsResult",
        '--range-offset-m -12.5 --lo-offset-us 0','--no-gui')
    $jsonOpts = @{SessionRoot=$base; Preset='selftest_hrrp'; CalibrationJson="$base\prerequisites.json"}
    Write-BenchText $jsonOpts.CalibrationJson '{"countSession":"count","ddsSession":"dds"}'
    Assert-Preview run-preset '' $jsonOpts @("CHECK $countResult passed=true","CHECK $ddsResult passed=true",
        '--range-offset-m -12.5 --lo-offset-us 0')
    Assert-Preview dryrun '' @{AutoCalibrate=$true; CountSelfTestSession=$count} @('--range-offset-m -12.5 --lo-offset-us -0.095')
    Assert-Preview dryrun '' @{SessionRoot=$base; AutoCalibrate=$true; DdsSelfTestSession='dds'} @('--range-offset-m -90 --lo-offset-us 0')
    Write-BenchText $ddsResult '{"passed":false,"lo":{"commonOffsetUs":0.14}}'
    Assert-Rejected { & $cli run-preset -Preset selftest_hrrp @opts -DryRun } 'Prerequisite failed'
    Assert-Rejected { & $cli run-preset @jsonOpts -DryRun } 'Prerequisite failed'
    Write-BenchText $ddsResult '{"lo":{"commonOffsetUs":"Infinity"}}'
    Assert-Rejected { & $cli dryrun @opts -DryRun } 'finite.*commonOffsetUs'
    Write-BenchText $ddsResult '{"lo":{}}'
    Assert-Rejected { Get-BenchSelfTestCalibration -DdsSession $dds } 'commonOffsetUs.*selftest_dds_result'
    Write-BenchText $ddsResult '{"lo":'
    Assert-Rejected { Get-BenchSelfTestCalibration -DdsSession $dds } 'calibration JSON.*selftest_dds_result'
    Write-BenchText $countResult '{"rv":{"matched_targets":0,"suggest_range_offset_m":1}}'
    Assert-Rejected { & $cli dryrun @opts -DryRun } 'matched_targets'
    Write-BenchText $countResult '{"rv":{"matched_count":0,"suggest_range_offset_m":null}}'
    Assert-Rejected { Get-BenchSelfTestCalibration $count } 'matched_count'
    Write-BenchText $countResult '{"rv":{"suggest_range_offset_m":1.7976931348623157e308}}'
    Assert-Result ((Get-BenchSelfTestCalibration $count).rangeOffsetM -eq [double]::MaxValue) 'finite JSON double'
    foreach ($bad in 'null','"NaN"','false','""','[1]') {
        Write-BenchText $countResult ('{"rv":{"suggest_range_offset_m":'+$bad+'}}')
        Assert-Rejected { Get-BenchSelfTestCalibration $count } 'finite.*suggest_range_offset_m'
    }
    Assert-Preview dryrun '' @{CountSelfTestSession=$count; DdsSelfTestSession='missing'} @(
        '--range-offset-m -90 --lo-offset-us -0.095') @('AUTO_CAL')
    Assert-Rejected { & $cli dryrun -AutoCalibrate -DryRun } 'AutoCalibrate.*CountSelfTestSession.*DdsSelfTestSession'
    Assert-Rejected { & $cli capture start -AutoCalibrate -DdsSelfTestSession missing -SessionRoot $base -DryRun } 'Missing session'
    Assert-Rejected { & $cli dryrun -AutoCalibrate -CountSelfTestSession $base -DryRun } 'rv_error_summary'
    Assert-Rejected { & $cli run-preset -Preset selftest_count @opts -DryRun } 'Invalid option'
    Assert-Rejected { & $cli dryrun -ShowGui -DryRun } 'Invalid option'
    Assert-Rejected { & $cli capture start -ShowGui -Receiver udp -DryRun } 'ShowGui.*viewer'
    Assert-Rejected { & $cli capture start -ShowGui -NoIsarRender -DryRun } 'ShowGui.*NoIsarRender'
    Assert-Rejected { & $cli run-preset -Preset single_zxt4 -ShowGui -Receiver udp -DryRun } 'ShowGui.*viewer'
    Assert-Rejected { & $cli run-preset -Preset multiframe -ShowGui -NoIsarRender -DryRun } 'ShowGui.*NoIsarRender'
}

function Test-SelfTestOffline {
    # Run the real orchestration and acceptance checks with local stage doubles.
    . "$bench\lib\BenchPreset.ps1"
    $cfg = Resolve-BenchModeConfig $p A
    $sessionRoot = $root; $tag = ''; $targetIndices = '1'; $targetsJson = ''
    $dryRun = $false; $yes = $true; $coldBoot = $false; $skipAwg = $false; $withIla = $false; $noPlots = $true
    $rvMatchGateM = 500; $loOffsetUs = -0.095; $rangeOffsetM = -90; $delayUs = 1200; $rcmcRadius = 250
    $channel = 2; $sampleRateGSa = 40; $captureDurationMs = 1; $timebaseDelayMs = 1.2
    $waitTimeoutSec = 1; $maxCpiFrames = 1; $skipPrereqCheck = $false; $receiver = 'viewer'
    $autoCalibrate = $false; $showGui = $false
    $state = @{stopped=$false; loOk=$true; failIla=$false; full=10}
    function Get-BenchManagedProcesses { [pscustomobject]@{service='relay'; state='running'} }
    function Get-BenchCaptureStats { [pscustomobject]@{complete_cpi=1; lo_error=0} }
    function Invoke-OfflineSelfTestStage {
        param($Command,$SubCommand,$Session,$MaxFrames)
        switch ($Command) {
            init { "SESSION=$folder" }
            dryrun {
                if ($MaxFrames -eq 10) {
                    [void][IO.Directory]::CreateDirectory("$Session\dryrun_01")
                    $rv = @{frame_count=10; full_detect_frames=$state.full; expected_targets_per_frame=1; full_detect_rate=1
                            skipped_frame_ids=0; frame_dt_ms=@{count=9}; proc_latency_us=@{count=10}}
                    Write-BenchText "$Session\dryrun_01\rv_error_summary.json" (ConvertTo-Json $rv)
                }
                [pscustomobject]@{Passed=$true}
            }
            uxr {
                [void][IO.Directory]::CreateDirectory("$Session\uxr")
                Write-BenchText "$Session\uxr\uxr_1.json" '{"processing":{"rv":{"expectedCount":1,"detectedCount":1,"matchedCount":1},"isar":{"targetCount":1,"validCount":1}}}'
            }
            dds-push { Write-BenchText "$Session\lo_pushed_table.json" '{"lo_active_targets":1}' }
            lo-eval {
                $lo = @{passed=$state.loOk; expectedCount=1; matchedCount=1; missingCount=0; extraCount=0}
                Write-BenchText "$Session\lo_eval_1.json" (ConvertTo-Json $lo)
            }
            capture { $state.stopped = $SubCommand -eq 'stop' }
            ila { if ($state.failIla) { throw 'Offline ILA failure' } }
            eval-single {
                [void][IO.Directory]::CreateDirectory("$Session\eval_single")
                Write-BenchText "$Session\eval_single\eval_1.json" '{"targetCount":1,"metrics":{"ncc":0.95}}'
            }
            eval-latency {
                [pscustomobject]@{proc_latency_us=@{count=1}; hrrp=@{count=1}
                    host=@{rx_to_hrrp_tx_us=@{count=1}; rx_to_lo_tx_us=@{count=1}; lo_tx_to_ack_us=@{count=1}; rx_to_lo_ack_us=@{count=1}}
                    ila=@{hrrp_ms=@{'processing start to MAC complete'=@{max=20}}}}
            }
        }
    }
    foreach ($preset in 'selftest_count','selftest_dds','selftest_hrrp') {
        $folder = New-BenchSession $root -TargetIndices '1'
        Invoke-BenchPreset 'Invoke-OfflineSelfTestStage'
        $result = Read-SelfTestReport $folder "$($preset)_result.json"
        Assert-Result ($result.passed -and $result.expectedCount -eq 1) "$preset accepted"
        if ($preset -eq 'selftest_count') { $countSelfTestSession = $folder; $state.full = 9 }
        if ($preset -eq 'selftest_dds') { $ddsSelfTestSession = $folder; $state.loOk = $false }
        if ($preset -eq 'selftest_hrrp') {
            Assert-Result $state.stopped 'stop after ILA'
            $state.failIla = $true
        }
        $folder = New-BenchSession $root -TargetIndices '1'
        Assert-Rejected { Invoke-BenchPreset 'Invoke-OfflineSelfTestStage' } 'Incomplete RV|Incomplete LO|Offline ILA failure'
        $result = Read-SelfTestReport $folder "$($preset)_result.json"
        Assert-Result (!$result.passed -and $result.error) "$preset archived failure"
    }
    Assert-Result $state.stopped 'stop after ILA failure'
    Assert-Rejected { & $cli run-preset -Preset selftest_hrrp -CountSelfTestSession $folder -DryRun } 'Missing prerequisite'
    foreach ($invalid in 'false','"false"','"true"','null','1') {
        Write-BenchText "$folder\selftest_dds_result.json" ('{"passed":'+$invalid+'}')
        Assert-Rejected { & $cli run-preset -Preset selftest_hrrp -CountSelfTestSession $countSelfTestSession -DdsSelfTestSession $folder -DryRun } 'Prerequisite failed'
    }
}

function Test-PresetTimeoutOffline {
    param([string]$Folder)
    # Use the real preset and wait functions. All stages and process state
    # are local doubles, so even the non-preview path cannot start tools.
    . "$bench\lib\BenchPreset.ps1"
    $trace = [Collections.Generic.List[string]]::new()
    function Invoke-OfflineStage {
        param($Command,$SubCommand,$FirstFrameId,$ScheduleOnly,$BatchIndex)
        $trace.Add("$Command $SubCommand".Trim())
        if ($Command -eq 'init') { "SESSION=$Folder" }
        if ($Command -eq 'dryrun') { [pscustomobject]@{rv_frame_id=4294967295L} }
        if ($Command -eq 'awg') {
            Assert-Result ($FirstFrameId -eq 0) 'preset wraps dryrun ID'
            if (!$ScheduleOnly) { Assert-Result ($BatchIndex -eq 1) 'only first batch before timeout' }
        }
    }
    function Get-BenchManagedProcesses {
        foreach ($service in 'relay','receiver') { [pscustomobject]@{service=$service; state='running'} }
    }
    $preset = 'multiframe'; $cfg = Resolve-BenchModeConfig $p A
    $dryRun = $false; $yes = $true; $tag = ''; $coldBoot = $false; $skipAwg = $false
    $epochs = '0,0.2'; $targetModel = 'zxt4'; $sessionRoot = $root; $fullFrameSamples = 2124800000L
    $delayUs = 1200; $rcmcRadius = 250; $loOffsetUs = -0.095; $rangeOffsetM = -90
    $waitTimeoutSec = 1; $noEval = $false
    $cyclicPlayback = $false; $compensateRvDelay = $false; $targetIndices = ''; $targetsJson = ''
    $rvMatchGateM = 500; $noRvError = $false; $rvErrorInterval = 0
    $receiver = 'viewer'; $noIsarRender = $false; $savePng = $false; $showGui = $false
    $viewerPhaseComp = 'dominant'; $computeBackend = 'auto'
    Assert-Rejected { Invoke-BenchPreset 'Invoke-OfflineStage' } 'Capture timeout'
    Assert-Result (($trace -join ',') -eq 'init,preflight,arm,dds,dryrun,awg,capture start,awg,capture stop') 'timeout cleanup and no eval'

    # In cyclic mode the receiver can exit on its own exactly at the requested count.
    $trace.Clear()
    $cyclicPlayback = $true; $epochStepSec = 0.125; $maxCpiFrames = 30
    $expectedCycleLength = 12; $cyclicStrategy = 'merge_cycles'; $withIla = $false; $withUxr = $false
    function Get-BenchManagedProcesses { [pscustomobject]@{service='relay'; state='running'} }
    function Get-BenchCaptureStats { [pscustomobject]@{complete_cpi=30; lo_error=0} }
    Invoke-BenchPreset 'Invoke-OfflineStage'
    Assert-Result (($trace -join ',') -eq 'init,preflight,arm,dds,dryrun,capture start,capture stop,eval-md') 'cyclic success and cleanup'
    $trace.Clear()
    $maxCpiFrames = 31
    Assert-Rejected { Invoke-BenchPreset 'Invoke-OfflineStage' } 'Receiver exited before completion'
    Assert-Result ($trace[-1] -eq 'capture stop') 'cyclic early exit cleanup'

    # Let the viewer finish only after the final CPI has been counted.
    function Get-BenchManagedProcesses {
        param($Session,$Service='all')
        if ($Service -ne 'receiver') { [pscustomobject]@{service='relay'; state='running'} }
        if ($trace.Contains('rendering')) { $trace.Add('viewer exited'); return }
        if ($trace.Contains('complete')) { $trace.Add('rendering') }
        [pscustomobject]@{service='receiver'; state='running'}
    }
    function Get-BenchCaptureStats {
        $trace.Add('complete')
        [pscustomobject]@{complete_cpi=30; lo_error=0}
    }
    function Test-BenchBatchProgress { $true }
    $trace.Clear()
    $maxCpiFrames = 30
    Invoke-BenchPreset 'Invoke-OfflineStage'
    Assert-Result (($trace -join ',') -match 'complete,rendering,viewer exited,capture stop') 'max-frames viewer exits before stop'
    # Scheduled playback has no --max-frames. SavePng alone needs the grace period.
    $trace.Clear()
    $cyclicPlayback = $false; $maxCpiFrames = 0; $savePng = $true; $skipAwg = $true
    Invoke-BenchPreset 'Invoke-OfflineStage'
    Assert-Result (($trace -join ',') -match 'complete,rendering,viewer exited,capture stop') 'scheduled PNG flush before stop'
    $trace.Clear()
    $savePng = $false
    Invoke-BenchPreset 'Invoke-OfflineStage'
    Assert-Result (($trace -join ',') -match 'complete,capture stop') 'no grace for an unbounded viewer without PNGs'
}

function Test-CaptureStartOffline {
    param([string]$BiasCsv)
    $dir = New-BenchSession $root B
    $path = "$dir\logs\capture_meta.json"
    # Load the CLI's own setup, then simulate both READY banners and port ownership locally.
    $extra = @{}
    if ($BiasCsv) { $extra.BiasKhz = $BiasCsv }
    . $cli capture start -Session $dir -MaxCpiFrames 15 @extra -DryRun 6>$null
    Assert-Result (![IO.File]::Exists($path)) 'capture start preview did not write metadata'
    $DryRun = $false
    $p.Python = "$dir\unused.exe"
    function Assert-FreePorts {}
    function Start-BenchManagedProcess {
        param($Session,$Name)
        Assert-Result (![IO.File]::Exists($path)) "metadata not published before $Name starts"
        $log = "$Session\logs\$Name.log"
        Write-BenchText $log 'READY HRRP READY RV'
        [pscustomobject]@{pid=123; stdout_log=$log}
    }
    function Get-BenchManagedProcesses { [pscustomobject]@{state='running'} }
    function Get-BenchUdpPortOwners {
        param([int[]]$Ports)
        foreach ($port in $Ports) { [pscustomobject]@{LocalPort=$port; OwningProcess=123} }
    }
    Start-Capture
    $saved = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($path))
    Assert-Result ([IO.File]::ReadAllBytes($path)[0] -eq 123 -and $saved.max_cpi_frames -eq 15 -and
        $saved.receiver -eq 'viewer' -and $saved.mode -eq 'B' -and [datetime]::Parse($saved.started_at)) 'capture metadata without BOM'
    if ($BiasCsv) {
        Assert-Result ($saved.bias_khz -is [string] -and $saved.bias_khz -eq $BiasCsv) 'capture bias CSV on disk'
    } else {
        Assert-Result ($saved.PSObject.Properties.Name -notcontains 'bias_khz') 'no implicit capture bias'
    }
}

function Test-CaptureWaitOffline {
    param([byte[]]$Payload)
    $dir = New-BenchSession $root B
    $path = "$dir\logs\capture_meta.json"
    $hint = 'positive integer.*-MaxCpiFrames.*capture start.*-MaxCpiFrames.*capture wait'
    Assert-Preview capture wait @{Session=$dir} @('WAIT complete_cpi >= max_cpi_frames from capture_meta.json timeout=180 s') @(
        'bench_uxr_capture','hrrp_ila_export','Stop-BenchManagedProcess')
    Assert-Rejected { & $cli capture wait -Session $dir } $hint
    foreach ($bad in '{"max_cpi_frames":0}','{"max_cpi_frames":1.5}','{}','{') {
        Write-BenchText $path $bad
        Assert-Rejected { & $cli capture wait -Session $dir } $hint
    }
    Write-BenchText $path '{"max_cpi_frames":15}'
    Assert-Preview capture wait @{Session=$dir; MaxCpiFrames=0} @('WAIT complete_cpi >= 15 timeout=180 s')
    Assert-Preview capture wait @{Session=$dir; WithUxr=$true; NoPlots=$true; WaitTimeoutSec=7} @(
        'WAIT complete_cpi >= 15 timeout=7 s','"mode":"B"','"targetsJson"','targets_truth.json','"noPlots":true'
    ) @('"cycleEcho"','"cycleFrames"')
    $trace = & $cli capture wait -WithUxr -CycleEcho -CycleFrames 20 -AutoStop -DryRun -Session $dir 6>&1 | Out-String -Width 8192
    Assert-Result ($trace -match '(?s)WAIT complete_cpi >= 15.*bench_uxr_capture.*Stop-BenchManagedProcess ' -and
        $trace.Contains("Stop-BenchManagedProcess $dir all") -and !$trace.Contains('Require running managed relay')) 'cycle capture before AutoStop'
    Assert-Result ($trace.Contains('"cycleEcho":true') -and $trace.Contains('"cycleFrames":20') -and
        $trace.Contains('"channels":["CH1","CH2"]') -and $trace.Contains('"processMode":"none"') -and
        $trace.Contains('"doAssess":false') -and !$trace.Contains('"targetsJson"')) 'raw cycle capture on both channels'
    Assert-Rejected { & $cli uxr -CycleEcho -Session $dir -DryRun } 'No running relay.*-AllowWithoutRelay'
    Assert-Preview uxr '' @{Session=$dir; CycleEcho=$true; CycleFrames=20; AllowWithoutRelay=$true} @(
        'bench_uxr_capture','"cycleEcho":true','"channels":["CH1","CH2"]') @('Require running managed relay')
    $trace = & $cli capture wait -MaxCpiFrames 20 -WithUxr -WithIla -AutoStop -DryRun -Session $dir 6>&1 | Out-String -Width 8192
    Assert-Result ($trace -match '(?s)WAIT complete_cpi >= 20 timeout=180 s.*bench_uxr_capture.*hrrp_ila_export.tcl.*hrrp_stage_timing.py.*Stop-BenchManagedProcess ' -and
        $trace.Contains('"channels":["CH1"]') -and $trace.Contains('"processMode":"isar"') -and
        $trace.Contains('"noPlots":false') -and $trace.Contains("Stop-BenchManagedProcess $dir all")) 'capture wait preview order and override'
    Assert-Result (!(Get-ChildItem -LiteralPath "$dir\logs" -Filter 'matlab_cfg_*') -and
        ![IO.Directory]::Exists("$dir\ila")) 'capture wait preview did not write files'
    Assert-Rejected { & $cli capture wait -Session $dir -Service all -DryRun } 'Invalid option'
    Assert-Rejected { & $cli capture start -Session $dir -AutoStop -DryRun } 'Invalid option'

    Write-BenchText $path '{"max_cpi_frames":1}'
    $sleepArgs = @('-NoProfile','-Command','Start-Sleep -Seconds 60')
    try {
        $null = Start-BenchManagedProcess $dir relay "$PSHOME\powershell.exe" $sleepArgs
        $null = Start-BenchManagedProcess $dir receiver "$PSHOME\powershell.exe" $sleepArgs
        Assert-Rejected { & $cli capture wait -Session $dir -WaitTimeoutSec 1 } 'Timed out waiting for complete_cpi >= 1 \(got 0\)'
        Stop-BenchManagedProcess $dir receiver
        Assert-Rejected { & $cli capture wait -Session $dir -WaitTimeoutSec 1 } 'Receiver exited'
        [IO.File]::WriteAllBytes("$dir\cpi_ok.bin",$Payload)
        Write-BenchText "$dir\frame_manifest.jsonl" '{"rv_frame_id":1,"lo_error":0}'
        $trace = & $cli capture wait -Session $dir -WaitTimeoutSec 1 6>&1 | Out-String
        Assert-Result ($trace.Contains('WAIT complete_cpi=1/1 lo_error=0') -and
            (Get-BenchManagedProcesses $dir relay).state -eq 'running') 'full CPI with exited receiver keeps relay'
        Write-BenchText "$dir\frame_manifest.jsonl" '{"rv_frame_id":1,"lo_error":1}'
        Assert-Rejected { & $cli capture wait -Session $dir -WaitTimeoutSec 1 -AutoStop } 'LO error during capture'
        Assert-Result ((Get-BenchManagedProcesses $dir relay).state -eq 'exited') 'LO error triggers AutoStop despite full CPI'
        Write-BenchText "$dir\frame_manifest.jsonl" '{"rv_frame_id":1,"lo_error":0}'
        Assert-Rejected { & $cli capture wait -Session $dir -WaitTimeoutSec 1 } 'Relay exited'

        # Keep the real CLI and config writer, substituting only the instrument executables.
        $fake = "$dir\capture_tools.cmd"
        $stubProfile = "$dir\capture.psd1"
        Write-BenchText $stubProfile ($profileText.Replace($p.Python,$fake).Replace($p.Vivado,$fake).Replace($p.Matlab,$fake))
        Write-BenchText $fake (@('@echo off','if "%1"=="-batch" exit /b 0','if "%1"=="-mode" exit /b 0',
            'if not "%3"=="--out" exit /b 9','>%4 echo cpi,measurement,ms_at_200MHz,status',
            '>>%4 echo 1,processing start to MAC complete,18,ok') -join [Environment]::NewLine)
        $null = Start-BenchManagedProcess $dir relay "$PSHOME\powershell.exe" $sleepArgs
        $trace = & $cli capture wait -Session $dir -Profile $stubProfile -WithUxr -WithIla -NoPlots -AutoStop -WaitTimeoutSec 1 6>&1 | Out-String -Width 8192
        $config = Get-ChildItem -LiteralPath "$dir\logs" -Filter 'matlab_cfg_uxr_*.json'
        $job = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($config.FullName))
        Assert-Result ($job.mode -eq 'B' -and $job.targetsJson -eq "$dir\targets_truth.json" -and $job.noPlots -and
            $job.processMode -eq 'isar' -and ($job.channels -join ',') -eq 'CH1') 'capture wait UXR config'
        Assert-Result ($trace -match '(?s)bench_uxr_capture.*hrrp_ila_export.tcl.*CPI 1 processing' -and
            (Get-BenchManagedProcesses $dir relay).state -eq 'exited') 'AutoStop after UXR and HRRP ILA'

        $null = Start-BenchManagedProcess $dir relay "$PSHOME\powershell.exe" $sleepArgs
        Write-BenchText "$dir\targets_truth.json" '{"targets":[]}'
        Assert-Rejected { & $cli capture wait -Session $dir -Profile $stubProfile -WithUxr -AutoStop } 'TargetsJson'
        Assert-Result ((Get-BenchManagedProcesses $dir relay).state -eq 'exited') 'AutoStop on invalid UXR truth'
    } finally {
        Stop-BenchManagedProcess $dir all
    }
}

function Test-AwgCacheOffline {
    $folder = "$root\H3 cache"
    $targets = "$bench\profiles\targets_h3_varvel10.json"
    $truth = Resolve-BenchTargetsConfig -TargetsJson $targets
    Assert-Result (($truth.targets.v_radial_mps -join ',') -eq '3468,3506,3544,3581,3619,3657,3695,3732,3770,3808') 'H3 target speeds'
    Assert-Preview help awg-cache @{} @('awg-cache start','awg-cache status','awg-cache logs','awg-cache stop','-Foreground','-MaxThreads',
        '-CompactZeroRuns','-SpinHz','-PrecessionHz','-PrecessionAngleDeg','-SwingHz','-SwingMinDeg','-SwingMaxDeg')
    Assert-Preview help awg @{} @('-FromCacheDir','-CyclicSequence','-FramesPerBatch 19 -OverlapFrames 0','-MaxBatchSamples 4290000000L')
    Assert-Preview awg-cache start @{LibraryDir=$folder; MicroMotionMode='coneSwingSpin'; MaxThreads=8; TargetsJson=$targets} @(
        'bench_awg_cache_build','"bodyRotationMode":"coneSwingSpin"','"targetModel":"zxt4"','"libraryDir"','"maxThreads":8',
        'targets_h3_varvel10.json','Background BelowNormal','cache_job.json','cache_build_','.stdout.log','.stderr.log','-wait -batch'
    ) @('session_preview','"sessionDir"','"mode"','"resultJsonPath"','192.168.1.3','UDP port','"spinFrequencyHz"','"swingAngleMinDeg"')
    Assert-Preview awg-cache start @{LibraryDir=$folder; TargetIndices='5'; Epochs='0:0.1:2.0'; CompactZeroRuns=$true
        SpinHz=1; PrecessionHz=1.5; PrecessionAngleDeg=8; SwingHz=2.5; SwingMinDeg=-6; SwingMaxDeg=6} @(
        '"compactZeroRuns":true','"targetIndices":[5]','"spinFrequencyHz":1','"precessionFrequencyHz":1.5',
        '"precessionHalfAngleDeg":8','"swingFrequencyHz":2.5','"swingAngleMinDeg":-6','"swingAngleMaxDeg":6')
    Assert-Preview awg-cache start @{LibraryDir=$folder; SpinHz=0; PrecessionAngleDeg=0; SwingMinDeg=0; SwingMaxDeg=0} @(
        '"spinFrequencyHz":0','"precessionHalfAngleDeg":0','"swingAngleMinDeg":0','"swingAngleMaxDeg":0') @('"swingFrequencyHz"')
    foreach ($bad in @(@{SpinHz=-1},@{PrecessionHz=0},@{PrecessionAngleDeg=-1},@{SwingHz=0},
            @{SpinHz=[double]::NaN},@{SwingMaxDeg=[double]::PositiveInfinity},@{SwingMinDeg=6},@{SwingMinDeg=3; SwingMaxDeg=2})) {
        Assert-Rejected { & $cli awg-cache start -LibraryDir $folder @bad -DryRun } 'must be'
    }
    Assert-Rejected { & $cli awg-cache status -LibraryDir $folder -CompactZeroRuns -DryRun } 'Invalid option'
    Assert-Rejected { & $cli awg -FromCacheDir $folder -SpinHz 1 -DryRun } 'Invalid option'
    Assert-Preview awg-cache start @{LibraryDir=$folder; TargetModel='rcs10'; Epochs='0:0.2:0.4'} @(
        '"targetModel":"rcs10"','"maxThreads":','"frameEpochsSec":[0,0.2,0.4]')
    Assert-Preview awg-cache start @{LibraryDir=$folder; Foreground=$true; TargetIndices='1,3'; MicroMotionMode='swingSpin'} @(
        'Foreground','"bodyRotationMode":"swingSpin"','"targetIndices":[1,3]') @('BelowNormal','"maxThreads"')
    Assert-Preview awg-cache logs @{LibraryDir=$folder; Tail=30; Follow=$true; Stream='stderr'} @('Tail=30','Follow=True','Stream=stderr')
    Assert-Preview awg-cache stop @{LibraryDir=$folder} @('resume','.bin.part','.state.json')
    Assert-Preview awg-cache status @{LibraryDir=$folder} @('process=unmanaged','progress.json','bytes=0')
    Assert-Rejected { & $cli awg-cache start -DryRun } 'LibraryDir'
    Assert-Rejected { & $cli awg-cache build -LibraryDir $folder -DryRun } 'Use awg-cache'
    Assert-Rejected { & $cli awg-cache start -LibraryDir $folder -MaxThreads 257 -DryRun } 'MaxThreads'
    Assert-Rejected { & $cli awg-cache start -LibraryDir $folder -Epochs '0,0' -DryRun } 'increase strictly'
    Assert-Rejected { & $cli awg-cache start -LibraryDir $folder -Epochs '-0.2,0' -DryRun } 'nonnegative'
    Assert-Rejected { & $cli awg-cache start -LibraryDir $folder -TargetsJson $targets -TargetIndices 1 -DryRun } 'conflicts'
    Assert-Rejected { & $cli awg-cache start -LibraryDir $folder -Background -DryRun } 'Invalid option'
    Assert-Rejected { & $cli awg-cache status -LibraryDir $folder -Session $root -DryRun } 'Invalid option'
    Assert-Rejected { & $cli awg-cache stop -LibraryDir $folder -MaxThreads 8 -DryRun } 'Invalid option'
    Assert-Rejected { & $cli awg-cache logs -LibraryDir $folder -MicroMotionMode spin -DryRun } 'Invalid option'
    Assert-Preview awg '' @{FromCacheDir=$folder} @('bench_awg_tx','"fromCacheDir"','"epochSec":0') @('"targetsJson"','"waveform"')
    Assert-Preview awg '' @{FromCacheDir=$folder; EpochSec=0.2} @('"epochSec":0.2','"fromCacheDir"')
    $cycle = @{FromCacheDir=$folder; CyclicSequence=$true}
    Assert-Preview awg '' ($cycle + @{BatchIndex=2; ScheduleOnly=$true}) @('"batchIndex":2','"framesPerBatch":3','"overlapFrames":1',
        '"playbackMode":"sequence"','"scheduleOnly":true','"cyclicSequence":true') @('"targetModel"','"epochSec"','"frameEpochsSec"')
    Assert-Preview awg '' ($cycle + @{PlaybackMode='arb'; FramesPerBatch=4; MaxBatchSamples=8589934592L; Epochs='0:0.2:0.6'}) @(
        '"playbackMode":"arb"','"frameEpochsSec":[0,0.2,0.4,0.6]','"framesPerBatch":4')
    Assert-Preview awg '' ($cycle + @{FramesPerBatch=21; OverlapFrames=0; ScheduleOnly=$true; Epochs='0:0.1:2.0'}) @(
        '"framesPerBatch":21','"overlapFrames":0','"maxBatchSamplesAwg":8000000000','"playbackMode":"sequence"')
    Assert-Preview awg '' ($cycle + @{FramesPerBatch=22; OverlapFrames=0; Epochs='0:0.1:2.1'}) @(
        '"framesPerBatch":22','"overlapFrames":0','1.9,2,2.1]','"playbackMode":"sequence"')
    Assert-Preview awg '' ($cycle + @{FramesPerBatch=22; OverlapFrames=11}) @('"framesPerBatch":22','"overlapFrames":11')
    Assert-Rejected { & $cli awg @cycle -FramesPerBatch 2 -DryRun } 'FramesPerBatch'
    Assert-Rejected { & $cli awg @cycle -FramesPerBatch 21 -OverlapFrames 21 -DryRun } 'OverlapFrames'
    Assert-Rejected { & $cli awg @cycle -OverlapFrames -1 -DryRun } 'OverlapFrames'
    Assert-Rejected { & $cli awg @cycle -EpochSec 0.2 -DryRun } 'Invalid option'
    Assert-Rejected { & $cli awg @cycle -TargetModel rcs10 -DryRun } 'Invalid option'
    Assert-Rejected { & $cli awg -FromCacheDir $folder -TargetsJson $targets -DryRun } 'Invalid option'
    Assert-Rejected { & $cli awg -FromCacheDir $folder -Waveform rcs10 -DryRun } 'Invalid option'
    Assert-Rejected { & $cli awg -FromCacheDir $folder -ScheduleOnly -DryRun } 'Invalid option'
    Assert-Rejected { & $cli awg -FromCacheDir $folder -Stop -DryRun } 'Invalid option'
    Assert-Result (![IO.Directory]::Exists($folder)) 'cache previews are read-only'
    [void][IO.Directory]::CreateDirectory($folder)
    $stdout = "$folder\sample.stdout.log"
    Write-BenchText $stdout "first-line`nlast-line"
    Write-BenchText "$folder\cache_job.json" (ConvertTo-Json @{pid=$PID; stdout_log=$stdout; stderr_log=$stdout})
    Write-BenchText "$folder\progress.json" '{"state":"running","completedFrames":1,"totalFrames":3,"currentFrameIndex":2,"currentEpochSec":0.2,"currentChunk":13,"totalChunks":130,"overallPct":36.67,"etaSec":45}'
    Write-BenchText "$folder\waveform_library.json" '{"targetModel":"rcs10","bodyRotationMode":"coneSwingSpin","targets":[{},{}],"frameEpochsSec":[0,0.2,0.4]}'
    Write-BenchText "$folder\frame_0002_0p2000s.bin.part" '12345'
    Assert-Preview awg-cache status @{LibraryDir=$folder} @('process=running',"PID=$PID",'model=rcs10','targets=2','epochs=3','completed=1/3','chunk 13/130','ETA=','bytes=5')
    Assert-Rejected { & $cli awg @cycle -FramesPerBatch 4 -DryRun } 'capacity'
    Write-BenchText "$folder\waveform_library.json" '{"storageFormat":"compact_zero_runs","targetModel":"zxt4","bodyRotationMode":"coneSwingSpin","targets":[{}],"frameEpochsSec":[0,0.1,0.2]}'
    Write-BenchText "$folder\frame_0001_0p0000s.cbin" '1234'
    Write-BenchText "$folder\frame_0002_0p1000s.cbin.part" '12'
    Assert-Preview awg-cache status @{LibraryDir=$folder} @('storageFormat=compact_zero_runs','bytes=11')
    Assert-Preview awg '' ($cycle + @{FramesPerBatch=21; OverlapFrames=0}) @('"framesPerBatch":21','"overlapFrames":0')
    Assert-Rejected { & $cli awg @cycle -PlaybackMode arb -DryRun } 'sequence'
    Assert-Rejected { & $cli awg-cache start -LibraryDir $folder -DryRun } 'Already running'
    $log = & $cli awg-cache logs -LibraryDir $folder -Tail 1 6>&1 | Out-String
    Assert-Result ($log.Contains('last-line') -and !$log.Contains('first-line')) 'cache log tail'
    Assert-Preview awg-cache stop @{LibraryDir=$folder} @('resume')
    Assert-Result (![IO.File]::Exists("$folder\.cache.stop")) 'cache stop preview preserved live process'
    . "$bench\lib\BenchAwgCache.ps1"
    $Profile = "$folder\stub.psd1"
    Write-BenchText $Profile ($profileText.Replace($p.Matlab,"$PSHOME\powershell.exe"))
    $Foreground = $false; $DryRun = $false; $MaxThreads = 3; $TargetModel = 'zxt4'
    $MicroMotionMode = 'coneSwingSpin'; $TargetIndices = ''; $TargetsJson = $targets; $Epochs = '0:0.2:0.4'
    $LibraryDir = $folder; $SubCommand = 'start'
    $fakeProc = [pscustomobject]@{Id=123; StartTime=[datetime]::Now; Path="$PSHOME\powershell.exe"}
    $fakeProc | Add-Member ScriptMethod WaitForExit { param($Milliseconds) [IO.File]::Exists("$folder\.cache.stop") }
    function Start-BenchCacheProcess {
        param($Launch)
        Assert-Result ($Launch.WindowStyle -eq 'Hidden' -and $Launch.WorkingDirectory -eq $folder -and
            $Launch.ArgumentList -like '*bench_awg_cache_build*') 'offline cache launcher arguments'
        $fakeProc
    }
    function Get-Process { param($Id,$ErrorAction) if ($Id -eq $fakeProc.Id) { $fakeProc } }
    Write-BenchText "$folder\cache_job.json" '{"pid":456}'
    Write-BenchText "$folder\.cache.stop" 'stop'
    Invoke-AwgCache
    $job = Read-CacheJson "$folder\cache_job.json"
    Assert-Result ($job.pid -eq $fakeProc.Id -and $job.config.maxThreads -eq 3 -and $job.targetCount -eq 10 -and
        ![IO.File]::Exists("$folder\.cache.stop") -and ![IO.File]::Exists("$folder\.current_session")) 'cache restart and job replacement'
    Assert-Rejected { Invoke-AwgCache } 'Already running'
    $SubCommand = 'stop'
    Invoke-AwgCache
    Assert-Result ([IO.File]::Exists("$folder\.cache.stop") -and [IO.File]::Exists("$folder\frame_0002_0p2000s.bin.part")) 'cooperative stop preserves data'

    # Keep the real Start-Process and redirected logs to exercise ExitCode on Windows PowerShell 5.1.
    $LibraryDir = "$root\foreground cache"; $SubCommand = 'start'; $Foreground = $true
    function Join-BenchArguments { "-NoProfile -NonInteractive -Command `"$stubCommand`"" }
    $stubCommand = "Write-Output 'AWG_CACHE_DONE stub'; exit 0"
    $result = Invoke-AwgCache 6>$null
    Assert-Result ($result -eq 'AWG_CACHE_DONE stub') 'foreground cache accepts exit 0 with completion marker'
    $stubCommand = "Write-Output 'AWG_CACHE_DONE stub'; exit 7"
    Assert-Rejected { Invoke-AwgCache 6>$null } 'Cache build did not complete'
    $stubCommand = "Write-Output 'incomplete'; exit 0"
    Assert-Rejected { Invoke-AwgCache 6>$null } 'Cache build did not complete'
}

function Test-DetachedAwgOffline {
    # Exercise the SSH-only launcher without WMI or a real MATLAB process.
    $observed = & (Get-Module BenchProcess) {
        param($Folder)
        function Invoke-CimMethod { [pscustomobject]@{ReturnValue=0; ProcessId=123} }
        function Get-Process { $mockProcess }
        $launch = @{WorkingDirectory=$Folder; RedirectStandardOutput="$Folder\delayed.stdout.log"}
        $mockProcess = [pscustomobject]@{Handle=1; HasExited=$false; Launch=$launch; Waits=0}
        $mockProcess | Add-Member ScriptMethod WaitForExit {
            param($Milliseconds)
            if ($Milliseconds -le 0 -or $Milliseconds -gt 5000) { throw 'Unbounded AWG wait' }
            if (++$this.Waits -gt 1) { throw 'Repeated wait after stdout appeared or process exited' }
            if (!$this.HasExited) { [IO.File]::WriteAllText($this.Launch.RedirectStandardOutput,'ready') }
            $this.HasExited
        }
        $proc = Start-DetachedAwg $launch
        ($proc -eq $mockProcess -and [IO.File]::Exists($launch.RedirectStandardOutput))
        $mockProcess.HasExited = $true; $mockProcess.Waits = 0
        $launch.RedirectStandardOutput = "$Folder\absent.stdout.log"
        ((Start-DetachedAwg $launch) -eq $mockProcess)
    } $root
    Assert-Result ($observed.Count -eq 2 -and $observed[0] -and $observed[1]) 'AWG waits for log or early exit'
}

function Test-LatencyOffline {
    $dir = New-BenchSession $root
    Assert-Rejected { & $cli eval-latency -Session $dir } 'No latency inputs'
    [void][IO.Directory]::CreateDirectory("$dir\dryrun_01")
    $rv = '{"proc_latency_us":{"count":10,"min":1,"mean":2,"p95":3,"max":4}}'
    Write-BenchText "$dir\dryrun_01\rv_error_summary.json" $rv
    $summary = & $cli eval-latency -Session $dir
    Assert-Result ($summary.proc_latency_us.count -eq 10 -and !$summary.hrrp.count -and
        $summary.missing -contains 'hrrp_frames') 'count-only timing summary'
    Write-BenchText "$dir\rv_frames.jsonl" (@('{"proc_latency_us":100}','{"proc_latency_us":200}') -join [Environment]::NewLine)
    $summary = Get-BenchLatencySummary $dir
    Assert-Result ($summary.proc_latency_us.mean -eq 150 -and $summary.proc_latency_us.p95 -eq 195 -and
        $summary.sources.proc_latency_us -eq "$dir\rv_frames.jsonl") 'live fallback excludes dryrun'
    Write-BenchText "$dir\rv_error_summary.json" $rv
    $rows = @('{"rx_unix_ns":1700000000000000000,"hrrp_tx_unix_ns":1700000000000001001,"lo_tx_unix_ns":1700000000000002000,"lo_ack_unix_ns":1700000000000005000}',
        '{"rx_unix_ns":1700000000000010000,"lo_ack_unix_ns":null}', '{"rx_unix_ns":12000,"lo_tx_unix_ns":11999}', '{')
    Write-BenchText "$dir\frame_manifest.jsonl" ($rows -join [Environment]::NewLine)
    $frames = @('{"rx_unix_ns":1700000000000100000,"frame":1}','{"rx_unix_ns":1700000000033300000,"frame":2}')
    Write-BenchText "$dir\hrrp_frames.jsonl" ($frames -join [Environment]::NewLine)
    [void][IO.Directory]::CreateDirectory("$dir\ila")
    $csv = @('cpi,target,measurement,cycles,ms_at_200MHz,status','1,,processing start to MAC complete,3600000,18,ok',
             '2,,processing start to MAC complete,0,,missing')
    Write-BenchText "$dir\ila\ila_01_timing.csv" ($csv -join [Environment]::NewLine)
    Write-BenchText "$dir\ila\count_ila_timing.json" '{"samples":2,"mean_us":50}'
    $null = & $cli eval-latency -Session $dir
    $summary = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText("$dir\latency_summary.json"))
    Assert-Result ($summary.proc_latency_us.mean -eq 2 -and $summary.hrrp.arrival_dt_ms.mean -eq 33.2 -and
        $summary.ila.hrrp_ms.'processing start to MAC complete'.max -eq 18 -and $summary.ila.count.mean_us -eq 50) 'ILA and arrival timing'
    Assert-Result ($summary.host.rx_to_hrrp_tx_us.mean -eq 1.001 -and $summary.host.rx_to_lo_tx_us.mean -eq 2 -and
        $summary.host.lo_tx_to_ack_us.mean -eq 3 -and $summary.host.rx_to_lo_ack_us.mean -eq 5 -and
        $summary.invalid_rows -eq 2 -and !$summary.missing.Count) 'integer ns subtraction, missing and invalid rows'
}

function Test-PushAndIlaOffline {
    $dir = New-BenchSession $root -TargetIndices '1'
    $fake = "$root\offline_tools.cmd"
    $stubProfile = "$root\mock_push.psd1"
    $legacy = $profileText -replace '(?m)^ +(?:LoChannel|LoSampleRateGSa|DsoTriggerSource|DsoTriggerSlope|DsoTriggerLevelV) = .*$', ''
    Write-BenchText $stubProfile $legacy
    $defaults = @('"triggerSource":"AUX"','"triggerSlope":"NEG"','"triggerLevelV":0.4')
    Assert-Preview lo-eval '' @{Profile=$stubProfile} ($defaults + @('"channel":2','"sampleRateHz":40000000000'))
    Assert-Preview uxr '' @{Profile=$stubProfile} $defaults
    $custom = $profileText.Replace('LoChannel = 2','LoChannel = 1').Replace('LoSampleRateGSa = 40','LoSampleRateGSa = 50')
    $custom = $custom.Replace("'AUX'","'CHAN2'").Replace("'NEG'","'POS'").Replace('DsoTriggerLevelV = 0.4','DsoTriggerLevelV = 0.25')
    Write-BenchText $stubProfile $custom
    $trigger = @('"triggerSource":"CHAN2"','"triggerSlope":"POS"','"triggerLevelV":0.25')
    Assert-Preview uxr '' @{Profile=$stubProfile} $trigger
    Assert-Preview lo-eval '' @{Profile=$stubProfile} ($trigger + @('"channel":1','"sampleRateHz":50000000000'))
    Assert-Preview lo-eval '' @{Profile=$stubProfile; Channel=2; SampleRateGSa=40} @('"channel":2','"sampleRateHz":40000000000')
    Assert-Preview run-preset '' @{Profile=$stubProfile; Preset='selftest_dds'} @('UXR CHAN2 positive edge at 0.25 V, UXR CH1 ready')
    Write-BenchText $stubProfile ($profileText.Replace('LoChannel = 2','LoChannel = 3'))
    Assert-Rejected { & $cli lo-eval -Profile $stubProfile -DryRun } 'Channel'
    Write-BenchText $stubProfile ($profileText.Replace($p.Python,$fake).Replace($p.Vivado,$fake).Replace($p.Matlab,$fake))
    # No traffic. The stubs write to the output arguments supplied by the real CLI.
    $cmd = @('@echo off','if "%1"=="-mode" exit /b 0','if "%1"=="-batch" (echo LO_EVAL_FAIL & exit /b 0)',
        'if "%~2"=="--push-lo-truth" (',
        '  >%5 echo {"lo_mode":"step2x10","lo_result":0,"lo_active_targets":1,"lo_quantized_delays_us":[67.25]}',
        '  echo LO_PUSH_PASS','  exit /b 0',')',
        'if not "%3"=="--clock-mhz" exit /b 9','>%6 echo samples,mean_us','>%8 echo {"samples":1,"mean_us":12}',
        'echo COUNT_ILA_TIMING_PASS')
    Write-BenchText $fake ($cmd -join [Environment]::NewLine)
    $null = & $cli dds-push -Session $dir -Profile $stubProfile
    Assert-Result ([IO.File]::Exists("$dir\lo_pushed_table.json")) 'standalone table created'
    Assert-Rejected { & $cli dds-push -Session $dir -Profile $stubProfile } 'Existing LO table'
    Assert-Rejected { & $cli lo-eval -Session $dir -Profile $stubProfile -PushedTableJson "$dir\lo_pushed_table.json" } 'LO evaluation failed'
    $null = & $cli ila -Target count -Session $dir -Profile $stubProfile
    Assert-Result ((Get-BenchLatencySummary $dir).ila.count.mean_us -eq 12) 'count timing output consumed'

    # The stub accepts -batch, so exercise the real output reservation and JSON writer offline.
    $batchName = Split-Path -Leaf $dir
    $null = & $cli eval-md -Profile $stubProfile -SessionRoot $root -Sessions $batchName,$one -BatchFrameSelection all -EpochStepSec 0.2 -TrackGateM 800 -BiasKhz '18000,30000,42000,54000,66000'
    $output = @(Get-ChildItem -LiteralPath $root -Directory -Filter 'eval_md_merged_*')
    Assert-Result ($output.Count -eq 1 -and (Resolve-BenchSession '' $root) -eq $dir) 'new merged directory preserves pointer'
    $json = Get-ChildItem -LiteralPath "$($output[0].FullName)\logs" -Filter 'matlab_cfg_eval-md_*.json'
    $job = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($json.FullName))
    Assert-Result ($job.sessionDir -eq $output[0].FullName -and $job.sessionDirs.Count -eq 2 -and
        $job.sessionDirs[0] -eq $dir -and $job.sessionDirs[1] -eq $one -and $job.batchFrameSelection -eq 'all' -and
        $job.epochStepSec -eq 0.2 -and $job.associationGateM -eq 800) 'merged MATLAB config on disk'
    Assert-Result ($job.frequencyBiasHz -is [array] -and ($job.frequencyBiasHz -join ',') -eq
        '18000000,30000000,42000000,54000000,66000000') 'merged MATLAB bias in Hz on disk'
    Assert-Rejected { & $cli eval-md -Profile $stubProfile -Session $job.sessionDir -Sessions $dir -EpochStepSec 0.2 } 'already exists'
    $cyclicOutput = Join-Path $root 'cyclic_merge'
    $null = & $cli eval-md -Profile $stubProfile -SessionRoot $root -Session $cyclicOutput -Sessions $batchName,$one -BatchFrameSelection cyclic -CyclicStrategy merge_cycles -ExpectedCycleLength 4 -CyclicEpochStepSec 0.125
    $json = Get-ChildItem -LiteralPath "$cyclicOutput\logs" -Filter 'matlab_cfg_eval-md_*.json'
    $job = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($json.FullName))
    Assert-Result ($job.batchFrameSelection -eq 'cyclic' -and $job.cyclicStrategy -eq 'merge_cycles' -and
        $job.expectedCycleLength -eq 4 -and $job.cyclicEpochStepSec -eq 0.125 -and
        $job.PSObject.Properties.Name -notcontains 'epochStepSec' -and (Resolve-BenchSession '' $root) -eq $dir) 'cyclic MATLAB config on disk'
}

function Test-BiasKhzPreviews {
    $five = '18000,30000,42000,54000,66000'
    $sixteen = (1..15 -join ',') + ',100000'
    foreach ($cmd in 'capture','dryrun','dds-push','eval-md') {
        $opt = @{}
        if ($cmd -eq 'capture') { $opt.SubCommand = 'start' }
        Assert-Preview help $cmd @{} @('-BiasKhz')
        Assert-Preview $cmd '' $opt @() @('--bias-khz','"frequencyBiasHz"')
        if ($cmd -eq 'eval-md') {
            Assert-Preview $cmd '' @{BiasKhz=$five} @('"frequencyBiasHz":[18000000,30000000,42000000,54000000,66000000]') @('--bias-khz')
            Assert-Preview $cmd '' @{BiasKhz='1'} @('"frequencyBiasHz":[1000]')
            Assert-Preview $cmd '' @{BiasKhz=$sixteen} @('"frequencyBiasHz":[1000,2000,3000',',15000,100000000]')
        } else {
            foreach ($csv in '1','1,100000',$five,$sixteen) {
                Assert-Preview $cmd '' ($opt + @{BiasKhz=$csv}) @('rv_hrrp_host_relay.py',"--bias-khz $csv")
            }
        }
        foreach ($bad in '0','1,100001','1.5','-1','1,,2','1,',(1..17 -join ',')) {
            Assert-Rejected { & $cli $cmd @opt -BiasKhz $bad -DryRun } 'BiasKhz'
        }
    }
    Assert-Preview dryrun '' @{BiasKhz=' 018000, 30000 '} @('--bias-khz 18000,30000')
    foreach ($action in 'wait','stop','status','logs') {
        Assert-Rejected { & $cli capture $action -BiasKhz $five -DryRun } 'Invalid option -BiasKhz'
    }
    Assert-Rejected { & $cli arm -BiasKhz $five -DryRun } 'one value or 16'
    Assert-Rejected { & $cli arm -Target count -BiasKhz 1 -DryRun } 'BiasKhz require hrrp'
    Assert-Rejected { & $cli arm -StatusOnly -BiasKhz 1 -DryRun } 'StatusOnly.*BiasKhz'
    Assert-Rejected { & $cli help eval-md -BiasKhz 1 } 'Invalid option -BiasKhz'
}

function Test-BiasKhzBatchOffline {
    $csv = (@(18000,30000,42000,54000,66000) * 3 + 18000) -join ','
    # Reuse the arm preview's actual argument list without running Vivado or checking ARP.
    . $cli arm -Target hrrp -BiasKhz $csv -SessionRoot $preview -DryRun 6>$null
    $DryRun = $false
    $bat = "$root\mock vivado.bat"
    $probe = @('@echo off',':next','if "%~1"=="" exit /b 0','echo %~1','shift','goto next')
    Write-BenchText $bat ($probe -join [Environment]::NewLine)
    $probeArgs = $argv + @('a;b','c=d')
    $received = Invoke-Tool $bat $probeArgs 6>$null
    Assert-Result ($argv -contains $csv -and $received -ceq ($probeArgs -join [Environment]::NewLine)) 'batch preserves 16 BiasKhz slots as one argument'
}

function Test-ImageAndFftPreviews {
    $bases = @{fixg5_d2='myrftest_dual_trig_delay_fixed_g5'; dly_d3='myrftest_dual_trig_delay'; '6us_d1'='myrftest_dual_6us'}
    foreach ($image in $bases.Keys) {
        $cfg = Resolve-BenchImageConfig $p $image
        $fallback = Resolve-BenchImageConfig @{FpgaRoot='D:\test'} $image
        $prefix = "$($p.FpgaRoot)\exports\$image"
        $base = $bases[$image]
        $short = $image -eq '6us_d1'
        $points = if ($short) { 4096 } else { 32768 }
        $bits = if ($short) { 12 } else { 16 }
        $delay = if ($short) { 0 } else { 1200 }
        $radius = if ($image -eq 'fixg5_d2') { 250 } else { 80 }
        Assert-Result ($cfg.ImageName -eq $image -and $cfg.RangeFftPoints -eq $points -and $cfg.RangeFftBits -eq $bits -and
            $cfg.SupportsPerCoreOverflow -eq $short -and $cfg.PassRcmcRadius -eq ($image -ne 'dly_d3') -and
            $cfg.DefaultRcmcRadius -eq $radius -and $cfg.DefaultDelayUs -eq $delay -and
            ($cfg.DefaultBiasKhz -eq '50000') -eq $short) "$image capabilities"
        foreach ($field in 'Bit','Ltx','Xsa','Fsbl','Elf') {
            Assert-Result ($fallback[$field] -eq $cfg[$field].Replace($p.FpgaRoot,'D:\test')) "$image fallback $field"
        }
        $mode = if ($image -eq 'dly_d3') { 'A' } else { 'B' }
        $original = Resolve-BenchModeConfig $p $mode
        $override = Resolve-BenchModeConfig $p $mode $image
        Assert-Result ($override.ImageName -eq $image -and $override.RelayLoMode -eq $original.RelayLoMode -and
            $override.MatlabCropWindowMode -eq $original.MatlabCropWindowMode -and $original.RangeFftBits -eq 16 -and
            $original.RangeFftPoints -eq 32768 -and !$original.SupportsPerCoreOverflow -and
            $original.DefaultDelayUs -eq 1200 -and $null -eq $original.DefaultBiasKhz) "preserve mode $mode for $image"
        Assert-Preview boot '' @{Mode=$mode; Image=$image; Target='all'} @('myrftest_udp_vio_v1.bit',"$prefix\$base.bit",
            "$prefix\47DR_ISAR_HRRP_UDP.xsa","$($prefix)_init\fsbl_a53.elf","$($prefix)_init\ISAR_PL_UDP_init.elf")
        Assert-Preview ila '' @{Mode=$mode; Image=$image; Target='hrrp'} @('-device */47DRHRRP0002A/xczu47dr*',"-ltx $prefix\$base.ltx")
        $required = @('count_board_arm.tcl','hrrp_board_arm.tcl',"-ltx $prefix\$base.ltx","-delay_us $delay")
        $absent = @()
        if ($short) { $required += '-bias_khz 50000' } else { $absent += '-bias_khz' }
        if ($image -eq 'dly_d3') { $absent += '-rcmc_radius' } else { $required += "-rcmc_radius $radius" }
        Assert-Preview arm '' @{Mode=$mode; Image=$image} $required $absent
        $expect = @('hrrp_fft_scale.tcl','-device */47DRHRRP0002A/xczu47dr*',"-ltx $prefix\$base.ltx",'-status_only')
        $absent = @('-clear_overflow','-range_fft_scale','-watch_ms')
        if ($short) { $absent += '-check_ila' } else { $expect += '-check_ila' }
        Assert-Preview fft-scale '' @{Mode=$mode; Image=$image; StatusOnly=$true} $expect $absent
    }
    foreach ($cmd in 'boot','arm','ila') {
        Assert-Rejected { & $cli $cmd -Target count -Image 6us_d1 -DryRun } 'Image.*hrrp'
        Assert-Preview help $cmd @{} @('-Image')
    }
    Assert-Preview ila '' @{Target='all'; Image='6us_d1'} @('count_ila_export.tcl','hrrp_ila_export.tcl','myrftest_dual_6us.ltx')
    Assert-Preview arm '' @{Image='6us_d1'; Target='hrrp'; StatusOnly=$true} @('6us_d1','-status_only') @('-bias_khz','-rcmc_radius')
    $csv = (1..15 -join ',') + ',100000'
    Assert-Preview arm '' @{Image='6us_d1'; Target='hrrp'; DelayUs=33; BiasKhz=$csv; RcmcRadius=21; RangeFftScale='0x0aaa'
        RcmcFftScale='0'; RcmcIfftScale='2AA'; ClearOverflow=$true} @("-bias_khz $csv",'-delay_us 33','-rcmc_radius 21',
        '-range_fft_scale 0xaaa -rcmc_fft_scale 0x000 -rcmc_ifft_scale 0x2aa -clear_overflow') @('count_board_arm')
    foreach ($bad in '0','1.5','100001','1,2','-1','1,',(1..15 -join ','),((1..15 -join ',')+',0')) {
        Assert-Rejected { & $cli arm -Image 6us_d1 -BiasKhz $bad -DryRun } 'BiasKhz'
    }
    Assert-Rejected { & $cli arm -Image dly_d3 -RcmcRadius 80 -DryRun } 'RcmcRadius'
    Assert-Rejected { & $cli arm -Image 6us_d1 -RangeFftScale 4096 -DryRun } 'range'
    Assert-Rejected { & $cli arm -RcmcFftScale +1 -DryRun } 'CurrentValue'
    Assert-Preview help fft-scale @{} @('-Interactive','-WatchMs','-GrabFrames','-RunMatlabEval','-FailOnOverflow','-NoSaveBin')
    Assert-Preview fft-scale '' @{Image='6us_d1'; RangeFftScale='2730'; RcmcFftScale='1'; RcmcIfftScale='0x2aa'
        ClearOverflow=$true; WatchMs=60000; CheckIla=$true; FailOnOverflow=$true} @(
        '-range_fft_scale 0xaaa -rcmc_fft_scale 0x001 -rcmc_ifft_scale 0x2aa','-clear_overflow','-watch_ms 60000',
        '-check_ila','-fail_on_overflow') @('-status_only')
    Assert-Preview fft-scale '' @{RangeFftScale='-1'; RcmcFftScale='+2'} @('-status_only -check_ila','<current-1>','<current+2>')
    Assert-Preview fft-scale '' @{GrabFrames=1000; SavePng=$true; ViewerPhaseComp='none'; ComputeBackend='opencl'
        RunMatlabEval=$true} @('Check UDP ports 12001','fft_scale_snap_','hrrp_realtime_isar_viewer.py','--bind 192.168.10.100',
        '--port 12001 --peer 192.168.10.2 --board 2 --output','--no-gui --max-frames 1000 --save-png',
        '--phase-comp none --compute-backend opencl','matlab.exe -batch','MATLAB_RESEARCH_LIB_ROOT','startup_project.m',
        "plotTargetIndex='all'; figVisible='off'; enableSaveOutputs=true;",'code\hil_hrrp_udp_eval.m') @('vivado.bat','--no-save-bin')
    Assert-Preview fft-scale '' @{GrabFrames=3; NoSaveBin=$true; SavePng=$true; AllowWithoutRelay=$true} @(
        'hrrp_realtime_isar_viewer.py','--no-gui --max-frames 3 --no-save-bin --save-png') @('hil_hrrp_udp_eval.m')
    Assert-Rejected { & $cli fft-scale -GrabFrames 3 -NoSaveBin -RunMatlabEval -DryRun } 'NoSaveBin.*RunMatlabEval'
    Assert-Rejected { & $cli fft-scale -NoSaveBin -StatusOnly -DryRun } 'NoSaveBin.*GrabFrames'
    Assert-Rejected { & $cli fft-scale -NoSaveBin -GrabFrames 0 -DryRun } 'NoSaveBin.*GrabFrames'
    Assert-Preview fft-scale '' @{RunMatlabEval=$true; GrabFrames=0; Session="$preview\O'Brien"} @(
        "sessionDir='$preview\O''Brien'",'hil_hrrp_udp_eval.m') @('viewer.py','fft_scale_snap_')
    foreach ($option in 'RangeFftScale','RcmcFftScale','RcmcIfftScale','ClearOverflow') {
        $conflict = @{}
        $conflict[$option] = if ($option -eq 'ClearOverflow') { $true } else { '0' }
        Assert-Rejected { & $cli fft-scale -StatusOnly @conflict -DryRun } 'StatusOnly'
    }
    foreach ($bad in -1,60001) { Assert-Rejected { & $cli fft-scale -WatchMs $bad -DryRun } 'WatchMs' }
    foreach ($bad in -1,1001) { Assert-Rejected { & $cli fft-scale -GrabFrames $bad -DryRun } 'GrabFrames' }
    foreach ($bad in '+0','-01','0x1000','abcg') { Assert-Rejected { & $cli fft-scale -RcmcIfftScale $bad -DryRun } 'scale|range' }
    Assert-Rejected { & $cli fft-scale -Image other -DryRun } 'Image'
    Assert-Rejected { & $cli fft-scale -Target hrrp -DryRun } 'Target'
    Assert-Rejected { & $cli fft-scale -BiasKhz 50000 -DryRun } 'BiasKhz'
    Assert-Rejected { & $cli fft-scale -Image fixg5_d2 -ClearOverflow -DryRun } 'ClearOverflow'
    Assert-Rejected { & $cli capture start -Image dly_d3 -DryRun } 'Image'
    Assert-Result (![IO.Directory]::Exists($preview)) 'image and FFT previews leave no files'
}

function Test-FftParsers {
    foreach ($case in @(
        @{points=32768; hex='0x6aaa'; stages='22222221'; max=15; before=0x2aaa; limit=65535}
        @{points=4096; hex='0xaaa'; stages='222222'; max=12; before=0x6aa; limit=4095}
        @{points=2048; hex='0x6aa'; stages='222221'; max=11; before=0x2aa; limit=4095}
    )) {
        $n = $case.points
        $decoded = ConvertFrom-BenchFftScale ([int]$case.hex) $n
        Assert-Result ($decoded.Hex -ceq $case.hex -and $decoded.Points -eq $n -and
            ($decoded.Stages -join '') -eq $case.stages -and $decoded.TotalShift -eq $case.max -and
            $decoded.MaxTotalShift -eq $case.max) "decode $n"
        Assert-Result ((Resolve-BenchFftScaleInput +1 $case.before $n).Hex -ceq $case.hex) "final stage $n"
        Assert-Result ((Resolve-BenchFftScaleInput -1 $decoded.Value $n).Value -eq $case.before) "remove high stage $n"
        Assert-Result ((Resolve-BenchFftScaleInput +2 1 $n).Value -eq 6) "add across stages $n"
        Assert-Result ((Resolve-BenchFftScaleInput -2 6 $n).Value -eq 1) "subtract across stages $n"
        Assert-Result ((Resolve-BenchFftScaleInput "$($case.limit)" 0 $n).Value -eq $case.limit) "accept packed bits $n"
        Assert-Rejected { ConvertFrom-BenchFftScale ($case.limit+1) $n } 'range'
        Assert-Rejected { Resolve-BenchFftScaleInput +1 $decoded.Value $n } 'total shift'
        Assert-Rejected { Resolve-BenchFftScaleInput -1 0 $n } 'total shift'
    }
    Assert-Result ((ConvertFrom-BenchFftScale 0 2048).TotalShift -eq 0 -and
        (ConvertFrom-BenchFftScale 0x2aa 2048).TotalShift -eq 10) '2048 default schedules'
    foreach ($token in '0x0AAA','aaa','2730','02730') {
        Assert-Result ((Resolve-BenchFftScaleInput $token 0 4096).Hex -ceq '0xaaa') "scale token $token"
    }
    Assert-Result ((Resolve-BenchFftScaleInput 10 0 32768).Hex -ceq '0x000a') 'plain digits are decimal'
    foreach ($token in '0x1000','4096','65536','+0','-0','+01','+99999999999999','1.2','0x','xyz','') {
        Assert-Rejected { Resolve-BenchFftScaleInput $token 0 4096 } 'scale|shift'
    }
    Assert-Rejected { ConvertFrom-BenchFftScale -1 32768 } 'range'
    Assert-Rejected { ConvertFrom-BenchFftScale 0 1024 } 'Points'
    $vio = 'VIO range_fft_scale=0x6aaa rcmc_fft_scale=0x000 rcmc_ifft_scale=0x2aa'
    $new = @($vio,'probe_in4[9:5]=0x04 effective_range_fft_scale=0xaaa overflow_detected=1',
        'g4_lane0_overflow=0 g4_lane1_overflow=0 g6_fft_overflow=1 g6_ifft_overflow=0 g9_error_sticky=1',
        'HRRP_FFT_SCALE_PASS') -join [Environment]::NewLine
    $r = Parse-BenchFftScaleLog $new 6us_d1
    Assert-Result ($r.Passed -and $r.Image -eq '6us_d1' -and $r.PerCoreAvailable -and $r.OverflowDetected -and
        $r.RangeFftScale -eq 0x6aaa -and $r.EffectiveRangeFftScale -eq 0xaaa -and $r.RcmcFftScale -eq 0 -and
        $r.RcmcIfftScale -eq 0x2aa -and $r.G4Lane0Overflow -eq 0 -and $r.G4Lane1Overflow -eq 0 -and
        $r.G6FftOverflow -eq 1 -and $r.G6IfftOverflow -eq 0 -and $r.G9ErrorSticky -eq 1 -and
        $null -eq $r.IlaStatusBit48) '6us raw and effective scale, G6 overflow'
    $r = Parse-BenchFftScaleLog ($new.Replace('=1','=0').Replace('0x04','0x00')) 6us_d1
    Assert-Result ($r.Passed -and $r.PerCoreAvailable -and $false -eq $r.OverflowDetected -and
        $r.G6FftOverflow -eq 0 -and $r.G9ErrorSticky -eq 0) '6us clean readback'
    $old = @($vio,'fft_overflow_flags=unavailable (LTX lacks per-core VIO overflow probes) overflow_detected=unknown',
        'ILA isar_status[48]=0 g9_error_sticky=0 (aggregate error only, FFT source unknown)','HRRP_FFT_SCALE_PASS') -join [Environment]::NewLine
    $r = Parse-BenchFftScaleLog $old fixg5_d2
    Assert-Result ($r.Passed -and !$r.PerCoreAvailable -and $null -eq $r.OverflowDetected -and
        $r.EffectiveRangeFftScale -eq 0x6aaa -and $r.G9ErrorSticky -eq 0 -and $null -eq $r.G6FftOverflow -and
        $r.IlaStatusBit48 -eq 0) 'legacy ILA aggregate only'
    Assert-Result (!(Parse-BenchFftScaleLog $vio dly_d3).Passed) 'missing pass marker'
    Assert-Result (!(Parse-BenchFftScaleLog 'HRRP_FFT_SCALE_PASS' 6us_d1).Passed) 'missing VIO'

    $row = 'ISAR cpi=17 target=0 peak_power=2.5e+05 snr_db=-1.75 entropy=0.25 dominant_bin=123 min_norm_var=1e-6 phase_valid=1'
    $timing = 'ISAR_TIMING cpi=17 targets=2 backend=opencl phase_comp=dominant read_ms=0.15 compute_ms=1.234 plot_ms=0'
    $log = @($row.Replace('17','16'),$timing.Replace('17','16').Replace('targets=2','targets=1'),
        $row,'viewer diagnostics',$row.Replace('target=0','target=1'),$timing,$row.Replace('17','18'),
        $timing.Replace('17','18'),$row.Replace('17','19')) -join [Environment]::NewLine
    $summary = Parse-BenchViewerIsarSummary $log
    Assert-Result ($summary.Cpi -eq 17 -and $summary.Backend -eq 'opencl' -and $summary.ComputeMs -eq 1.234 -and
        $summary.Targets.Count -eq 2 -and $summary.Targets[1].Target -eq 1) 'skip incomplete later CPIs'
    $t = $summary.Targets[0]
    Assert-Result ($t.PeakPower -eq 250000 -and $t.SnrDb -eq -1.75 -and $t.Entropy -eq 0.25 -and
        $t.DominantBin -eq 123 -and $t.MinNormVar -eq 1e-6 -and $t.PhaseValid -eq 1) 'ISAR per-target metrics'
    $none = $row.Replace('1e-6','inf').Replace('-1.75','-inf').Replace('123','-1').Replace('phase_valid=1','phase_valid=0')
    $single = Parse-BenchViewerIsarSummary (@($none,$timing.Replace('targets=2','targets=1').Replace('dominant','none')) -join [Environment]::NewLine)
    Assert-Result ($single.Targets.Count -eq 1 -and $single.Targets[0].DominantBin -eq -1 -and
        [double]::IsPositiveInfinity($single.Targets[0].MinNormVar) -and
        [double]::IsNegativeInfinity($single.Targets[0].SnrDb) -and !$single.Targets[0].PhaseValid) 'phase off and zero-power SNR'
    Assert-Result ($null -eq (Parse-BenchViewerIsarSummary $row)) 'missing timing'
}

function Test-FftOffline {
    [void][IO.Directory]::CreateDirectory($root)
    $base = "$root\fft"
    $fake = "$root\mock fft.cmd"
    $mock = "$root\mock_fft.psd1"
    Write-BenchText $mock ($profileText.Replace($p.Python,$fake).Replace($p.Vivado,$fake).Replace($p.Matlab,$fake))
    $stub = @'
@echo off
setlocal
if "%~1"=="-batch" goto matlab
if "%~1"=="-mode" goto vivado
if not "%~nx1"=="hrrp_realtime_isar_viewer.py" exit /b 10
set "saveBin=1"
:viewer
if "%~1"=="" exit /b 11
if "%~1"=="--output" set "dest=%~2"
if "%~1"=="--no-save-bin" set "saveBin="
if "%~1"=="--save-png" echo PNG>"%dest%\cpi_42.png"
if "%~1"=="--compute-backend" goto summary
shift
goto viewer
:summary
if defined saveBin echo BIN>"%dest%\cpi_42.bin"
echo ISAR cpi=42 target=0 peak_power=53.25 snr_db=8.5 entropy=0.1 dominant_bin=7 min_norm_var=2e-3 phase_valid=1
echo ISAR_TIMING cpi=42 targets=1 backend=opencl phase_comp=dominant read_ms=0 compute_ms=1.75 plot_ms=2
exit /b 0
:matlab
echo MATLAB_STUB %2
exit /b 0
:vivado
if not "%~nx6"=="hrrp_fft_scale.tcl" exit /b 12
if not "%~9"=="*/47DRHRRP0002A/xczu47dr*" exit /b 13
set "rcmc=0x000"
set "range=0x6aaa"
set "inverse=0x2aa"
echo VIVADO_STUB %*
:options
if "%~1"=="" goto status
if "%~1"=="-ltx" set "image=%~nx2"
if "%~1"=="-range_fft_scale" set "range=%~2"
if "%~1"=="-rcmc_fft_scale" set "rcmc=%~2"
if "%~1"=="-rcmc_ifft_scale" set "inverse=%~2"
if "%~1"=="-check_ila" set "ila=1"
if "%~1"=="-fail_on_overflow" set "fail=1"
shift
goto options
:status
echo VIO range_fft_scale=%range% rcmc_fft_scale=%rcmc% rcmc_ifft_scale=%inverse%
if not "%image%"=="myrftest_dual_6us.ltx" goto legacy
if "%range%"=="0x6aaa" set "range=0xaaa"
echo probe_in4[9:5]=0x04 effective_range_fft_scale=%range% overflow_detected=1
echo g4_lane0_overflow=0 g4_lane1_overflow=0 g6_fft_overflow=1 g6_ifft_overflow=0 g9_error_sticky=1
if defined fail exit /b 2
goto pass
:legacy
echo fft_overflow_flags=unavailable overflow_detected=unknown
if defined ila echo ILA isar_status[48]=1 g9_error_sticky=1
:pass
echo HRRP_FFT_SCALE_PASS
'@
    Write-BenchText $fake $stub
    $common = @{Profile=$mock; SessionRoot=$base}
    $trace = & $cli fft-scale @common -StatusOnly 6>&1 | Out-String -Width 8192
    Assert-Result ($trace -match 'VIVADO_STUB .*fixed_g5.ltx -status_only -check_ila' -and
        $trace -match 'RangeFftScale\s+0x6aaa.*15/15' -and $trace -match 'ILA isar_status\[48\]=1') 'standalone legacy status'
    Assert-Result (@([IO.Directory]::GetFiles("$base\fft_scale_logs",'*.log')).Count -eq 1 -and
        ![IO.File]::Exists("$base\.current_session")) 'sessionless log only'
    $trace = & $cli fft-scale @common -Image 6us_d1 -RangeFftScale -1 -RcmcFftScale +1 -RcmcIfftScale 0x6aa -ClearOverflow -WatchMs 250 6>&1 |
        Out-String -Width 8192
    Assert-Result ($trace -match '(?s)VIVADO_STUB [^\r\n]+-status_only.*VIVADO_STUB [^\r\n]+-range_fft_scale 0x6aa -rcmc_fft_scale 0x001 -rcmc_ifft_scale 0x6aa -clear_overflow -watch_ms 250' -and
        [regex]::Matches($trace,'VIVADO_STUB').Count -eq 2 -and [regex]::Matches($trace,'VIVADO_STUB .*-watch_ms').Count -eq 1 -and
        $trace -notmatch '-check_ila') 'read once then write computed schedules'
    Assert-Result ($trace -match 'RangeFftScale\s+0xaaa.*\[2,2,2,2,2,2\].*12/12' -and
        $trace -match 'RcmcFftScale\s+0x001.*1/11' -and $trace -match 'G6 FFT=1' -and $trace -match 'RcmcFftScale .*\+1') '6us status and advice'
    $trace = & $cli fft-scale @common -Image 6us_d1 -RcmcFftScale 2AA 6>&1 | Out-String -Width 8192
    Assert-Result ($trace -match 'VIVADO_STUB .*-rcmc_fft_scale 0x2aa' -and $trace -notmatch '-status_only') 'absolute write skips pre-read'
    Assert-Result (@([IO.Directory]::GetFiles("$base\fft_scale_logs",'*.log')).Count -eq 4) 'preserve read/write logs'
    Assert-Rejected { & $cli fft-scale @common -Image 6us_d1 -RangeFftScale +1 6>$null } 'total shift'
    $failedRead = [Collections.Generic.List[string]]::new()
    Assert-Rejected {
        & $cli fft-scale @common -Image 6us_d1 -StatusOnly -FailOnOverflow 6>&1 | ForEach-Object { $failedRead.Add("$_") }
    } 'overflow detected'
    Assert-Result (($failedRead -join ' ') -match 'G6 FFT=1') 'show diagnostic probes on Tcl failure'
    Assert-Rejected { & $cli fft-scale @common -RunMatlabEval } 'Session'
    Assert-Rejected { & $cli fft-scale @common -GrabFrames 3 6>$null } 'relay.*-AllowWithoutRelay'
    $trace = & $cli fft-scale @common -GrabFrames 3 -SavePng -AllowWithoutRelay -ComputeBackend opencl -RunMatlabEval 6>&1 |
        Out-String -Width 8192
    $snap = [IO.Directory]::GetDirectories($base,'fft_scale_snap_*')[0]
    Assert-Result ($trace -match 'CPI=42\s+backend=opencl\s+compute_ms=1.75' -and
        $trace -match 'Target\s+PeakPower\s+SnrDb\s+Entropy\s+DominantBin\s+MinNormVar\s+PhaseValid' -and
        $trace -match '0\s+53.25\s+8.5\s+0.1\s+7\s+0.002\s+1' -and $trace.Contains("PNG $snap\cpi_42.png") -and
        [IO.File]::Exists("$snap\viewer.log")) 'OpenCL summary and PNG'
    Assert-Result ($trace.Contains("sessionDir='$snap'") -and $trace -match 'MATLAB_STUB .*hil_hrrp_udp_eval.m' -and
        $trace -notmatch 'VIVADO_STUB') 'MATLAB operates on the snapshot'
    $null = & $cli fft-scale @common -GrabFrames 1 -AllowWithoutRelay 6>$null
    Assert-Result ([IO.Directory]::GetDirectories($base,'fft_scale_snap_*').Count -eq 2 -and
        [IO.File]::Exists("$snap\cpi_42.png")) 'snapshots never overwrite'

    $dir = New-BenchSession $base B
    Write-BenchText "$dir\session_meta.json" '{"mode":"B","rcmcRadius":200}'
    Assert-Preview arm '' @{Session=$dir; Image='6us_d1'} @('-rcmc_radius 80') @('-rcmc_radius 200')
    $trace = & $cli fft-scale @common -RunMatlabEval 6>&1 | Out-String -Width 8192
    Assert-Result ($trace.Contains("sessionDir='$dir'") -and $trace.Contains("mode='B'") -and
        $trace.Contains("targetsJson='$dir\targets_truth.json'") -and $trace -notmatch 'VIVADO_STUB') 'evaluate current session'
    Assert-Rejected { & $cli fft-scale @common -GrabFrames 1 6>$null } 'relay.*-AllowWithoutRelay'
    $record = @{service='relay'; pid=$PID; start_time_utc=(Get-Process -Id $PID).StartTime.ToUniversalTime().ToString('o')}
    Write-BenchText "$dir\procs.json" (ConvertTo-Json -InputObject @($record))
    $answers = [Collections.Queue]::new()
    function Read-Host {
        param($Prompt)
        if (!$answers.Count) { throw "Unexpected prompt: $Prompt" }
        $answers.Dequeue()
    }
    foreach ($answer in '3','S','W','','+1','','C','G','','','M','1,3','Q') { $answers.Enqueue($answer) }
    $trace = & $cli fft-scale @common 6>&1 | Out-String -Width 8192
    Assert-Result (!$answers.Count -and $trace -match 'VIVADO_STUB .*6us.ltx -rcmc_fft_scale 0x001' -and
        [regex]::Matches($trace,'VIVADO_STUB .*-clear_overflow -watch_ms 250').Count -eq 2 -and
        $trace -match '--max-frames 3 --save-png' -and $trace -match 'MATLAB_STUB .*fft_scale_snap_.*plotTargetIndex=\[1 3\]') 'automatic wizard W/C/G/M'
    foreach ($answer in 'M','Q') { $answers.Enqueue($answer) }
    $trace = & $cli fft-scale @common -Image 6us_d1 -Interactive 3>&1 6>&1 | Out-String -Width 8192
    Assert-Result (!$answers.Count -and $trace.Contains('cpi_*.bin') -and $trace -notmatch 'MATLAB_STUB') 'wizard M skips empty session'
    foreach ($answer in 'G','','','M','Q') { $answers.Enqueue($answer) }
    $trace = & $cli fft-scale @common -Image 6us_d1 -NoSaveBin 3>&1 6>&1 | Out-String -Width 8192
    Assert-Result (!$answers.Count -and $trace -match '--max-frames 3 --no-save-bin --save-png' -and
        $trace -match 'CPI=42\s+backend=opencl' -and $trace -match 'PNG .*cpi_42.png') 'wizard G keeps metrics and PNG without BIN'
    Assert-Result ($trace -match '\.bin.*-NoSaveBin' -and $trace -notmatch 'MATLAB_STUB') 'wizard M skips unsaved snapshot'
    foreach ($answer in '','C','W','','','','W','-1','','','Q') { $answers.Enqueue($answer) }
    $trace = & $cli fft-scale @common -Interactive 6>&1 | Out-String -Width 8192
    Assert-Result (!$answers.Count -and [regex]::Matches($trace,'VIVADO_STUB .*dly_d3.*-status_only -check_ila').Count -eq 2 -and
        $trace -notmatch '-clear_overflow' -and [regex]::Matches($trace,'VIVADO_STUB .*-range_fft_scale 0x2aaa').Count -eq 1) 'legacy wizard retains mode, skips unchanged values and rereads'
    foreach ($answer in 'fixg5_d2','Q') { $answers.Enqueue($answer) }
    $trace = & $cli fft-scale @common -Interactive 6>&1 | Out-String -Width 8192
    Assert-Result (!$answers.Count -and $trace -match 'VIVADO_STUB .*fixg5_d2.*-status_only -check_ila') 'wizard accepts image name'
    Write-BenchText $fake '@echo VIO range_fft_scale=0x6aaa rcmc_fft_scale=0x000 rcmc_ifft_scale=0x2aa'
    Assert-Rejected { & $cli fft-scale @common -StatusOnly 6>$null } 'HRRP_FFT_SCALE_PASS'
}

function Test-EmptySerialOffline {
    # Local interface stubs let preflight reach the serial check without devices.
    $stubProfile = "$root\preflight.psd1"
    Write-BenchText $stubProfile ($profileText.Replace($p.FpgaRoot,$root).Replace($p.RvRoot,$root).Replace($p.MdRoot,$root))
    [void][IO.Directory]::CreateDirectory("$root\repo\script")
    [void][IO.Directory]::CreateDirectory("$root\functions\hil")
    Write-BenchText "$root\repo\script\hrrp_board_arm.tcl" '-ltx -status_only'
    Write-BenchText "$root\repo\script\rv_hrrp_host_relay.py" 'step2x10 --lo-relock-first --rv-truth --eval-rv-csv'
    Write-BenchText "$root\repo\script\hrrp_realtime_isar_viewer.py" '--isar-render --phase-comp --compute-backend'
    Write-BenchText "$root\functions\hil\hil_stream_isar_rf.m" 'rcs_pulse_cache'
    Write-BenchText "$root\functions\md_zt_eval_measured_session.m" 'loStartSecPerPulse tipGateSearchBoundsM cyclicMode'
    function Get-NetIPAddress { [pscustomobject]@{AddressState='Preferred'; PrefixLength=24; InterfaceIndex=1} }
    function Get-NetAdapter { [pscustomobject]@{Status='Up'; TransmitLinkSpeed=1e10; ReceiveLinkSpeed=1e10} }
    function Get-NetIPInterface { [pscustomobject]@{NlMtu=9000} }
    # Stub the static call in memory, preserving $PSScriptRoot for module imports.
    $source = [IO.File]::ReadAllText($cli)
    $stub = $source.Replace('@([IO.Ports.SerialPort]::GetPortNames())', '@()')
    Assert-Result ($stub -cne $source) 'read-only serial enumeration'
    $offlineCli = [Management.Automation.Language.Parser]::ParseInput($stub, $cli, [ref]$null, [ref]$null).GetScriptBlock()
    Assert-Rejected { & $offlineCli preflight -Profile $stubProfile -SkipJtag -SkipInstruments } 'Missing COM11'
}

$root = [IO.Path]::Combine([IO.Path]::GetTempPath(),('bench test ' + [guid]::NewGuid().ToString('N')))
$preview = "$root\preview"
$child = $null
$awgChild = $null
try {
    $p = Import-BenchProfile
    Test-FftParsers
    Test-ImageAndFftPreviews
    Test-BiasKhzPreviews
    $profileText = [IO.File]::ReadAllText("$bench\profiles\amd495_default.psd1")
    Test-FftOffline
    Test-BiasKhzBatchOffline
    Test-SelfTestPreviews
    Test-CalibrationPreviews
    Test-AwgCacheOffline
    Assert-Result ($p.DefaultMode -eq 'A' -and $p.Dds.HostPort -eq 12000 -and $p.ForbiddenBiasCom -eq 'COM23') 'profile'
    Assert-Result ($p.AwgIp -eq '192.168.1.3' -and $p.UxrIp -eq '192.168.1.2' -and
        $p.LoChannel -eq 2 -and $p.LoSampleRateGSa -eq 40 -and $p.DsoTriggerSource -eq 'AUX' -and
        $p.DsoTriggerSlope -eq 'NEG' -and $p.DsoTriggerLevelV -eq 0.4) 'DSOZ592A and M8195A profile'
    foreach ($name in 'A','B') {
        $cfg = Resolve-BenchModeConfig $p $name
        if ($name -eq 'A') {
            $dir='fixg5_d2'; $base='myrftest_dual_trig_delay_fixed_g5'; $cycle='setMotionCycle'
            $lo='step2x10'; $track='MOVING_QUANTIZED_400MHZ'; $crop='FIXED_FIRST_PULSE'; $radius=250
        } else {
            $dir='dly_d3'; $base='myrftest_dual_trig_delay'; $cycle='setBurstCycle'
            $lo='burst'; $track='FIXED_FIRST_PULSE'; $crop='MOVING_VELOCITY'; $radius=80
        }
        $prefix = "$($p.FpgaRoot)\exports\$dir"
        Assert-Result ($cfg.Bit -eq "$prefix\$base.bit" -and $cfg.Ltx -eq "$prefix\$base.ltx" -and
            $cfg.Xsa -eq "$prefix\47DR_ISAR_HRRP_UDP.xsa" -and $cfg.Fsbl -eq "$($prefix)_init\fsbl_a53.elf" -and
            $cfg.Elf -eq "$($prefix)_init\ISAR_PL_UDP_init.elf") "$name image"
        Assert-Result ($cfg.DdsCycleMethod -eq $cycle -and $cfg.RelayLoMode -eq $lo -and
            $cfg.DefaultRcmcRadius -eq $radius -and $cfg.PassRcmcRadius -eq ($name -eq 'A') -and
            $cfg.MatlabLoTrackingMode -eq $track -and $cfg.MatlabCropWindowMode -eq $crop) "$name derivation"
        Assert-Preview boot '' @{Mode=$name} @('COM11','COM21','*47DRCOUNT001A*','*47DRHRRP0002A*',
            'launch_count_ps_init.tcl','myrftest_udp_vio_v1.bit',$cfg.Bit,$cfg.Xsa,$cfg.Fsbl,$cfg.Elf) @('COM31')
        Assert-Preview arm '' @{Mode=$name} @('count_board_arm.tcl','-samples 240000 -run_enable 1',
            'hrrp_board_arm.tcl',"-ltx $($cfg.Ltx)",'-delay_us 1200 -host_params 1 -mode continuous -clear_sticky 1') @('-program')
        Assert-Preview ila '' @{Mode=$name; Immediate=$true} @($cfg.Ltx,'-timeout_sec 120 -immediate','hrrp_stage_timing.py','--out','33.2')
        Assert-Preview dds '' @{Mode=$name} @('matlab.exe -batch','bench_config_dds','chassis18_H.mat',$cycle,'"silenceMs":1.2','"subframes":32')
        Assert-Preview dryrun '' @{Mode=$name} @('dryrun_','--max-frames 3','--dt-sec 0','--dry-run',"--lo-mode $lo") @(
            '--lo-sync-status','--drop-stale-backlog','--high-priority')
        Assert-Preview capture start @{Mode=$name; SavePng=$true; MaxRvFrames=5; MaxCpiFrames=4} @(
            'hrrp_realtime_isar_viewer.py','--no-gui --save-png --max-frames 4','--port 12001',
            '--rv-port 12002','--lo-local-port 12000',"--lo-mode $lo",'--lo-sync-status','--lo-ack-timeout-ms 200',
            '--drop-stale-backlog','--high-priority',
            '--range-offset-m -90 --lo-offset-us -0.095','--dt-sec 0 --max-frames 5') @('--dry-run','--no-save-bin')
        Assert-Preview eval-single '' @{Mode=$name; NoPlots=$true; Waveform='rcs10'; PhaseComp='model_ca'} @(
            'bench_eval_single_frame',$track,$crop,('"rcmcRadius":'+$radius),'"noPlots":true','"phaseComp":"model_ca"')
    }
    Assert-Preview help '' @{} @('preflight','capture start','eval-single')
    Assert-Preview help arm @{} @('StatusOnly','-RcmcRadius 600')
    Assert-Preview help awg @{} @('-ScheduleOnly','-BatchIndex','-Background','[-EpochSec 0.2]',
        '-Stop','-CyclicSequence','-OverlapFrames','-PlaybackMode','8589934592')
    Assert-Preview help capture @{} @('-CompensateRvDelay','0.0012','--drop-stale-backlog --high-priority')
    Assert-Preview help eval-md @{} @('-TipGateBounds','-HrrpFrameIds','-Sessions','-BatchFrameSelection cyclic',
        'awg_cyclic_batch.json','-TrackGateM','-PhaseComp model_ca -UseFittedVelocity','-TipGateRef','-TipLeverM 0.874',
        '-AdcDelayUs 0.50','-DopplerCarrierGHz 12','bench:FifoLag')
    Assert-Preview help init @{} @('-TargetIndices','-TargetsJson','targets_truth.json')
    Assert-Preview help rv-error @{} @('-RvCsv','-RangeOffsetM','-LoOffsetUs','-JsonOut','-RvMatchGateM')
    $calibrationExample = '-CalibrationJson .\bench\profiles\selftest_calibration.json'
    Assert-Preview help dryrun @{} @($calibrationExample,'-AutoCalibrate','-CountSelfTestSession','-DdsSelfTestSession')
    Assert-Preview help capture @{} @($calibrationExample,'-NoIsarRender','-ComputeBackend','-ViewerPhaseComp','-CyclicPlayback','-AutoCalibrate','-ShowGui',
        'capture wait -WithUxr -WithIla -AutoStop','-ShowGui -NoSaveBin -MaxCpiFrames 0','--no-save-bin','Session 0')
    Assert-Preview help run-preset @{} @($calibrationExample,'single_zxt4','single_rcs10','multiframe','-ColdBoot','-AutoCalibrate','-ShowGui')
    Assert-Preview init '' @{Tag='trial'} @('SESSION=','_trial')
    # A new powershell.exe -File binds script parameter defaults before PSScriptRoot is set.
    $external = & "$PSHOME\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File $cli capture start -SessionRoot $preview -Mode B -RangeOffsetM -90 -LoOffsetUs -0.095 -DryRun
    Assert-Result ($LASTEXITCODE -eq 0 -and ($external -join ' ') -match '--lo-mode burst.*--range-offset-m -90 --lo-offset-us -0.095') 'standalone -File'
    Assert-Preview preflight '' @{} @('10 Gbps','9000','47DRHRRP0002A','47DRCOUNT001A','192.168.1.3','192.168.1.2','tipGateSearchBoundsM',
        'Read-only [IO.Ports.SerialPort]::GetPortNames() COM11 COM13 COM21 COM23','connect; puts [jtag targets]; exit')
    Assert-Preview preflight '' @{SkipJtag=$true; SkipInstruments=$true} @('12000,12001,12002') @('xsct.bat','Test-Connection')
    Assert-Preview boot '' @{Target='count'; SkipUartCheck=$true} @('count_rvudp_vio_init.elf') @('47DRHRRP','UART COM11')
    Assert-Preview arm '' @{Mode='B'} @('dly_d3') @('-rcmc_radius','-program')
    Assert-Rejected { & $cli arm -Mode B -RcmcRadius 0 -SessionRoot $preview -DryRun } 'RcmcRadius'
    Assert-Preview arm '' @{DelayUs=0; Samples=200000; RcmcRadius=0} @('-samples 200000','-rcmc_radius 0','-delay_us 0')
    Assert-Preview arm '' @{StatusOnly=$true} @('-status_only','-ltx','read-only VIO') @('-program','-local_ip','-run_enable','-rcmc_radius','Get-NetNeighbor')
    Assert-Preview bias start @{} @('start --port COM13 --baud 9600')
    Assert-Preview bias '' @{Action='stop'} @('stop --port COM13 --baud 9600')
    Assert-Preview capture start @{ShowGui=$true; NoSaveBin=$true; MaxCpiFrames=0} @(
        'hrrp_realtime_isar_viewer.py','--no-save-bin --phase-comp') @('--no-gui','--max-frames')
    Assert-Rejected { & $cli capture start -Receiver udp -NoSaveBin -DryRun } 'NoSaveBin requires -Receiver viewer'
    Assert-Rejected { & $cli run-preset -Preset single_zxt4 -NoSaveBin -DryRun } 'Invalid option -NoSaveBin for run-preset'
    Assert-Preview capture start @{Receiver='udp'; UseSchedule=$true} @('hrrp_udp_receive.py','--epoch-schedule','epoch_schedule.json') @('--dt-sec','--no-gui')
    Assert-Preview capture status @{} @('Get-BenchCaptureStats')
    Assert-Preview capture logs @{Service='relay'; Stream='stderr'; Follow=$true} @('stderr.log','-Tail 50','Wait=True')
    Assert-Preview capture stop @{Service='receiver'} @('Stop-BenchManagedProcess','receiver')
    Assert-Preview uxr '' @{Channels='CH2,CH1'; Assess=$true; AllowWithoutRelay=$true} @('bench_uxr_capture','["CH2","CH1"]','"doAssess":true')
    Assert-Preview dds '' @{} @('bench_config_dds') @('startup_project.m','MATLAB_RESEARCH_LIB_ROOT')
    Assert-Preview eval-single '' @{} @('RV_ISAR_Path\startup_project.m','repo\script') @('MD_ZT\startup_project.m')
    Assert-Preview uxr '' @{} @('RV_ISAR_Path\startup_project.m','MATLAB_RESEARCH_LIB_ROOT')
    foreach ($wave in 'zxt4','rcs10') {
        Assert-Preview awg '' @{Waveform=$wave} @('bench_awg_tx','RV_ISAR_Path\startup_project.m','result_awg_',
            ('"waveform":"'+$wave+'"'),'192.168.1.3','isfolder(','isempty(getenv(') @('MD_ZT\startup_project.m','Start-Process awg')
        $text = & $cli awg -Waveform $wave -SessionRoot $preview -DryRun 6>&1 | Out-String -Width 8192
        Assert-Result ($text -match '"epochSec":0(?:\.0+)?[,}]') "Default epoch for $wave"
    }
    Assert-Preview awg '' @{Waveform='zxt4'; EpochSec=0.2} @('"waveform":"zxt4"','"epochSec":0.2')
    Assert-Preview awg '' @{Waveform='rcs10'; EpochSec=0.4} @('"waveform":"rcs10"','"epochSec":0.4')
    Assert-Preview awg '' @{Waveform='rcs10'; Background=$true} @('Start-Process awg','-wait -batch','bench_awg_tx')
    $times = '"frameEpochsSec":[0,0.2,0.4,0.6,0.8,1,1.2,1.4,1.6,1.8,2]'
    Assert-Preview awg '' @{Waveform='multiframe'; Epochs='0:0.2:2.0'; ScheduleOnly=$true} @(
        $times,'"firstFrameId":0','"scheduleOnly":true','"targetModel":"zxt4"','"framesPerBatch":1','"maxBatchSamplesAwg":2000000000') @('"epochSec"')
    Assert-Preview awg '' @{Waveform='multiframe'; TargetModel='rcs10'; Epochs='0,0.2,0.4'; FirstFrameId=4294967295L
        FramesPerBatch=2; MaxBatchSamples=5e9; BatchIndex=2} @('"firstFrameId":4294967295','"scheduleOnly":false',
        '"targetModel":"rcs10"','"frameEpochsSec":[0,0.2,0.4]','"batchIndex":2','"framesPerBatch":2','"maxBatchSamplesAwg":5000000000')
    Assert-Result ($p.AwgMaxBatchSamplesMark -eq 8000000000L) 'MARK sample budget'
    $cyclicAwg = @{Waveform='multiframe'; Epochs='0:0.2:2.0'; CyclicSequence=$true}
    Assert-Preview awg '' ($cyclicAwg + @{TargetModel='zxt4'; FramesPerBatch=3; ScheduleOnly=$true}) @(
        $times,'"targetModel":"zxt4"','"cyclicSequence":true','"overlapFrames":1','"playbackMode":"sequence"',
        '"maxBatchSamplesAwg":8000000000','"scheduleOnly":true','"framesPerBatch":3') @('"epochSec"')
    Assert-Preview awg '' ($cyclicAwg + @{TargetModel='rcs10'; FramesPerBatch=4; MaxBatchSamples=8589934592L
        OverlapFrames=1; PlaybackMode='sequence'; BatchIndex=4; ScheduleOnly=$true}) @(
        '"targetModel":"rcs10"','"playbackMode":"sequence"','"overlapFrames":1','"framesPerBatch":4',
        '"batchIndex":4','"maxBatchSamplesAwg":8589934592','"scheduleOnly":true')
    Assert-Preview awg '' ($cyclicAwg + @{PlaybackMode='arb'; BatchIndex=5}) @(
        '"playbackMode":"arb"','"framesPerBatch":3','"batchIndex":5','"scheduleOnly":false')
    Assert-Preview awg '' ($cyclicAwg + @{OverlapFrames=0}) @('"overlapFrames":0')
    Assert-Preview awg '' @{Stop=$true} @('bench_awg_tx','"stopOutput":true','192.168.1.3','result_awg_') @(
        '"waveform"','"epochSec"','"targetsJson"','"scheduleOnly"','Start-Process awg')
    Assert-Rejected { & $cli awg -Stop -Waveform zxt4 -DryRun } 'Invalid option'
    Assert-Rejected { & $cli awg -Stop -ScheduleOnly -DryRun } 'Invalid option'
    Assert-Rejected { & $cli awg -Stop -PlaybackMode arb -DryRun } 'Invalid option'
    Assert-Rejected { & $cli awg -Stop -Background -DryRun } 'Invalid option'
    Assert-Rejected { & $cli awg -Waveform zxt4 -CyclicSequence -DryRun } 'CyclicSequence'
    Assert-Rejected { & $cli awg -Waveform multiframe -OverlapFrames 1 -DryRun } 'OverlapFrames'
    Assert-Rejected { & $cli awg @cyclicAwg -FramesPerBatch 2 -DryRun } 'FramesPerBatch'
    Assert-Rejected { & $cli awg @cyclicAwg -FramesPerBatch 4 -DryRun } 'MaxBatchSamples'
    Assert-Rejected { & $cli awg @cyclicAwg -OverlapFrames 3 -DryRun } 'OverlapFrames'
    Assert-Rejected { & $cli awg @cyclicAwg -BatchIndex 6 -DryRun } 'BatchIndex'
    Assert-Preview capture logs @{Service='awg'} @('awg_','stdout.log')
    Assert-Preview capture stop @{Service='awg'} @('Stop-BenchManagedProcess','-Service awg')
    Assert-Preview eval-md '' @{TargetIds='0..9'} @('bench_eval_md_zt','RV_ISAR_Path\startup_project.m','MD_ZT\startup_project.m',
        '"targetIds":[0,1,2,3,4,5,6,7,8,9]','"tipGateSearchBoundsM":[-0.85,-0.36]','"tipGateRangeOffsetM":0','"noPlots":false') @('frameEpochsSec','hrrpFrameIds')
    Assert-Preview eval-md '' @{TargetIds='0,3,7'; HrrpFrameIds='10..12'; Epochs='0,0.2,0.4'; NoPlots=$true;
        TipGateBounds='-0.78,-0.25'; TipGateOffset=0.1; RcmcRadius=173} @('"targetIds":[0,3,7]','"noPlots":true',
        '"tipGateSearchBoundsM":[-0.78,-0.25]','"tipGateRangeOffsetM":0.1','"rcmcSearchRadiusBins":173',
        '"hrrpFrameIds":[10,11,12]','"frameEpochsSec":[0,0.2,0.4]')
    Assert-Preview eval-md '' @{TargetIds='3'; HrrpFrameIds='0'} @('"targetIds":[3]','"hrrpFrameIds":[0]')
    Assert-Preview eval-md '' @{} @('"targetIds":"auto"','"cyclicMode":"off"','"cyclicStrategy":"best_cycle"') @(
        '"loOffsetUs"','"adcDelayUs"','"dopplerCarrierHz"','"associationGateM"','"sessionDirs"','"batchFrameSelection"','"epochStepSec"',
        '"phaseCompensationMode"','"tipGateReference"','"useFittedVelocityPrior"','"tipLeverM"')
    Assert-Preview eval-md '' @{PhaseComp='dominant'; TipGateRef='peak'; UseFittedVelocity=$true; TipGateBounds='0.27,0.85'} @(
        '"phaseCompensationMode":"DOMINANT"','"tipGateReference":"peak"','"useFittedVelocityPrior":true','"tipGateSearchBoundsM":[0.27,0.85]')
    Assert-Preview eval-md '' @{PhaseComp='Variance_Unit'; TipGateRef='PRIOR'; UseFittedVelocity=$false} @(
        '"phaseCompensationMode":"VARIANCE_UNIT"','"tipGateReference":"prior"') @('"useFittedVelocityPrior"')
    Assert-Preview eval-md '' @{PhaseComp='model_ca'} @('"phaseCompensationMode":"MODEL_CA"') @('"tipGateReference"')
    Assert-Preview eval-single '' @{PhaseComp='auto'} @('"phaseComp":"auto"')
    Assert-Preview eval-md '' @{TrackGateM=0} @('"associationGateM":0') @('"sessionDirs"')
    Assert-Preview eval-md '' @{LoOffsetUs=0; AdcDelayUs=0; TipGateBounds='[]'} @('"loOffsetUs":0','"adcDelayUs":0','"tipGateSearchBoundsM":[]')
    Assert-Preview eval-md '' @{AdcDelayUs=-0.25} @('"adcDelayUs":-0.25')
    Assert-Preview eval-md '' @{TargetIds='auto'; CyclicMode='auto'; CyclicEpochStepSec=0.15
        CyclicStrategy='merge_cycles'; ExpectedCycleLength=12} @('"cyclicMode":"auto"','"cyclicEpochStepSec":0.15',
        '"cyclicStrategy":"merge_cycles"','"expectedCycleLength":12')
    Assert-Preview eval-md '' @{Sessions='b1,b2,b3'; BatchFrameSelection='cyclic'; DopplerCarrierGHz=12.5} @(
        'bench_eval_md_zt','"dopplerCarrierHz":12500000000','"sessionDirs":[','b1','b2','b3','"batchFrameSelection":"cyclic"','"cyclicStrategy":"best_cycle"') @(
        '"epochStepSec"','"cyclicEpochStepSec"','"frameEpochsSec"','"expectedCycleLength"','"overlapFrames"')
    Assert-Preview eval-md '' @{Sessions='b1,b2,b3'; BatchFrameSelection='cyclic'; CyclicStrategy='merge_cycles'
        ExpectedCycleLength=4; CyclicEpochStepSec=0.125; OverlapFrames=2} @('"batchFrameSelection":"cyclic"',
        '"cyclicStrategy":"merge_cycles"','"expectedCycleLength":4','"cyclicEpochStepSec":0.125','"overlapFrames":2')
    Assert-Preview eval-md '' @{Sessions='b1,b2,b3,b4'; BatchFrameSelection='cyclic'; Epochs='0:0.2:2.0'
        EpochStepSec=0.2; ExpectedCycleLength=4} @($times,'"epochStepSec":0.2','"expectedCycleLength":4')
    Assert-Preview dryrun '' @{RvErrorInterval=2; RvMatchGateM=0} @(
        '--rv-truth default10 --print-rv-error','--rv-error-interval 2','--rv-match-gate-m 0')
    Assert-Preview dryrun '' @{NoRvError=$true} @('--dry-run') @('--rv-truth','--print-rv-error','--rv-match-gate-m')
    Assert-Preview rv-error '' @{} @('--eval-rv-csv','rv_frames.csv','--rv-truth default10','--rv-match-gate-m 500',
        '--range-offset-m -90 --lo-offset-us -0.095','--json-out','rv_error_summary.json') @('--rv-bind','--lo-host','--dry-run')
    Assert-Preview capture start @{CyclicPlayback=$true; MaxCpiFrames=31; EpochStepSec=0.125; NoIsarRender=$true
        ViewerPhaseComp='none'; ComputeBackend='opencl'; RvMatchGateM=200; RvErrorInterval=3} @(
        '--dt-sec 0.125','--max-frames 31','--no-isar-render','--phase-comp none --compute-backend opencl',
        '--rv-truth default10 --print-rv-error','--rv-match-gate-m 200','--rv-error-interval 3') @('--epoch-schedule','--save-png')
    Assert-Preview capture start @{CyclicPlayback=$true; NoRvError=$true} @('--dt-sec 0.2',
        '--phase-comp dominant --compute-backend auto') @('--no-isar-render','--rv-truth','--print-rv-error')
    Assert-Preview capture start @{Receiver='udp'} @('hrrp_udp_receive.py') @('--phase-comp','--compute-backend','--no-isar-render')
    Assert-Rejected { & $cli capture start -SavePng -NoIsarRender -DryRun } 'SavePng'
    Assert-Rejected { & $cli capture start -Receiver udp -NoIsarRender -DryRun } 'viewer'
    Assert-Rejected { & $cli capture start -Receiver udp -ViewerPhaseComp dominant -DryRun } 'viewer'
    Assert-Rejected { & $cli capture start -Receiver udp -ComputeBackend auto -DryRun } 'viewer'
    Assert-Rejected { & $cli run-preset -Preset single_zxt4 -Receiver udp -ComputeBackend cpu -DryRun } 'viewer'
    Assert-Rejected { & $cli run-preset -Preset multiframe -SavePng -NoIsarRender -DryRun } 'SavePng'
    Assert-Preview capture start @{CyclicPlayback=$true; EpochStepSec=0.2; CompensateRvDelay=$true} @(
        '--dt-sec 0.2012 ') @('--epoch-schedule')
    Assert-Rejected { & $cli capture start -CompensateRvDelay -DryRun } 'CompensateRvDelay'
    Assert-Rejected { & $cli run-preset -Preset multiframe -CompensateRvDelay -DryRun } 'CompensateRvDelay'
    Assert-Rejected { & $cli capture start -CyclicPlayback -UseSchedule -DryRun } 'conflicts'
    Assert-Rejected { & $cli capture start -CyclicPlayback -DtSec 0 -DryRun } 'conflicts'
    Assert-Rejected { & $cli capture start -CyclicPlayback -EpochStepSec 0 -DryRun } 'EpochStepSec'
    foreach ($step in [double]::NaN,[double]::PositiveInfinity,[double]::NegativeInfinity) {
        Assert-Rejected { & $cli capture start -CyclicPlayback -EpochStepSec $step -DryRun } 'Non-finite'
        Assert-Rejected { & $cli awg -Waveform zxt4 -EpochSec $step -DryRun } 'Non-finite'
    }
    Assert-Rejected { & $cli run-preset -Preset multiframe -CyclicPlayback -MaxCpiFrames 0 -DryRun } 'MaxCpiFrames'
    Assert-Rejected { & $cli eval-md -CyclicEpochStepSec -1 -DryRun } 'CyclicEpochStepSec'
    Assert-Rejected { & $cli eval-md -PhaseComp invalid -DryRun } 'PhaseComp'
    Assert-Rejected { & $cli eval-md -PhaseComp auto -DryRun } 'PhaseComp'
    Assert-Rejected { & $cli eval-md -TipGateRef invalid -DryRun } 'TipGateRef'
    foreach ($lever in 0,-1,[double]::NaN,[double]::PositiveInfinity,[double]::NegativeInfinity) {
        Assert-Rejected { & $cli eval-md -TipLeverM $lever -DryRun } 'TipLeverM'
    }
    Assert-Rejected { & $cli eval-single -TipLeverM 0.874 -DryRun } 'TipLeverM'
    Assert-Rejected { & $cli help eval-md -TipLeverM 0.874 } 'TipLeverM'
    foreach ($delay in [double]::NaN,[double]::PositiveInfinity,[double]::NegativeInfinity) {
        Assert-Rejected { & $cli eval-md -AdcDelayUs $delay -DryRun } 'AdcDelayUs must be finite'
    }
    Assert-Rejected { & $cli eval-single -AdcDelayUs 0.50 -DryRun } 'Invalid option -AdcDelayUs'
    Assert-Rejected { & $cli help eval-md -AdcDelayUs 0.50 } 'Invalid option -AdcDelayUs'
    foreach ($carrier in 0,-1,[double]::NaN,[double]::PositiveInfinity,[double]::NegativeInfinity,[double]::MaxValue) {
        Assert-Rejected { & $cli eval-md -DopplerCarrierGHz $carrier -DryRun } 'DopplerCarrierGHz must be finite and positive'
    }
    Assert-Rejected { & $cli eval-single -DopplerCarrierGHz 12 -DryRun } 'Invalid option -DopplerCarrierGHz'
    Assert-Rejected { & $cli help eval-md -DopplerCarrierGHz 12 } 'Invalid option -DopplerCarrierGHz'
    Assert-Rejected { & $cli eval-single -PhaseComp dominant -DryRun } 'PhaseComp'
    foreach ($gate in -1,[double]::NaN,[double]::PositiveInfinity,[double]::NegativeInfinity) {
        Assert-Rejected { & $cli eval-md -TrackGateM $gate -DryRun } 'TrackGateM'
    }
    Assert-Rejected { & $cli eval-md -BatchFrameSelection all -DryRun } 'Sessions'
    Assert-Rejected { & $cli eval-md -EpochStepSec 0.2 -DryRun } 'EpochStepSec'
    Assert-Rejected { & $cli eval-md -Sessions 'a,b' -BatchFrameSelection first -DryRun } 'BatchFrameSelection'
    Assert-Rejected { & $cli eval-md -Sessions 'a,b' -DryRun } 'Epochs'
    foreach ($selection in 'last','all') {
        Assert-Rejected { & $cli eval-md -Sessions 'b1,b2,b3' -BatchFrameSelection $selection -DryRun } 'Epochs'
    }
    Assert-Rejected { & $cli eval-md -Sessions 'a,,b' -EpochStepSec 0.2 -DryRun } 'Sessions'
    Assert-Rejected { & $cli eval-md -Sessions 'a,b' -EpochStepSec 0 -DryRun } 'EpochStepSec'
    Assert-Rejected { & $cli eval-md -Sessions 'a,b' -EpochStepSec ([double]::NaN) -DryRun } 'Non-finite'
    Assert-Rejected { & $cli eval-md -Sessions 'missing' -SessionRoot $root -EpochStepSec 0.2 } 'Missing session'
    Assert-Rejected { & $cli eval-md -ExpectedCycleLength 0 -DryRun } 'ExpectedCycleLength'
    Assert-Rejected { & $cli eval-md -TargetIds '0..10' -DryRun } 'TargetIds'
    Assert-Rejected { & $cli rv-error -RvMatchGateM -1 -DryRun } 'RvMatchGateM'
    Assert-Rejected { & $cli dryrun -RvErrorInterval 0 -DryRun } 'RvErrorInterval'
    $cyclicOrder = @('init','preflight','arm','dds','dryrun','capture start','capture stop','eval-md')
    $null = Assert-PresetOrder @{Preset='multiframe'; CyclicPlayback=$true; EpochStepSec=0.2
        CompensateRvDelay=$true} $cyclicOrder @('-CompensateRvDelay','--dt-sec 0.2012 ',
        '-CyclicEpochStepSec 0.2','"cyclicEpochStepSec":0.2') @('"cyclicEpochStepSec":0.2012','--epoch-schedule')
    $trace = Assert-PresetOrder @{Preset='multiframe'; CyclicPlayback=$true; TargetIndices='1..4'} $cyclicOrder @(
        '-TargetIndices 1..4','target_count=4','targets_truth.json','--print-rv-error','--dt-sec 0.2','--max-frames 25',
        'WAIT complete_cpi >= 25','"cyclicMode":"force"','"cyclicEpochStepSec":0.2','"cyclicStrategy":"best_cycle"',
        '"targetIds":"auto"') @('STEP awg','--epoch-schedule','-UseSchedule','"expectedCycleLength"')
    Assert-Result ($trace -match '(?s)STEP dryrun.*CONFIRM AWG .*loop.*STEP capture start.*WAIT complete_cpi.*STEP capture stop.*STEP eval-md') 'cyclic order'
    $null = Assert-PresetOrder @{Preset='multiframe'; CyclicPlayback=$true; MaxCpiFrames=38; EpochStepSec=0.125
        NoIsarRender=$true; ViewerPhaseComp='none'; ComputeBackend='cpu'; ExpectedCycleLength=12; CyclicStrategy='merge_cycles'} $cyclicOrder @(
        '-CyclicPlayback','-EpochStepSec 0.125','--dt-sec 0.125','--max-frames 38','WAIT complete_cpi >= 38',
        '--no-isar-render','--phase-comp none --compute-backend cpu','"cyclicMode":"force"','"cyclicEpochStepSec":0.125',
        '"cyclicStrategy":"merge_cycles"','"expectedCycleLength":12') @('STEP awg','--epoch-schedule')
    $null = Assert-PresetOrder @{Preset='multiframe'; CyclicPlayback=$true; ColdBoot=$true; NoEval=$true} @(
        'init','preflight','boot','arm','dds','dryrun','capture start','capture stop') @('WAIT complete_cpi >= 25') @('STEP eval-md','STEP awg')
    $order = @('init','preflight','boot','arm','dds','awg','dryrun','capture start','ila','uxr','capture stop','eval-single')
    $trace = Assert-PresetOrder @{Preset='single_zxt4'; Tag='p01'; ColdBoot=$true; WithIla=$true; WithUxr=$true;
        DelayUs=1180; RcmcRadius=192; RangeOffsetM=-78; LoOffsetUs=-0.07} $order @(
        '_p01','-delay_us 1180','-rcmc_radius 192','"rcmcRadius":192','--range-offset-m -78 --lo-offset-us -0.07',
        '--max-frames 20','"waveform":"zxt4"','"doAssess":true','WAIT complete_cpi >= 20 timeout=180 s') @('STEP eval-md')
    Assert-Result ($trace -match '(?s)STEP preflight.*CONFIRM .*SD.*COM23.*STEP boot.*STEP capture start.*WAIT complete_cpi.*STEP ila') 'manual and wait order'
    $trace = Assert-PresetOrder @{Preset='single_rcs10'; Mode='B'; Yes=$true; MaxCpiFrames=7; WaitTimeoutSec=12} @(
        'init','preflight','arm','dds','awg','dryrun','capture start','capture stop','eval-single') @(
        '"waveform":"rcs10"','--lo-mode burst','"rcmcRadius":80','--no-gui','WAIT complete_cpi >= 7 timeout=12 s') @('-rcmc_radius','launch_count_ps_init')
    Assert-Result ($trace -notmatch '(?m)^STEP arm .*?-RcmcRadius') 'mode B omits radius from arm step'
    $null = Assert-PresetOrder @{Preset='single_zxt4'; SkipAwg=$true; NoEval=$true} @(
        'init','preflight','arm','dds','dryrun','capture start','capture stop') @('STEP dds') @('bench_awg_tx','bench_eval_single_frame')
    $multiOrder = @('init','preflight','arm','dds','dryrun','awg','capture start') + @('awg')*11 + @('capture stop','eval-md')
    $trace = Assert-PresetOrder @{Preset='multiframe'} $multiOrder @($times,'-UseSchedule','--epoch-schedule','"scheduleOnly":true',
        '"targetModel":"zxt4"','"maxBatchSamplesAwg":2124800000','FirstFrameId = (dryrun.rv_frame_id + 1)','WAIT complete_cpi >= 10','bench_eval_md_zt')
    for ($i=1; $i -le 11; $i++) {
        Assert-Result ($trace -match "(?m)^STEP awg .*-BatchIndex $i\b.*\r?\n(?:.*\r?\n)*?WAIT batch $i rv_frame_id=$($i-1)\b") "batch $i"
    }
    $null = Assert-PresetOrder @{Preset='multiframe'; TargetModel='rcs10'; Epochs='0,0.4'; ColdBoot=$true; NoEval=$true} @(
        'init','preflight','boot','arm','dds','dryrun','awg','capture start','awg','awg','capture stop') @('"targetModel":"rcs10"','"frameEpochsSec":[0,0.4]')
    Assert-Result (![IO.Directory]::Exists($preview)) 'previews created files'
    Assert-Rejected { & $cli awg -ScheduleOnly -DryRun } 'ScheduleOnly'
    Assert-Rejected { & $cli awg -Waveform zxt4 -EpochSec -0.1 -DryRun } 'EpochSec must be non-negative'
    Assert-Rejected { & $cli awg -Waveform multiframe -EpochSec 0.2 -DryRun } 'Invalid option -EpochSec'
    Assert-Rejected { & $cli awg -Waveform rv_rf -EpochSec 0.2 -DryRun } 'Invalid option -EpochSec'
    Assert-Rejected { & $cli eval-single -Waveform zxt4 -EpochSec 0 -DryRun } 'Invalid option -EpochSec'
    Assert-Rejected { & $cli help awg -EpochSec 0.2 -DryRun } 'Invalid option -EpochSec'
    Assert-Rejected { & $cli awg -Waveform multiframe -ScheduleOnly -BatchIndex 1 -DryRun } 'BatchIndex'
    Assert-Rejected { & $cli awg -Waveform multiframe -Epochs '0:0:1' -DryRun } 'Epochs'
    Assert-Rejected { & $cli awg -Waveform multiframe -Epochs '0,0.2,0.2' -DryRun } 'Epochs'
    Assert-Rejected { & $cli awg -Waveform multiframe -BatchIndex 12 -DryRun } 'BatchIndex'
    Assert-Rejected { & $cli awg -Waveform multiframe -Epochs '0:0.2:0.4' -FramesPerBatch 2 -MaxBatchSamples 5e9 -BatchIndex 3 -DryRun } 'BatchIndex'
    Assert-Rejected { & $cli awg -Waveform multiframe -MaxBatchSamples 0 -DryRun } 'MaxBatchSamples'
    Assert-Rejected { & $cli eval-md -TipGateBounds '-0.3,-0.4' -DryRun } 'TipGateBounds'
    Assert-Rejected { & $cli eval-md -TargetIds '1,1' -DryRun } 'TargetIds'
    Assert-Rejected { & $cli eval-md -HrrpFrameIds '4294967296' -DryRun } 'HrrpFrameIds'
    Assert-Rejected { & $cli eval-md -HrrpFrameIds '4,5' -Epochs '0' -DryRun } 'equal lengths'
    Assert-Rejected { & $cli run-preset -DryRun } 'Preset'
    Assert-Rejected { & $cli run-preset -Preset multiframe -Epochs '1' -DryRun } 'Epochs'
    Assert-Rejected { & $cli run-preset -Preset single_zxt4 -MaxCpiFrames 0 -DryRun } 'MaxCpiFrames'
    Assert-Rejected { Resolve-BenchModeConfig $p X } 'Mode'
    Assert-Rejected { Assert-BenchComSafe COM23 } 'COM23'
    Assert-Rejected { & $cli bias start -Com COM23 -DryRun } 'COM23'
    Assert-Rejected { & $cli boot -Target .1 -DryRun } 'Target'
    Assert-Rejected { & $cli arm -Target dds -DryRun } 'Target'
    Assert-Rejected { & $cli arm -RcmcRadius 1025 -DryRun } 'RcmcRadius'
    Assert-Rejected { & $cli arm -Samples 1 -DryRun } 'Samples'
    Assert-Rejected { & $cli dds -SilenceMs 0 -DryRun } 'SilenceMs'
    Assert-Preview uxr '' @{Channels='CH2'} @('"channels":["CH2"]')
    Assert-Rejected { & $cli uxr -Channels CH3 -DryRun } 'CH1,CH2'
    Assert-Rejected { & $cli uxr -Channels 'CH2,ch2' -DryRun } 'duplicates'
    Assert-Rejected { & $cli capture start -UseSchedule -DtSec 0 -DryRun } 'conflicts'
    Assert-Rejected { & $cli capture start -Receiver udp -SavePng -DryRun } 'viewer'
    Assert-Rejected { & $cli dryrun -DtSec -1 -DryRun } 'DtSec'
    Assert-Rejected { & $cli eval-single -BinIndex 0 -DryRun } 'BinIndex'
    Assert-Rejected { & $cli capture start -Session "$root\session_live_fixg5" -DryRun } 'Protected'

    $one = New-BenchSession $root A first
    $two = New-BenchSession $root B second
    Assert-Result ($one -ne $two -and (Resolve-BenchSession '' $root) -eq $two -and
        (Resolve-BenchSession $one $root) -eq $one -and (Read-BenchSessionMeta $two).mode -eq 'B') 'session pointer'
    Assert-Preview arm '' @{SessionRoot=$root} @('Mode=B') @('-rcmc_radius')
    # Simulate the radius saved by a successful Mode A arm before the 19-frame evaluation.
    $meta = Read-BenchSessionMeta $one
    $meta | Add-Member -NotePropertyName rcmcRadius -NotePropertyValue 450
    Save-BenchSessionMeta $one $meta
    Assert-Preview eval-md '' @{Session=$one; CyclicMode='force'; CyclicEpochStepSec=0.1; ExpectedCycleLength=19; AdcDelayUs=0.50; DopplerCarrierGHz=12
        PhaseComp='model_ca'; UseFittedVelocity=$true; TipGateRef='peak'; TipGateBounds='-0.15,0.15'; TipLeverM=0.874} @(
        '"phaseCompensationMode":"MODEL_CA"','"useFittedVelocityPrior":true','"tipGateReference":"peak"','"adcDelayUs":0.5','"dopplerCarrierHz":12000000000',
        '"tipGateSearchBoundsM":[-0.15,0.15]','"tipLeverM":0.874','"rcmcSearchRadiusBins":450','"expectedCycleLength":19')
    $shortName = Split-Path -Leaf $one
    $inputJson = ConvertTo-Json -InputObject @($one,$two) -Compress
    Assert-Preview eval-md '' @{SessionRoot=$root; Sessions="$shortName, $two"; BatchFrameSelection='all'
        EpochStepSec=0.2; TrackGateM=800} @('bench_eval_md_zt','eval_md_merged_',('"sessionDirs":'+$inputJson),
        '"batchFrameSelection":"all"','"epochStepSec":0.2','"associationGateM":800') @('frameEpochsSec','targets_truth.json')
    $merged = "$root\merged result"
    Assert-Preview eval-md '' @{SessionRoot=$root; Session=$merged; Sessions=@($one,$two); Epochs='0,0.25'
        EpochStepSec=0.2} @(('"sessionDirs":'+$inputJson),$merged.Replace('\','\\'),'"batchFrameSelection":"last"',
        '"frameEpochsSec":[0,0.25]') @('"epochStepSec"','eval_md_merged_')
    Assert-Preview eval-md '' @{Sessions=$one; CyclicEpochStepSec=0.15} @('"sessionDirs":["','"cyclicEpochStepSec":0.15') @('"epochStepSec"')
    Assert-Rejected { & $cli eval-md -Session $two -Sessions $one -EpochStepSec 0.2 -DryRun } 'already exists'
    Assert-Result (![IO.Directory]::Exists($merged) -and !(Get-ChildItem -LiteralPath $root -Filter 'eval_md_merged_*') -and
        (Resolve-BenchSession '' $root) -eq $two) 'merged preview leaves session directories and pointer untouched'
    Assert-Rejected { & $cli arm -Session $two -Mode A -DryRun } 'Mode conflicts'
    $initLog = & $cli init -SessionRoot "$root\new" -Mode B -Tag offline 6>&1 | Out-String -Width 8192
    $current = Resolve-BenchSession '' "$root\new"
    Assert-Result ($initLog.Contains("SESSION=$current") -and (Read-BenchSessionMeta $current).mode -eq 'B') 'CLI init'
    $meta = Read-BenchSessionMeta $current
    Assert-Result ($meta.target_count -eq 10 -and $meta.targets_truth -eq "$current\targets_truth.json") 'default truth metadata'
    $default = (ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($meta.targets_truth))).targets
    Assert-Result ($default.Count -eq 10 -and $default[9].R0_m -eq 120050 -and $default[3].a_radial_mps2 -eq -108) 'default truth'
    foreach ($n in 1..10) {
        $truth = Resolve-BenchTargetsConfig -TargetIndices "1..$n"
        Assert-Result ($truth.targets.Count -eq $n -and $truth.targets[-1].id -eq ($n-1)) "subset length $n"
    }
    foreach ($bad in '0','11','1,1','1..11','1..0','1,,2') {
        Assert-Rejected { & $cli init -SessionRoot $preview -TargetIndices $bad -DryRun } 'TargetIndices'
    }
    $targetFile = "$root\custom targets.json"
    $targetRoot = "$root\target sessions"
    $list = '[{"R0_m":12345,"v_radial_mps":-12.5,"v_Mach":55,"a_radial_mps2":3.5,"a_g":-9},' +
        '{"id":7,"R0_m":22222,"v_Mach":1.5,"a_g":-2},{"R0_m":0,"v_radial_mps":0}]'
    Write-BenchText $targetFile $list
    Assert-Rejected { & $cli init -TargetsJson $targetFile -TargetIndices '1' -DryRun } 'conflicts'
    Assert-Preview init '' @{TargetsJson=$targetFile} @('target_count=3','targets_truth.json')
    $null = & $cli init -SessionRoot $targetRoot -TargetsJson $targetFile
    $custom = Resolve-BenchSession '' $targetRoot
    $meta = Read-BenchSessionMeta $custom
    $archive = "$custom\targets_truth.json"
    $original = [IO.File]::ReadAllText($archive)
    $rows = (ConvertFrom-Json -InputObject $original).targets
    Assert-Result ($meta.target_count -eq 3 -and $meta.targets_truth -eq $archive -and
        [IO.File]::ReadAllBytes($archive)[0] -eq 123) 'custom truth archived UTF8 without BOM'
    Assert-Result ($rows[0].id -eq 0 -and $rows[0].v_radial_mps -eq -12.5 -and $rows[0].a_radial_mps2 -eq 3.5 -and
        $rows[1].id -eq 7 -and [math]::Abs($rows[1].v_radial_mps - 510/[math]::Sqrt(2)) -lt 1e-11 -and
        [math]::Abs($rows[1].a_radial_mps2 + 20/[math]::Sqrt(2)) -lt 1e-12 -and $rows[2].a_radial_mps2 -eq 0) 'motion units and precedence'
    $null = & $cli init -SessionRoot $targetRoot -TargetIndices '1,3,5'
    $subset = Resolve-BenchSession '' $targetRoot
    $rows = (ConvertFrom-Json -InputObject ([IO.File]::ReadAllText("$subset\targets_truth.json"))).targets
    Assert-Result (($rows.R0_m -join ',') -eq '10050,30050,50050') 'one-based subset order'
    $single = '[{"R0_m":9000,"v_radial_mps":12}]'
    Write-BenchText $targetFile $single
    $null = & $cli init -SessionRoot $targetRoot -TargetsJson $targetFile
    $singleton = Resolve-BenchSession '' $targetRoot
    $rows = (ConvertFrom-Json -InputObject ([IO.File]::ReadAllText("$singleton\targets_truth.json"))).targets
    Assert-Result ($rows -is [array] -and $rows.Count -eq 1) 'one target stays an array'
    foreach ($cmd in 'awg','eval-single','eval-md') {
        Assert-Preview $cmd '' @{Session=$custom} @('"targetsJson"', $archive.Replace('\','\\'))
        Assert-Preview $cmd '' @{Session=$custom; TargetsJson=$targetFile} @($targetFile.Replace('\','\\')) @('targets_truth.json')
    }
    foreach ($cmd in 'dryrun','capture','rv-error') {
        $action = if ($cmd -eq 'capture') { 'start' } else { '' }
        Assert-Preview $cmd $action @{Session=$custom} @('--rv-truth', $archive)
        Assert-Preview $cmd $action @{Session=$custom; TargetsJson=$targetFile} @('--rv-truth',$targetFile) @('targets_truth.json')
    }
    Assert-Result ([IO.File]::ReadAllText($archive) -eq $original) 'overrides preserve session truth'
    $trace = Assert-PresetOrder @{Preset='single_zxt4'; TargetsJson=$targetFile; ComputeBackend='opencl'} @(
        'init','preflight','arm','dds','awg','dryrun','capture start','capture stop','eval-single') @(
        "-TargetsJson $targetFile",'target_count=1','--compute-backend opencl','--print-rv-error')
    Assert-Result ($trace -match '(?s)STEP awg .*?"targetsJson".*?STEP eval-single .*?"targetsJson".*?targets_truth.json') 'preset shares archived truth'
    $tooMany = '[' + ((@('{"R0_m":1,"v_Mach":1}') * 11) -join ',') + ']'
    foreach ($invalid in '[]','{"targets":[]}',$tooMany,'[{"R0_m":-1,"v_Mach":1}]','[{"R0_m":3}]',
        '[{"R0_m":1,"v_Mach":"2"}]','[{"R0_m":1,"v_Mach":false}]','[{"R0_m":null,"v_Mach":1}]') {
        Write-BenchText $targetFile $invalid
        Assert-Rejected { & $cli init -SessionRoot $targetRoot -TargetsJson $targetFile } '1\.\.10|R0_m|v_Mach'
    }
    Assert-Result ((Resolve-BenchSession '' $targetRoot) -eq $singleton) 'invalid init preserves pointer'
    foreach ($index in 1,2) {
        $dry = "$custom\dryrun_00$index"
        [void][IO.Directory]::CreateDirectory($dry)
        Write-BenchText "$dry\rv_frames.csv" 'frame_id,range_m,vel_mps'
    }
    Assert-Preview rv-error '' @{Session=$custom} @("$dry\rv_frames.csv",$archive) @('dryrun_001')
    Write-BenchText "$custom\rv_frames.csv" 'frame_id,range_m,vel_mps'
    Assert-Preview rv-error '' @{Session=$custom} @("$custom\rv_frames.csv") @('dryrun_00')
    Assert-Preview rv-error '' @{Session=$custom; RvCsv="$dry\rv_frames.csv"; JsonOut="$custom\review.json"
        RvMatchGateM=75; RangeOffsetM=-3; LoOffsetUs=0.25} @("$dry\rv_frames.csv","$custom\review.json",
        '--rv-match-gate-m 75','--range-offset-m -3 --lo-offset-us 0.25')
    Write-BenchText "$custom\rv_error_summary.json" '{"frame_count":3,"matched_count":9,"mean_range_err_m":-5.5,"mean_vel_err_mps":0.75}'
    Assert-Preview capture status @{Session=$custom} @('complete_cpi','rv_frame_id','lo_error','invalid_rows',
        'mean_range_err_m','-5.5','mean_vel_err_mps','0.75')
    Assert-Preview rv-error '' @{Session=$custom} @('logs\rv_error_summary_')
    Assert-Result (![IO.Directory]::Exists($preview)) 'all previews are read only'
    $quoted = "$root\O'Brien"
    $model = "$quoted\calibration table.mat"
    $batch = Get-BenchMatlabArguments $p $quoted bench_config_dds @{modelFile=$model} 6>$null
    $cfgFile = Get-ChildItem -LiteralPath "$quoted\logs" -Filter 'matlab_cfg_dds_*.json'
    $data = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($cfgFile.FullName))
    Assert-Result ($batch.Count -eq 2 -and $batch[0] -eq '-batch' -and
        $batch[1].Contains("O''Brien") -and !$batch[1].Contains('calibration') -and $data.modelFile -eq $model) 'MATLAB JSON path escaping'
    Assert-Result ([IO.File]::ReadAllBytes($cfgFile.FullName)[0] -eq 123) 'MATLAB JSON no BOM'
    Assert-Result ((& $cli bias start -DryRun 6>&1 | Out-String) -match 'COM13') 'positional bias'
    Assert-Result ((& $cli capture start -Session $one -DryRun 6>&1 | Out-String -Width 8192) -match '(?s)receiver .*relay ') 'start order'
    Assert-Rejected { & $cli uxr -Session $one -DryRun } 'relay'
    foreach ($log in 'rv_frames.jsonl','frame_manifest.jsonl','rv_frames.csv','lo_delays_us.csv') {
        $dir = New-BenchSession $root
        Write-BenchText "$dir\$log" ''
        Assert-Rejected { & $cli capture start -Session $dir -DryRun } 'Existing capture'
    }
    Test-EmptySerialOffline
    Test-LatencyOffline
    Test-PushAndIlaOffline
    Test-SelfTestOffline
    # Optional cross-repository check. The offline relay exits before any socket setup.
    if ($OfflinePython -or $OfflineFpgaRoot) {
        if (!$OfflinePython -or !$OfflineFpgaRoot) { throw 'Set both OfflinePython and OfflineFpgaRoot' }
        $relayProfile = "$root\offline_relay.psd1"
        Write-BenchText $relayProfile ($profileText.Replace($p.Python,$OfflinePython).Replace($p.FpgaRoot,$OfflineFpgaRoot))
        $csv = @('frame_id,range_m,vel_mps','7,10053,3469','7,30055,3468','8,30054,3471','8,10054,3468')
        Write-BenchText "$subset\rv_frames.csv" ($csv -join [Environment]::NewLine)
        $report = & $cli rv-error -Profile $relayProfile -Session $subset 6>&1 | Out-String -Width 8192
        $summary = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText("$subset\rv_error_summary.json"))
        Assert-Result ($report.Contains('RV_ERR_SUMMARY') -and $report.Contains('equiv_delay=') -and
            $report -match '(rec|replace) --range-offset-m' -and $report.Contains('or --lo-offset-us')) 'offline calibration output'
        Assert-Result ($summary.mean_range_err_m -eq 4 -and $summary.mean_vel_err_mps -eq 1 -and
            $summary.matched_count -eq 4 -and $summary.suggest_range_offset_m -eq -4) 'offline error means'
        $null = & $cli rv-error -Profile $relayProfile -Session $subset -RvMatchGateM 0
        $latest = Get-ChildItem -LiteralPath "$subset\logs" -Filter 'rv_error_summary_*.json'
        $empty = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($latest.FullName))
        Assert-Result ($empty.matched_count -eq 0 -and $null -eq $empty.mean_range_err_m) 'offline unmatched summary'
        $offline = Import-BenchProfile $relayProfile
        foreach ($mode in 'A','B') {
            $loSession = New-BenchSession $root -Mode $mode
            $loArgs = Get-BenchLoPushArguments $offline (Resolve-BenchModeConfig $offline $mode) $loSession "$loSession\targets_truth.json"
            $push = & $OfflinePython @loArgs --dry-run
            Assert-Result ($LASTEXITCODE -eq 0 -and $push -match 'LO_PUSH_PASS') "offline $mode push"
            $table = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText("$loSession\lo_pushed_table.json"))
            Assert-Result (!$table.lo_sent -and $table.lo_active_targets -eq 10 -and
                $table.lo_quantized_delays_us.Count -eq 10 -and $table.lo_step_ticks_10.Count -eq 10) "offline $mode table"
        }
        $rows = @(
            'frame_id,rx_unix_ns,proc_latency_us,range_m,vel_mps'
            foreach ($id in 1..10) {
                $ns = 1700000000000000000L + 1200000L*$id
                foreach ($t in $table.targets) { "$id,$ns,150,$($t.range_m),$($t.v_radial_mps)" }
            }
        )
        Write-BenchText "$loSession\rv_frames.csv" ($rows -join [Environment]::NewLine)
        $null = & $cli rv-error -Profile $relayProfile -Session $loSession
        $rv = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText("$loSession\rv_error_summary.json"))
        Assert-Result ($rv.full_detect_frames -eq 10 -and $rv.full_detect_rate -eq 1 -and $rv.expected_targets_per_frame -eq 10 -and
            $rv.skipped_frame_ids -eq 0 -and $rv.frame_dt_ms.count -eq 9 -and $rv.frame_dt_ms.median -eq 1.2 -and
            $rv.proc_latency_us.count -eq 10 -and $rv.proc_latency_us.p95 -eq 150) 'real relay full detections and timing'
        Write-BenchText "$root\count.csv" (@('Proc_latency_valid,Proc_latency_cycles','1,C8','0,04','1,190') -join [Environment]::NewLine)
        $timing = & $OfflinePython "$OfflineFpgaRoot\repo\script\count_stage_timing.py" "$root\count.csv" --clock-mhz 200.0 --out "$root\count_timing.csv" --json-out "$root\count_timing.json"
        Assert-Result ($LASTEXITCODE -eq 0 -and $timing -match 'COUNT_ILA_TIMING_PASS.*mean_us=1.5') 'real count decoder'
    }
    # Run the non-preview read-only path against a local stub with no Ethernet or VIO.
    $fake = "$root\offline_vivado.cmd"
    $mockProfile = "$root\offline.psd1"
    $fakeArgs = @('@echo off','echo %*','echo VIO_RAW_START','echo enabled=0 ARP_peer_ready=0 rcmc_radius=0','echo VIO_RAW_END')
    Write-BenchText $fake ($fakeArgs -join [Environment]::NewLine)
    Write-BenchText $mockProfile ($profileText.Replace($p.Vivado,$fake))
    Assert-Result ((Import-BenchProfile $mockProfile).Vivado -eq $fake) 'offline stub path'
    $before = [IO.File]::ReadAllText("$one\session_meta.json")
    $vio = & $cli arm -Session $one -Profile $mockProfile -StatusOnly 6>&1 | Out-String -Width 8192
    Assert-Result ($vio -match 'count read-only VIO .*enabled=0' -and $vio -match 'hrrp read-only VIO .*rcmc_radius=0' -and
        $vio -notmatch 'Get-NetNeighbor|ARP PASS' -and $vio -match 'ARP_peer_ready=0') 'cold readback'
    $savedVio = @(Get-ChildItem -LiteralPath "$one\logs" -Filter '*_arm_*.log')
    Assert-Result ($savedVio.Count -eq 2 -and [IO.File]::ReadAllText("$one\session_meta.json") -eq $before) 'no session mutation'
    foreach ($log in $savedVio) {
        Assert-Result ([IO.File]::ReadAllText($log.FullName) -match '(?s)-status_only.*VIO_RAW_START.*VIO_RAW_END') 'full VIO log'
    }
    # The fake tool exits 7 only if its first line reaches both console and
    # disk while it is running. Buffered output gets a different exit code.
    $streamSession = New-BenchSession $root
    $probe = @('@echo off','echo STREAM_READY','set "ACK=%~dp0stream.ack"',
        '"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -Command "for ($i=0; $i -lt 100 -and ![IO.File]::Exists($env:ACK); $i++) { Start-Sleep -Milliseconds 50 }"',
        'if not exist "%ACK%" exit /b 8','echo STREAM_DIAGNOSTIC 1>&2','exit /b 7')
    Write-BenchText $fake ($probe -join [Environment]::NewLine)
    Assert-Rejected {
        & $cli arm -Session $streamSession -Profile $mockProfile -StatusOnly -Target count 6>&1 |
            ForEach-Object {
                if ("$_" -eq 'STREAM_READY') {
                    $log = Get-ChildItem -LiteralPath "$streamSession\logs" -Filter 'count_arm_*.log'
                    $reader = [IO.StreamReader]::new([IO.File]::Open($log.FullName,'Open','Read','ReadWrite'))
                    try {
                        if ($reader.ReadLine() -eq 'STREAM_READY') { Write-BenchText "$root\stream.ack" 'ok' }
                    } finally { $reader.Dispose() }
                }
            }
    } 'exit 7'
    $failedLog = Get-ChildItem -LiteralPath "$streamSession\logs" -Filter 'count_arm_*.log'
    Assert-Result ([IO.File]::ReadAllBytes($failedLog.FullName)[0] -eq [byte][char]'S' -and
        [IO.File]::ReadAllText($failedLog.FullName) -match '(?s)STREAM_READY.*STREAM_DIAGNOSTIC') 'failed tool log retained without BOM'

    $epochDir = New-BenchSession $root
    Test-PresetTimeoutOffline $epochDir
    $rvLog = "$epochDir\rv_frames.jsonl"
    $manifestLog = "$epochDir\frame_manifest.jsonl"
    $sent = '{"rv_frame_id":4294967295,"hrrp_frame_id":0,"status":"sent","hrrp_sent":true,"lo_sent":true}'
    $last = '{"rv_frame_id":0,"hrrp_frame_id":1,"status":"no_next_epoch"}'
    Write-BenchText $rvLog '{"frame_id":4294967295}'
    Assert-Result (!(Test-BenchBatchProgress $epochDir 4294967295L 1 2)) 'wait for manifest'
    Write-BenchText $manifestLog $sent
    Assert-Result (Test-BenchBatchProgress $epochDir 4294967295L 1 2) 'first batch'
    Write-BenchText $rvLog (@('{"frame_id":4294967295}','{"frame_id":0}') -join [Environment]::NewLine)
    Write-BenchText $manifestLog (@($sent,$last) -join [Environment]::NewLine)
    Assert-Result (Test-BenchBatchProgress $epochDir 4294967295L 2 2) 'uint32 wrap and no_next_epoch'
    Assert-Rejected { Test-BenchBatchProgress $epochDir 4294967295L 1 2 } 'advance'
    Assert-Rejected { Test-BenchBatchProgress $epochDir 0 2 2 } 'mismatch'
    Write-BenchText $manifestLog ($sent.Replace('"hrrp_frame_id":0','"hrrp_frame_id":1'))
    Assert-Rejected { Test-BenchBatchProgress $epochDir 4294967295L 2 2 } 'HRRP mapping'
    Write-BenchText $manifestLog ($sent.Replace('"sent"','"lo_error"'))
    Assert-Rejected { Test-BenchBatchProgress $epochDir 4294967295L 2 2 } 'Relay failed'
    Write-BenchText "$root\unsafe.psd1" ($profileText.Replace('47DRCOUNT001','*'))
    Assert-Rejected { & $cli boot -Profile "$root\unsafe.psd1" -DryRun } 'JTAG'
    Write-BenchText "$root\unsafe.psd1" ($profileText.Replace('COM13','COM23'))
    Assert-Rejected { & $cli bias start -Profile "$root\unsafe.psd1" -DryRun } 'COM23'
    $ok = 'COUNT_PS_INIT_LAUNCH_PASS'
    $uart = 'rf1_lmk04828 pll1_lock=0x1 pll2_lock=0x1 Successfully ran MTS Example'
    Assert-Result (Test-BenchBootLog count $ok $uart 0) 'count boot'
    Assert-Result (!(Test-BenchBootLog count $ok $uart 1)) 'XSCT exit'
    Assert-Result (!(Test-BenchBootLog count $ok ($uart.Replace('pll2','other')) 0)) 'dual lock'
    Assert-Result (!(Test-BenchBootLog hrrp '' '' 0 -SkipUartCheck)) 'XSCT token'
    Assert-Result (Test-BenchBootLog hrrp $ok 'ADC1 TileState=0x0F ADC0 TileState=0x0F PL_UDP_INIT_READY' 0) 'hrrp boot'
    Assert-Result (!(Test-BenchBootLog hrrp $ok 'ADC1 TileState=0x0F ADC0 TileState=0x01 PL_UDP_INIT_READY' 0)) 'ADC0 state'
    Assert-Result (!(Test-BenchBootLog hrrp $ok 'ADC1 TileState=0x0F PL_UDP_INIT_READY' 0)) 'missing ADC0'
    $count = 'udp_link_up=1 udp_configured=1 udp_cfg_fault=0 ARP_peer_ready=1 u_udp_vio MAC=02:00:00:00:00:03 local_ip=192.168.10.3 peer_ip=192.168.10.100 local_port=5000 peer_port=12002 board_id=3'
    Assert-Result (Test-BenchCountArmLog $count $p) 'count readback'
    foreach ($bad in 'ARP_peer_ready=1','udp_cfg_fault=0','board_id=3','peer_port=12002','udp_configured=1') {
        Assert-Result (!(Test-BenchCountArmLog ($count.Replace($bad,'')) $p)) $bad
    }
    $hrrp = 'host_mode=1 delay_us=1200 enabled=1 link=1 configured=1 ARP_peer_ready=1 u_udp_vio local_ip=192.168.10.2 peer_ip=192.168.10.100 local_port=5000 peer_port=12001 board_id=2'
    $bypass = 'DDR=3 ' + $hrrp.Replace('delay_us=1200 enabled=1','delay_us=0 enabled=0')
    Assert-Result (Test-BenchHrrpArmLog "$bypass rcmc_radius=80 effective_radius=80" $p B 0 80 -Image 6us_d1) '6us bypass'
    Assert-Result (!(Test-BenchHrrpArmLog "$bypass rcmc_radius=80 effective_radius=81" $p B -Image 6us_d1)) '6us effective radius'
    Assert-Result (!(Test-BenchHrrpArmLog "$bypass rcmc_radius=81 effective_radius=80" $p B 0 80 -PassRcmcRadius $true)) 'explicit radius policy'
    Assert-Result (!(Test-BenchHrrpArmLog $bypass $p B 1200)) 'disabled delay is only valid for zero'
    Assert-Result (Test-BenchHrrpArmLog "DDR=3 $hrrp" $p A -Image dly_d3) 'legacy override omits radius'
    Assert-Result (Test-BenchHrrpArmLog "DDR=3 $hrrp rcmc_radius=250 effective_radius=250" $p B -Image fixg5_d2) 'fixed image overrides B radius'
    foreach ($ddr in 'DDR=3','DDR=0x00000000 ready=3','ready=3') {
        Assert-Result (Test-BenchHrrpArmLog "$ddr $hrrp rcmc_radius=250 effective_radius=250" $p) $ddr
        Assert-Result (Test-BenchHrrpArmLog "$ddr $hrrp" $p B) 'B radius omitted'
    }
    Assert-Result (!(Test-BenchHrrpArmLog "DDR=3 $hrrp rcmc_radius=250 effective_radius=25" $p)) 'radius mismatch'
    Assert-Result (!(Test-BenchHrrpArmLog "DDR=0x0 ready=2 $hrrp" $p B)) 'DDR not ready'
    foreach ($field in 'link','configured','ARP_peer_ready') {
        $readback = "DDR=3 $hrrp"
        Assert-Result (!(Test-BenchHrrpArmLog ($readback.Replace("$field=1",'')) $p B)) "missing HRRP $field"
        Assert-Result (!(Test-BenchHrrpArmLog ($readback.Replace("$field=1","$field=0")) $p B)) "bad HRRP $field"
    }
    $summary = 'frames=3 invalid=0 stale=0 skipped=0 hrrp_sent=0 lo_sent=0 lo_errors=0'
    Assert-Result (!(Parse-BenchDryRunSummary $summary $one).Passed) 'missing frames'
    $rows = @(1..3 | ForEach-Object { '{"frame_id":' + $_ + '}' }) -join [Environment]::NewLine
    Write-BenchText "$one\rv_frames.jsonl" $rows
    Write-BenchText "$one\frame_manifest.jsonl" ($rows.Replace('frame_id','rv_frame_id'))
    $result = Parse-BenchDryRunSummary $summary $one
    Assert-Result ($result.Passed -and $result.rv_frame_id -eq 3) 'real relay logs'
    $errorLine = 'RV_ERR_SUMMARY frames=3 matched=3/3 measured=3 mean_dR=+1.000 m mean_dv=-1.500 m/s'
    $withErrors = $summary + [Environment]::NewLine + $errorLine
    Assert-Result ((Parse-BenchDryRunSummary $withErrors $one).Passed) 'dryrun with RV error summary'
    $incomplete = $summary.Replace('frames=3','frames=2') + [Environment]::NewLine + $errorLine
    Assert-Result (!(Parse-BenchDryRunSummary $incomplete $one).Passed) 'RV stats cannot mask missing relay frames'
    Assert-Result (!(Parse-BenchDryRunSummary ($summary.Replace('lo_errors=0','lo_errors=bad')) $one).Passed) 'invalid error count'
    Assert-Result (!(Parse-BenchDryRunSummary '' $one).Passed) 'absent summary'
    Write-BenchText "$one\rv_frames.jsonl" ($rows.Replace('frame_id','rv_frame_id'))
    Assert-Result ((Parse-BenchDryRunSummary $summary $one).rv_frame_id -eq 3) 'alternate rv_frame_id'
    foreach ($field in 'invalid','hrrp_sent','lo_sent','lo_errors','stale') {
        Assert-Result (!(Parse-BenchDryRunSummary ($summary.Replace("$field=0","$field=1")) $one).Passed) $field
    }
    Write-BenchText "$one\frame_manifest.jsonl" '{"rv_frame_id":3,"lo_error":"timeout"}'
    Assert-Result (!(Parse-BenchDryRunSummary $summary $one).Passed) 'manifest error'
    $payload = [byte[]]::new(262176)
    [Text.Encoding]::ASCII.GetBytes('HRRP').CopyTo($payload,0)
    $payload[4]=1; $payload[5]=1; $payload[6]=32; $payload[14]=4
    [IO.File]::WriteAllBytes("$one\cpi_ok.bin",$payload)
    [IO.File]::WriteAllBytes("$one\cpi_short.bin",[byte[]]::new(24))
    $stats = Get-BenchCaptureStats $one
    Assert-Result ($stats.complete_cpi -eq 1 -and $stats.lo_error -eq 1 -and $stats.rv_frame_id -eq 3) 'capture stats'

    Test-CaptureStartOffline
    Test-CaptureStartOffline '18000,30000,42000,54000,66000'
    Test-CaptureWaitOffline $payload
    Test-DetachedAwgOffline
    $record = Start-BenchManagedProcess $two relay "$PSHOME\powershell.exe" @('-NoProfile','-Command','Start-Sleep -Seconds 60')
    $child = Get-Process -Id $record.pid
    $json = [IO.File]::ReadAllText("$two\procs.json")
    Assert-Result ($json.Contains('start_time_utc') -and $json.Contains('stderr_log') -and
        [IO.File]::Exists($record.stdout_log) -and (Get-BenchManagedProcesses $two).state -eq 'running') 'managed process'
    Assert-Result ((& $cli capture status -Session $two 6>&1 | Out-String) -match 'running') 'CLI status'
    & $cli capture stop -Session $two -DryRun | Out-Null
    Assert-Result (!$child.HasExited) 'preview did not stop child'
    Write-BenchText "$two\procs.json" ($json.Replace($record.start_time_utc,[datetime]::UtcNow.AddMinutes(-2).ToString('o')))
    Assert-Rejected { Stop-BenchManagedProcess $two relay } 'StartTime'
    Assert-Result (!$child.HasExited) 'wrong identity survived'
    Write-BenchText "$two\procs.json" $json
    $awg = Start-BenchManagedProcess $two awg "$PSHOME\powershell.exe" @('-NoProfile','-Command','Start-Sleep -Seconds 60')
    $awgChild = Get-Process -Id $awg.pid
    Assert-Result ((Get-BenchManagedProcesses $two awg).state -eq 'running') 'background AWG running'
    Assert-Rejected { Start-BenchManagedProcess $two awg "$PSHOME\powershell.exe" @('-NoProfile') } 'Already managed'
    $status = & $cli capture status -Session $two 6>&1 | Out-String -Width 8192
    Assert-Result ($status -match 'awg' -and $status -match 'relay') 'two managed services'
    $logInfo = & $cli capture logs -Session $two -Service awg 6>&1 | Out-String -Width 8192
    Assert-Result ($logInfo.Contains($awg.stdout_log)) 'CLI AWG logs'
    & $cli capture stop -Session $two -Service awg
    Assert-Result ($awgChild.WaitForExit(3000) -and !$child.HasExited -and
        (Get-BenchManagedProcesses $two awg).state -eq 'exited') 'stop AWG only'
    & $cli capture stop -Session $two -Service relay
    Assert-Result ($child.WaitForExit(3000) -and (Get-BenchManagedProcesses $two relay).state -eq 'exited') 'managed stop'
    foreach ($path in "$two\procs.json","$two\session_meta.json","$root\.current_session") {
        Assert-Result ([IO.File]::ReadAllBytes($path)[0] -ne 239) "No BOM: $path"
    }
} finally {
    if ($awgChild -and !$awgChild.HasExited) { $awgChild.Kill(); [void]$awgChild.WaitForExit(3000) }
    if ($child -and !$child.HasExited) { $child.Kill(); [void]$child.WaitForExit(3000) }
    if ([IO.Directory]::Exists($root)) {
        $resolved = (Resolve-Path -LiteralPath $root).Path
        if ($resolved -ne [IO.Path]::GetFullPath($root) -or (Split-Path -Leaf $resolved) -notmatch '^bench test [0-9a-f]{32}$') {
            throw 'Refusing unexpected cleanup path'
        }
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
Write-Host "BENCH_CLI_PASS ($checks checks, PowerShell $($PSVersionTable.PSVersion))"
