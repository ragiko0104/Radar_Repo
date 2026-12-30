# exp.ps1 replay. Keep the a4_r2 acquisition, CRC and VIO contract unchanged.
function Invoke-ReplayMatlab {
    param([hashtable]$Config, [string]$Folder)
    if (!$DryRun) {
        Assert-BenchArchiveSafe $Folder
        [void][IO.Directory]::CreateDirectory("$Folder\logs")
    }
    $Config.sessionDir = $Folder
    $argv = @('-wait') + @(Get-BenchMatlabArguments $p $Folder bench_replay $Config -DryRun:$DryRun)
    $name = $Config.action
    $out = Invoke-Tool $p.Matlab $argv "$Folder\logs\replay_$($name)_$stamp.log"
    if (!$DryRun -and $out -notmatch "(?m)^REPLAY_OK $name\s*$") { throw "Missing REPLAY_OK $name" }
}

function Invoke-ReplayLo {
    $init = & $cli init -Mode A -Tag replay_lo -SessionRoot $SessionRoot -Profile $Profile -DryRun:$DryRun
    if ($init -notmatch '^SESSION=(.+)$') { throw 'Cannot create LO session' }
    $dir = $Matches[1]
    Write-Host "REPLAY_LO=$dir"
    $call = @{Profile=$Profile; Session=$dir; Mode='A'; DryRun=$DryRun}
    & $cli preflight -Preset selftest_dds @call
    Write-Host 'Confirm .1 SD boot, AWG stopped, B12 connected, attenuated LO to UXR CH2, AUX negative.'
    if (!$DryRun -and (Read-Host 'Enter YES after wiring and output checks') -cne 'YES') { throw 'LO cancelled' }
    $result = @{preset='selftest_dds';session=$dir;passed=$false;mode='A';modelFile=$ModelFile}
    try {
        & $cli dds -ModelFile $ModelFile @call
        & $cli dds-push @call
        Invoke-ReplayMatlab @{action='markers';ipAddress=$p.AwgIp} $dir
        & $cli lo-eval -Channel 2 -SampleRateGSa 40 -CaptureDurationMs 1 -TimebaseDelayMs 1.2 -PushedTableJson "$dir\lo_pushed_table.json" @call
        if (!$DryRun) {
            $reports = [IO.Directory]::GetFiles($dir,'lo_eval_*.json')
            if ($reports.Length -ne 1) { throw 'Expected exactly one LO report' }
            $lo = Get-Content -Raw -Encoding UTF8 -LiteralPath $reports[0] | ConvertFrom-Json
            $result.lo = $lo
            if ($lo.passed -ne $true -or $lo.matchedCount -ne 10 -or $lo.expectedCount -ne 10 -or
                $lo.missingCount -or $lo.extraCount -or $null -eq $lo.commonOffsetUs) { throw 'LO match incomplete' }
        }
    } finally {
        Invoke-ReplayMatlab $stopArgs $dir
        if (!$DryRun) { Write-BenchText "$dir\selftest_dds_result.json" ($result | ConvertTo-Json -Depth 18) }
    }
    if (!$DryRun) {
        $result.passed = $true
        Write-BenchText "$dir\selftest_dds_result.json" ($result | ConvertTo-Json -Depth 18)
        Write-Host "LO match PASS commonOffsetUs=$($lo.commonOffsetUs)"
    }
    Write-Output "REPLAY_LO=$dir"
}

function Invoke-ReplayExperiment {
    param($Options, $cli)
    $captureKeys = 'CpiCount LeadUs RawRoot Sid ColdBoot BootSettleSec UartWatchSec LaserConfirmed'
    $allowed = @{check='';prepare='LibraryDir EchoCache';simulate='LibraryDir ReplayFocus PhaseMinPowerDb';lo='';stop=''
        calibrate="$captureKeys DdsSelfTestSession"
        run="$captureKeys CalibrationJson LibraryDir NoEval ReplayFocus PhaseMinPowerDb"
        eval='Session ReplayFocus PhaseMinPowerDb'}
    if (!$allowed.ContainsKey($SubCommand)) { throw 'Use exp.ps1 help replay' }
    $keys = ('Command SubCommand SessionRoot Profile ModelFile TxMatlab DryRun Verbose Debug ErrorAction ' + $allowed[$SubCommand]) -split ' '
    foreach ($key in $Options.Keys) { if ($key -notin $keys) { throw "Invalid -$key for replay $SubCommand" } }
    if (!($PhaseMinPowerDb -le 0) -or [double]::IsInfinity($PhaseMinPowerDb)) { throw 'PhaseMinPowerDb must be finite and <= 0' }
    if ($Options.ContainsKey('PhaseMinPowerDb') -and $ReplayFocus -ne 'Legacy') {
        throw 'The point threshold requires -ReplayFocus Legacy. Robust uses the full target window.'
    }
    $focus = $ReplayFocus.ToLowerInvariant()
    if ($SubCommand -in 'run','eval','simulate') { Write-Host "REPLAY_FOCUS=$focus" }
    $p = Import-BenchProfile $Profile
    $deployed = "$($p.RvRoot)\bench\profiles\amd495_default.psd1"
    if (!$Options.ContainsKey('Profile') -and [IO.File]::Exists($deployed)) {
        $Profile = $deployed
        $p = Import-BenchProfile $Profile
    }
    Set-RawMatlabRuntime $p
    if (!$SessionRoot) { $SessionRoot = "$($p.RvRoot)\results\replay" }
    $SessionRoot = Get-BenchPath $SessionRoot
    $stamp = (Get-Date -Format yyyyMMdd_HHmmssfff) + '_' + [guid]::NewGuid().ToString('N').Substring(0,8)
    $folder = "$SessionRoot\replay_$($SubCommand)_$stamp"
    if (!$TxMatlab) {
        $TxMatlab = "$($p.DdsRoot)\MATLAB"
        $bundle = [IO.Path]::GetFullPath("$PSScriptRoot\..\raw\tx")
        if ([IO.File]::Exists("$bundle\+multilfm\runSingleLfm.m")) { $TxMatlab = $bundle }
    }
    if (!$ModelFile) { $ModelFile = "$($p.DdsRoot)\build\compress_20261207_232359\chassis18_H.mat" }
    $TxMatlab = Get-BenchPath $TxMatlab
    $ModelFile = Get-BenchPath $ModelFile
    $stopArgs = @{action='stop';txMatlab=$TxMatlab;ipAddress=$p.AwgIp;hostIp=$p.HostIp;ddsIp=$p.Dds.Ip}
    Write-Host "REPLAY_PROFILE=$Profile AWG=$($p.AwgIp) UXR=$($p.UxrIp) TX=$TxMatlab"
    if ($SubCommand -in 'prepare','simulate','run') {
        if (!$LibraryDir) { throw 'Set -LibraryDir to the replay library path' }
        $LibraryDir = Get-BenchPath $LibraryDir
    }
    switch ($SubCommand) {
        check {
            Invoke-ReplayMatlab @{action='check';txMatlab=$TxMatlab;modelFile=$ModelFile} $folder
            return
        }
        prepare {
            if (!$EchoCache) { $EchoCache = 'M:\MatlabProj\lms\scope_isar_20261224\cache' }
            if (!$DryRun -and (Test-Path -LiteralPath $LibraryDir)) { throw 'Choose a new -LibraryDir' }
            Invoke-ReplayMatlab @{action='prepare';echoCache=(Get-BenchPath $EchoCache)} $LibraryDir
            return
        }
        simulate {
            Invoke-ReplayMatlab @{action='simulate';txMatlab=$TxMatlab;modelFile=$ModelFile;libraryDir=$LibraryDir;focus=$focus;phaseMinPowerDb=$PhaseMinPowerDb} $folder
            Write-Output "REPLAY_SIMULATION=$folder\offline"
            return
        }
        lo { Invoke-ReplayLo; return }
        stop { Invoke-ReplayMatlab $stopArgs $folder; return }
        eval {
            if (!$Session) { throw 'Missing -Session' }
            $dir = Get-BenchPath $Session
            & $cli raw verify -Session $dir -Profile $Profile -DryRun:$DryRun
            Invoke-ReplayMatlab @{action='eval';focus=$focus;phaseMinPowerDb=$PhaseMinPowerDb} $dir
            return
        }
    }
    $kind = $SubCommand
    if (!$CpiCount) { $CpiCount = if ($kind -eq 'calibrate') { 2 } else { 18 } }
    if ($kind -eq 'run' -and $CpiCount -lt 18) { throw 'Need 18 CPIs for 20 corner + 520 UAV + 36 pilots' }
    $replay = @{kind=$kind;maxSamples=$p.AwgMaxBatchSamplesMark;cpiCount=$CpiCount;leadUs=$LeadUs}
    if ($kind -eq 'calibrate') {
        if (!$DdsSelfTestSession) { throw 'Missing -DdsSelfTestSession from replay lo' }
        $replay.report = Get-BenchPath "$DdsSelfTestSession\selftest_dds_result.json"
    } else {
        if (!$CalibrationJson) { throw 'Missing -CalibrationJson from replay calibrate' }
        $replay.report = Get-BenchPath $CalibrationJson
        $replay.libraryDir = $LibraryDir
        Assert-RawFiles @("$LibraryDir\envelopes.mat","$LibraryDir\replay.json")
    }
    Assert-RawFiles @($replay.report,"$TxMatlab\+multilfm\compileSingleLfm18.m")
    if (!$DryRun) {
        $report = Get-Content -LiteralPath $replay.report -Encoding UTF8 -Raw | ConvertFrom-Json
        if ($report.passed -isnot [bool] -or !$report.passed) { throw 'Calibration did not pass' }
        if (!$LaserConfirmed) { throw 'Restore mixer wiring. Check laser, manual bias, attenuation and AWG stopped, then add -LaserConfirmed.' }
        if ($kind -eq 'run' -and $report.leadUs -ne $LeadUs) { throw 'Use the same LeadUs as the pilot calibration' }
    }
    Write-Host 'Manual laser/bias confirmation required. CH1 to mixer RF, .1 LO restored, CH4/C14 and CH3+/B12.'
    $replay.laserConfirmed = [bool]$LaserConfirmed
    $SubCommand = 'run'
    $path = Invoke-RawExperiment @{CpiCount=$CpiCount;LeadUs=$LeadUs} $replay
    if ($path -isnot [string]) { throw 'Missing replay acquisition directory' }
    Write-Output "REPLAY_SESSION=$path"
    if (!$NoEval) { Invoke-ReplayMatlab @{action='eval';focus=$focus;phaseMinPowerDb=$PhaseMinPowerDb} $path }
}
