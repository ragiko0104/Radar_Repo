# Dot-sourced by run-preset. Pin init's session even if another user runs init.
function Invoke-PresetStep {
    param([string]$Name, [hashtable]$Params = @{}, [string]$Action)
    $call = @{Command=$Name; Mode=$cfg.Mode; Profile=$Profile; DryRun=$DryRun}
    $title = $Name
    if ($Action) { $call.SubCommand = $Action; $title += " $Action" }
    if ($Name -eq 'init') { $call.SessionRoot = $SessionRoot }
    else { $call.Session = $presetSession }
    if ($Name -in 'awg','dryrun','eval-single','eval-md','dds-push','lo-eval' -or
        ($Name -eq 'uxr' -and $Params['Process']) -or ($Name -eq 'capture' -and $Action -eq 'start')) {
        $Params.TargetsJson = "$presetSession\targets_truth.json"
    }
    $parts = foreach ($key in $Params.Keys) {
        $value = $Params[$key]
        if ($value -is [bool]) {
            if ($value) { "-$key" }
        } else { "-$key $value" }
    }
    $call += $Params
    Write-Host "STEP $title $($parts -join ' ')"
    & $presetCli @call
}

function Confirm-PresetStep {
    param([string]$Message)
    Write-Host "CONFIRM $Message"
    if (!$DryRun -and !$Yes -and (Read-Host 'Type YES to continue') -ne 'YES') {
        throw 'Preset cancelled'
    }
}

function Wait-PresetCapture {
    param([int]$CpiCount, [int]$Batch = 0)
    if ($Batch) {
        $expected = ($firstId + $Batch - 1) % 4294967296L
        Write-Host "WAIT batch $Batch rv_frame_id=$expected timeout=$WaitTimeoutSec s"
    } else { Write-Host "WAIT complete_cpi >= $CpiCount timeout=$WaitTimeoutSec s" }
    if ($DryRun) { return }
    $timer = [Diagnostics.Stopwatch]::StartNew()
    do {
        $active = @(Get-BenchManagedProcesses $presetSession | Where-Object state -eq 'running' |
            Select-Object -ExpandProperty service)
        if ($active -notcontains 'relay') { throw "Relay exited. Check $presetSession\logs" }
        if ($Batch) {
            if (Test-BenchBatchProgress $presetSession $firstId $Batch $epochCount) { return }
        } else {
            $stats = Get-BenchCaptureStats $presetSession
            if ($stats.lo_error) { throw "LO error. Check $presetSession\frame_manifest.jsonl" }
            if ($stats.complete_cpi -ge $CpiCount) {
                $stats | Format-List | Out-Host
                # The final CPI can reach disk before the viewer finishes its PNG.
                if ($active -contains 'receiver' -and $Receiver -eq 'viewer' -and
                    ($SavePng -or $MaxCpiFrames -gt 0)) {
                    $grace = [Diagnostics.Stopwatch]::StartNew()
                    while (Get-BenchManagedProcesses $presetSession receiver | Where-Object state -eq 'running') {
                        $remainingMs = 8000 - $grace.ElapsedMilliseconds
                        if ($remainingMs -le 0) { break }
                        Start-Sleep -Milliseconds ([Math]::Min(200,$remainingMs))
                    }
                }
                return
            }
        }
        if ($active -notcontains 'receiver') { throw "Receiver exited before completion. Check $presetSession\logs" }
        Start-Sleep -Milliseconds 250
    } while ($timer.Elapsed.TotalSeconds -lt $WaitTimeoutSec)
    throw "Capture timeout after $WaitTimeoutSec s, batch=$Batch, required CPI=$CpiCount. Check $presetSession"
}

function Confirm-SelfTestPrerequisites {
    if ($SkipPrereqCheck) { Write-Host 'SKIP selftest_count / selftest_dds prerequisite checks'; return }
    $prior = [ordered]@{selftest_count=$CountSelfTestSession; selftest_dds=$DdsSelfTestSession}
    foreach ($name in $prior.Keys) {
        if (!$prior[$name]) {
            Confirm-PresetStep "$name has already passed. Verify the previous session before continuing."
            continue
        }
        $path = "$(Get-BenchPath $prior[$name])\$($name)_result.json"
        # Calibration can use raw measurements. They cannot certify a passed self-test.
        if ($AutoCalibrate -and ![IO.File]::Exists($path)) {
            Confirm-PresetStep "$name has already passed. Only raw calibration data available in $($prior[$name])."
            continue
        }
        Write-Host "CHECK $path passed=true"
        if (![IO.File]::Exists($path)) { throw "Missing prerequisite: $path" }
        $previous = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($path))
        if ($previous -isnot [pscustomobject] -or !$previous.PSObject.Properties['passed'] -or
            $previous.passed -isnot [bool] -or !$previous.passed) { throw "Prerequisite failed: $path" }
    }
}

function Read-SelfTestReport {
    param([string]$Directory, [string]$Pattern)
    # Each self-test owns a fresh session. Reject ambiguous results.
    $files = @(Get-ChildItem -LiteralPath $Directory -File -Filter $Pattern)
    if ($files.Count -ne 1) { throw "Expected one $Pattern in $Directory" }
    ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($files[0].FullName))
}

function Invoke-CountSelfTest {
    Write-Host 'Keep B12 isolated from the 1.2 ms RV frame sync. Use the RV IF tap on UXR CH2.'
    if ($ColdBoot) { Invoke-PresetStep boot @{Target='count'} }
    Invoke-PresetStep arm @{Target='count'}
    if (!$SkipAwg) { Invoke-PresetStep awg @{Waveform='rv_rf'} }
    Invoke-PresetStep uxr @{Channels='CH2'; Waveform='rv_rf'; Process='rv'; AllowWithoutRelay=$true; NoPlots=[bool]$NoPlots}
    $smoke = Invoke-PresetStep dryrun @{MaxFrames=10; RvMatchGateM=$RvMatchGateM}
    if ($WithIla) { Invoke-PresetStep ila @{Target='count'} }
    if ($DryRun) { return }
    $testResult.uxr = (Read-SelfTestReport "$presetSession\uxr" 'uxr_*.json').processing.rv
    $dir = @(Get-ChildItem -LiteralPath $presetSession -Directory -Filter 'dryrun_*')
    if ($dir.Count -ne 1) { throw 'Expected one dryrun directory' }
    $testResult.rv = Read-SelfTestReport $dir[0].FullName 'rv_error_summary.json'
    if ($WithIla) { $testResult.ila = Read-SelfTestReport "$presetSession\ila" 'count_ila_timing.json' }
    $rv = $testResult.rv
    $scope = $testResult.uxr
    if (!$smoke.Passed -or $rv.frame_count -ne 10 -or $rv.full_detect_frames -ne 10 -or
        $rv.expected_targets_per_frame -ne $expectedCount -or $rv.full_detect_rate -ne 1 -or
        $rv.skipped_frame_ids -ne 0 -or $rv.frame_dt_ms.count -ne 9 -or $rv.proc_latency_us.count -ne 10) {
        throw "Incomplete RV detection or timing. Check $($dir[0].FullName)\rv_error_summary.json"
    }
    if ($scope.expectedCount -ne $expectedCount -or $scope.detectedCount -ne $expectedCount -or
        $scope.matchedCount -ne $expectedCount) { throw 'CH2 RV target mismatch' }
}

function Invoke-DdsSelfTest {
    Confirm-PresetStep ".1 SD boot complete, B12 still paused, combined RF connected via attenuator to UXR CH$Channel"
    Invoke-PresetStep dds
    Invoke-PresetStep dds-push @{LoOffsetUs=$LoOffsetUs}
    if (!$SkipAwg) { Invoke-PresetStep awg @{Waveform='zxt4'} }
    $trigger = if ($SkipAwg) { 'AWG CH3+ or external trigger' } else { 'AWG CH3+' }
    $edge = switch -Wildcard ($p.DsoTriggerSlope) { 'NEG*' { 'negative' } 'POS*' { 'positive' } default { 'either' } }
    Confirm-PresetStep "LO_PUSH_PASS, $trigger (33.2 ms frame period) reconnected to .1 B12, UXR $($p.DsoTriggerSource) $edge edge at $($p.DsoTriggerLevelV) V, UXR CH$Channel ready"
    $table = "$presetSession\lo_pushed_table.json"
    $testResult.pushedTableJson = $table
    try {
        Invoke-PresetStep lo-eval @{Channel=$Channel; SampleRateGSa=$SampleRateGSa; CaptureDurationMs=$CaptureDurationMs
            TimebaseDelayMs=$TimebaseDelayMs; PushedTableJson=$table; NoPlots=[bool]$NoPlots}
    } finally {
        # LO_EVAL_FAIL also writes measurements. Keep them in the failed self-test.
        if (!$DryRun -and [IO.Directory]::GetFiles($presetSession,'lo_eval_*.json').Length) {
            $testResult.lo = Read-SelfTestReport $presetSession 'lo_eval_*.json'
        }
    }
    if ($DryRun) { return }
    $lo = $testResult['lo']
    if (!$lo) { throw 'Missing lo_eval_*.json' }
    if ($lo.passed -isnot [bool] -or !$lo.passed -or $lo.expectedCount -ne $expectedCount -or
        $lo.matchedCount -ne $expectedCount -or $lo.missingCount -or $lo.extraCount) {
        throw 'Incomplete LO match or delay out of tolerance'
    }
}

function Invoke-HrrpSelfTest {
    Confirm-PresetStep '.1 SD ready, .1 LO restored to mixer, .3 RV IF restored to UXR CH2, CH1 on beat tap, .2 COM23 bias manual, AWG B12 paused'
    if ($ColdBoot) { Invoke-PresetStep boot }
    $arm = @{DelayUs=$DelayUs}
    if ($cfg.PassRcmcRadius) { $arm.RcmcRadius = $RcmcRadius }
    Invoke-PresetStep arm $arm
    Invoke-PresetStep dds
    Invoke-PresetStep awg @{Waveform='zxt4'}
    $offsets = @{LoOffsetUs=$LoOffsetUs; RangeOffsetM=$RangeOffsetM; RvMatchGateM=$RvMatchGateM}
    $null = Invoke-PresetStep dryrun ($offsets + @{MaxFrames=3})
    Invoke-PresetStep capture ($offsets + @{MaxCpiFrames=$MaxCpiFrames; ShowGui=[bool]$ShowGui}) start
    try {
        Wait-PresetCapture -CpiCount $MaxCpiFrames
        Invoke-PresetStep uxr @{Channels='CH1'; Process='isar'; NoPlots=[bool]$NoPlots}
        Invoke-PresetStep ila @{Target='hrrp'}
    } finally {
        Invoke-PresetStep capture @{} stop
    }
    Invoke-PresetStep eval-single @{Waveform='zxt4'; RcmcRadius=$RcmcRadius; NoPlots=[bool]$NoPlots}
    $latency = Invoke-PresetStep eval-latency
    if ($DryRun) { return }
    $testResult.capture = Get-BenchCaptureStats $presetSession
    $testResult.uxr = (Read-SelfTestReport "$presetSession\uxr" 'uxr_*.json').processing.isar
    $eval = Read-SelfTestReport "$presetSession\eval_single" 'eval_*.json'
    $testResult.metrics = $eval.metrics
    $testResult.latencyJson = "$presetSession\latency_summary.json"
    if ($testResult.capture.lo_error -or $testResult.capture.complete_cpi -lt $MaxCpiFrames -or
        $testResult.uxr.targetCount -ne $expectedCount -or $testResult.uxr.validCount -ne $expectedCount -or
        $eval.targetCount -ne $expectedCount -or @($eval.metrics).Count -ne $expectedCount) {
        throw 'Incomplete CPI, LO, CH1 ISAR or NCC results'
    }
    foreach ($metric in $eval.metrics) {
        if ($null -eq $metric.ncc -or !($metric.ncc -ge -1 -and $metric.ncc -le 1)) { throw 'Invalid NCC' }
    }
    $stage = 'processing start to MAC complete'
    if (!$latency.proc_latency_us.count -or !$latency.host.rx_to_hrrp_tx_us.count -or
        !$latency.host.rx_to_lo_tx_us.count -or !$latency.host.lo_tx_to_ack_us.count -or
        !$latency.host.rx_to_lo_ack_us.count -or $latency.hrrp.count -lt $MaxCpiFrames -or
        !$latency.ila.hrrp_ms.Contains($stage) -or
        $latency.ila.hrrp_ms[$stage].max -gt 33.2) { throw 'Incomplete latency data or HRRP over 33.2 ms' }
}

function Invoke-BenchSelfTest {
    $path = "$presetSession\$($Preset)_result.json"
    $testResult = [ordered]@{preset=$Preset; mode=$cfg.Mode; session=$presetSession; passed=$false}
    try {
        if (!$DryRun) {
            $expectedCount = (Read-BenchSessionMeta $presetSession).target_count
            $testResult.expectedCount = $expectedCount
        }
        $checks = @{Preset=$Preset}
        if ($Preset -eq 'selftest_count') { $checks.WithIla = [bool]$WithIla }
        if ($Preset -in 'selftest_count','selftest_dds') { $checks.SkipAwg = [bool]$SkipAwg }
        Invoke-PresetStep preflight $checks
        switch ($Preset) {
            selftest_count { Invoke-CountSelfTest }
            selftest_dds   { Invoke-DdsSelfTest }
            selftest_hrrp  { Invoke-HrrpSelfTest }
        }
        $testResult.passed = $true
    } catch {
        $testResult.error = $_.Exception.Message
        throw
    } finally {
        if (!$DryRun) { Write-BenchText $path (ConvertTo-Json -InputObject $testResult -Depth 20) }
        Write-Host "RESULT $path"
    }
    if (!$DryRun) { Write-Host "$Preset PASS" }
}

function Invoke-BenchPreset {
    param([string]$PresetCli)
    if ($Preset -eq 'selftest_hrrp') { Confirm-SelfTestPrerequisites }
    $multi = $Preset -eq 'multiframe'
    $scheduled = $multi -and !$CyclicPlayback
    if ($scheduled) {
        if (!$Epochs) { $Epochs = '0:0.2:2.0' }
        $epochCount = @(ConvertTo-BenchEpochs $Epochs -Multi).Count
    } elseif ($Preset -like 'single_*') { $model = $Preset.Substring(7).ToLowerInvariant() }
    $initParams = @{}
    if ($Tag) { $initParams.Tag = $Tag }
    if ($TargetIndices) { $initParams.TargetIndices = $TargetIndices }
    if ($TargetsJson) { $initParams.TargetsJson = $TargetsJson }
    $init = Invoke-PresetStep init $initParams
    if ($init -notmatch '^SESSION=(.+)$') { throw 'Missing session from init' }
    $presetSession = $Matches[1]
    Write-Host $init
    if ($Preset -like 'selftest_*') { Invoke-BenchSelfTest; return }
    Invoke-PresetStep preflight
    Confirm-PresetStep '.1 SD BOOT.BIN ready, .2 COM23 bias set manually, AWG B12 paused for DDS'
    if ($ColdBoot) { Invoke-PresetStep boot }
    $arm = @{DelayUs=$DelayUs}
    if ($cfg.PassRcmcRadius) { $arm.RcmcRadius = $RcmcRadius }
    Invoke-PresetStep arm $arm
    Invoke-PresetStep dds
    if (!$multi -and !$SkipAwg) { Invoke-PresetStep awg @{Waveform=$model} }
    if ($scheduled -or ($SkipAwg -and !$multi)) { Write-Host 'Supply three RV triggers for dryrun. For multiframe stop after the third.' }
    if ($CyclicPlayback) { Write-Host 'Supply RV triggers from the external cyclic AWG for dryrun.' }
    $offsets = @{LoOffsetUs=$LoOffsetUs; RangeOffsetM=$RangeOffsetM; RvMatchGateM=$RvMatchGateM; NoRvError=[bool]$NoRvError}
    if ($RvErrorInterval) { $offsets.RvErrorInterval = $RvErrorInterval }
    $smoke = Invoke-PresetStep dryrun ($offsets + @{MaxFrames=3})
    if (!$DryRun) { $smoke | Format-List | Out-Host }
    $capture = $offsets + @{Receiver=$Receiver}
    if ($Receiver -eq 'viewer') {
        $capture += @{NoIsarRender=[bool]$NoIsarRender; SavePng=[bool]$SavePng; ShowGui=[bool]$ShowGui
                      ViewerPhaseComp=$ViewerPhaseComp; ComputeBackend=$ComputeBackend}
        if (!$scheduled) { $capture.MaxCpiFrames = $MaxCpiFrames }
    }
    if ($CyclicPlayback) {
        Confirm-PresetStep "AWG is playing the multiframe echo in a loop, epoch step $EpochStepSec s"
        $capture += @{CyclicPlayback=$true; EpochStepSec=$EpochStepSec}
        if ($CompensateRvDelay) { $capture.CompensateRvDelay = $true }
    } elseif ($scheduled) {
        if ($DryRun) {
            Write-Host 'FirstFrameId = (dryrun.rv_frame_id + 1) mod 2^32 (preview uses 0)'
            $firstId = 0L
        } else { $firstId = ([long]$smoke.rv_frame_id + 1) % 4294967296L }
        Confirm-PresetStep "No extra triggers since dryrun. FirstFrameId=$firstId"
        # 33.2 ms at 64 GSa/s. One frame per single-play trigger.
        $plan = @{Waveform='multiframe'; Epochs=$Epochs; FirstFrameId=$firstId; TargetModel=$TargetModel
                  FramesPerBatch=1; MaxBatchSamples=$fullFrameSamples}
        Invoke-PresetStep awg ($plan + @{ScheduleOnly=$true})
        $capture.UseSchedule = $true
    }
    Invoke-PresetStep capture $capture start
    try {
        if ($scheduled) {
            for ($i=1; $i -le $epochCount; $i++) {
                if (!$DryRun -and !(Test-BenchBatchProgress $presetSession $firstId ($i-1) $epochCount)) {
                    throw "Invalid relay logs before batch $i"
                }
                if ($SkipAwg) { Write-Host "External AWG batch $i/$epochCount" }
                else { Invoke-PresetStep awg ($plan + @{BatchIndex=$i}) }
                Wait-PresetCapture -Batch $i
            }
            # Allow the receiver to flush the final CPI before stopping it.
            Wait-PresetCapture -CpiCount ($epochCount-1)
            if (!$DryRun -and !(Test-BenchBatchProgress $presetSession $firstId $epochCount $epochCount)) {
                throw 'Invalid final relay logs'
            }
        } else {
            Wait-PresetCapture -CpiCount $MaxCpiFrames
            if ($WithIla) { Invoke-PresetStep ila }
            if ($WithUxr) { Invoke-PresetStep uxr @{Waveform=$model; Assess=$true} }
        }
    } finally {
        Invoke-PresetStep capture @{} stop
    }
    if (!$NoEval) {
        if ($multi) {
            $md = @{RcmcRadius=$RcmcRadius}
            if ($CyclicPlayback) {
                $md += @{CyclicMode='force'; CyclicEpochStepSec=$EpochStepSec; CyclicStrategy=$CyclicStrategy}
                if ($ExpectedCycleLength) { $md.ExpectedCycleLength = $ExpectedCycleLength }
            }
            Invoke-PresetStep eval-md $md
        }
        else { Invoke-PresetStep eval-single @{Waveform=$model; RcmcRadius=$RcmcRadius} }
    }
}
