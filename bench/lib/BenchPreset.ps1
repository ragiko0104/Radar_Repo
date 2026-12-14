# Dot-sourced by run-preset. Pin init's session even if another user runs init.
function Invoke-PresetStep {
    param([string]$Name, [hashtable]$Params = @{}, [string]$Action)
    $call = @{Command=$Name; Mode=$cfg.Mode; Profile=$Profile; DryRun=$DryRun}
    $title = $Name
    if ($Action) { $call.SubCommand = $Action; $title += " $Action" }
    if ($Name -eq 'init') { $call.SessionRoot = $SessionRoot }
    else { $call.Session = $presetSession }
    if ($Name -in 'awg','dryrun','eval-single','eval-md' -or ($Name -eq 'capture' -and $Action -eq 'start')) {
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

function Invoke-BenchPreset {
    param([string]$PresetCli)
    $multi = $Preset -eq 'multiframe'
    $scheduled = $multi -and !$CyclicPlayback
    if ($scheduled) {
        if (!$Epochs) { $Epochs = '0:0.2:2.0' }
        $epochCount = @(ConvertTo-BenchEpochs $Epochs -Multi).Count
    } elseif (!$multi) { $model = $Preset.Substring(7).ToLowerInvariant() }
    $initParams = @{}
    if ($Tag) { $initParams.Tag = $Tag }
    if ($TargetIndices) { $initParams.TargetIndices = $TargetIndices }
    if ($TargetsJson) { $initParams.TargetsJson = $TargetsJson }
    $init = Invoke-PresetStep init $initParams
    if ($init -notmatch '^SESSION=(.+)$') { throw 'Missing session from init' }
    $presetSession = $Matches[1]
    Write-Host $init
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
        $capture += @{NoIsarRender=[bool]$NoIsarRender; SavePng=[bool]$SavePng
                      ViewerPhaseComp=$ViewerPhaseComp; ComputeBackend=$ComputeBackend}
        if (!$scheduled) { $capture.MaxCpiFrames = $MaxCpiFrames }
    }
    if ($CyclicPlayback) {
        Confirm-PresetStep "AWG is playing the multiframe echo in a loop, epoch step $EpochStepSec s"
        $capture += @{CyclicPlayback=$true; EpochStepSec=$EpochStepSec}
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
