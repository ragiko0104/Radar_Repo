function Read-CacheJson {
    param([string]$Path)
    if (![IO.File]::Exists($Path)) { return }
    $share = [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete
    $file = [IO.File]::Open($Path,'Open','Read',$share)
    try {
        $reader = [IO.StreamReader]::new($file,[Text.Encoding]::UTF8)
        ConvertFrom-Json -InputObject $reader.ReadToEnd()
    } finally { $file.Dispose() }
}

function Show-CacheStatus {
    param([string]$Folder,$Job,$Proc)
    $progress = Read-CacheJson "$Folder\progress.json"
    $manifest = Read-CacheJson "$Folder\waveform_library.json"
    $state = if (!$Job) { 'unmanaged' } elseif (!$Proc) { 'exited' }
        elseif ($Job.PSObject.Properties['start_time_utc'] -and ! (Test-CacheIdentity $Job $Proc)) { 'identity_mismatch' }
        elseif ([IO.File]::Exists("$Folder\.cache.stop")) { 'stopping' } else { 'running' }
    $jobPid = if ($Job) { $Job.pid } else { '-' }
    Write-Host "awg-cache $Folder process=$state PID=$jobPid"
    if ($manifest) {
        Write-Host "model=$($manifest.targetModel) motion=$($manifest.bodyRotationMode) targets=$(@($manifest.targets).Count) epochs=$(@($manifest.frameEpochsSec).Count)"
        if ($manifest.PSObject.Properties['storageFormat']) { Write-Host "storageFormat=$($manifest.storageFormat)" }
    } elseif ($Job -and $Job.PSObject.Properties['config']) {
        Write-Host "model=$($Job.config.targetModel) motion=$($Job.config.bodyRotationMode) targets=$($Job.targetCount) epochs=$(@($Job.config.frameEpochsSec).Count)"
    }
    if ($progress) {
        $eta = if ($null -eq $progress.etaSec -or $progress.etaSec -is [array]) { 'pending' } else { '{0:N1}s' -f $progress.etaSec }
        Write-Host ('state={0} completed={1}/{2} frame={3} epoch={4}s chunk {5}/{6} overall={7:F2}% ETA={8}' -f
            $progress.state,$progress.completedFrames,$progress.totalFrames,$progress.currentFrameIndex,
            $progress.currentEpochSec,$progress.currentChunk,$progress.totalChunks,$progress.overallPct,$eta)
        if ($progress.PSObject.Properties['message']) { Write-Host $progress.message }
    } else { Write-Host 'Waiting for progress.json' }
    $bytes = 0L
    if ([IO.Directory]::Exists($Folder)) {
        foreach ($pattern in 'frame_*.bin*','frame_*.cbin*') {
            foreach ($file in Get-ChildItem -LiteralPath $Folder -File -Filter $pattern) { $bytes += $file.Length }
        }
    }
    Write-Host "waveform bytes=$bytes"
}

function Test-CacheIdentity {
    param($Job,$Proc)
    $start = [DateTimeOffset]::Parse($Job.start_time_utc,[cultureinfo]::InvariantCulture).UtcDateTime
    $Proc.Id -eq $Job.pid -and $Proc.StartTime.ToUniversalTime() -eq $start -and $Proc.Path -eq $Job.executable
}

function Start-CacheBuild {
    param([string]$Folder,[string]$JobPath,$BuildOptions = @{})
    $profileData = Import-BenchProfile $Profile
    $motion = @('spin','coneSpin','swingSpin','coneSwingSpin','perTarget') -eq $MicroMotionMode
    $times = if ($Epochs) { ConvertTo-BenchEpochs $Epochs } else { ConvertTo-BenchEpochs '0:0.2:2' }
    if (@($times)[0] -lt 0) { throw 'Epochs must be nonnegative' }
    $config = @{libraryDir=$Folder; targetModel=$TargetModel.ToLowerInvariant(); bodyRotationMode=$motion[0]; frameEpochsSec=@($times)}
    $fields = @{SpinHz='spinFrequencyHz'; PrecessionHz='precessionFrequencyHz'; PrecessionAngleDeg='precessionHalfAngleDeg'
                SwingHz='swingFrequencyHz'; SwingMinDeg='swingAngleMinDeg'; SwingMaxDeg='swingAngleMaxDeg'}
    foreach ($name in $fields.Keys) {
        if (!$BuildOptions.ContainsKey($name)) { continue }
        $value = $BuildOptions[$name]
        if ([double]::IsNaN($value) -or [double]::IsInfinity($value)) { throw "$name must be finite" }
        if ($name -in 'SpinHz','PrecessionAngleDeg' -and $value -lt 0) { throw "$name must be nonnegative" }
        if ($name -in 'PrecessionHz','SwingHz' -and $value -le 0) { throw "$name must be positive" }
        $config[$fields[$name]] = $value
    }
    # Match rv_isar_default_config for one-sided overrides without serializing omitted values.
    $minimum = if ($BuildOptions.ContainsKey('SwingMinDeg')) { $BuildOptions['SwingMinDeg'] } else { -5 }
    $maximum = if ($BuildOptions.ContainsKey('SwingMaxDeg')) { $BuildOptions['SwingMaxDeg'] } else { 5 }
    if ($maximum -lt $minimum) { throw 'SwingMaxDeg must be >= SwingMinDeg' }
    if ($BuildOptions['CompactZeroRuns']) { $config.compactZeroRuns = $true }
    $truth = Resolve-BenchTargetsConfig -TargetsJson $TargetsJson -TargetIndices $TargetIndices
    if ($TargetsJson) { $config.targetsJson = Get-BenchPath $TargetsJson }
    if ($TargetIndices) { $config.targetIndices = @(ConvertTo-BenchIds $TargetIndices TargetIndices) }
    if ($MaxThreads) { $config.maxThreads = $MaxThreads }
    elseif (!$Foreground) { $config.maxThreads = [Math]::Max(1,[int][Math]::Floor([Environment]::ProcessorCount / 2)) }
    $argsList = @('-wait') + (Get-BenchMatlabArguments $profileData $Folder bench_awg_cache_build $config -DryRun:$DryRun)
    $base = "$Folder\logs\cache_build_$(Get-Date -Format yyyyMMdd_HHmmssfff)"
    $launch = @{
        FilePath=$profileData.Matlab; ArgumentList=(Join-BenchArguments $argsList); WorkingDirectory=$Folder
        PassThru=$true; WindowStyle='Hidden'; RedirectStandardOutput="$base.stdout.log"; RedirectStandardError="$base.stderr.log"
    }
    $modeLabel = if ($Foreground) { 'Foreground' } else { 'Background BelowNormal' }
    Write-Host "awg-cache start $modeLabel $($launch.FilePath) $($launch.ArgumentList)"
    Write-Host "job=$JobPath stdout=$base.stdout.log stderr=$base.stderr.log"
    if ($DryRun) { return }
    if (![IO.File]::Exists($profileData.Matlab)) { throw "MATLAB not found: $($profileData.Matlab)" }
    $startLock = [IO.File]::Open("$Folder\.cache.start.lock",'OpenOrCreate','ReadWrite','None')
    try {
        $prior = Read-CacheJson $JobPath
        if ($prior -and (Get-Process -Id $prior.pid -ErrorAction SilentlyContinue)) { throw "Already running: PID $($prior.pid)" }
        if ([IO.File]::Exists("$Folder\.cache.stop")) { Remove-Item -LiteralPath "$Folder\.cache.stop" }
        $proc = if ($Foreground) { Start-Process @launch } else { Start-BenchCacheProcess $launch }
        try {
            # Windows PowerShell 5.1 needs the handle cached before exit to read ExitCode.
            if ($Foreground) { $null = $proc.Handle }
            $record = @{pid=$proc.Id; start_time_utc=$proc.StartTime.ToUniversalTime().ToString('o'); executable=$proc.Path
                config=$config; targetCount=$truth.targets.Count; foreground=[bool]$Foreground
                stdout_log=$launch.RedirectStandardOutput; stderr_log=$launch.RedirectStandardError}
            Write-BenchText "$JobPath.tmp" (ConvertTo-Json -InputObject $record -Depth 6)
            if ([IO.File]::Exists($JobPath)) { [IO.File]::Replace("$JobPath.tmp",$JobPath,[Management.Automation.Language.NullString]::Value) }
            else { [IO.File]::Move("$JobPath.tmp",$JobPath) }
        } catch {
            Write-BenchText "$Folder\.cache.stop" 'stop'
            throw
        }
    } finally { $startLock.Dispose() }
    Write-Host "PID=$($proc.Id) LibraryDir=$Folder"
    Write-Host ".\bench\exp.ps1 awg-cache status -LibraryDir `"$Folder`""
    if ($Foreground) {
        $proc.WaitForExit()
        $exitCode = $proc.ExitCode
        Get-Content -LiteralPath $launch.RedirectStandardOutput -Tail 30
        if ($null -eq $exitCode) { throw "Cache build exit code unavailable. See $base.stderr.log" }
        if ($exitCode -ne 0 -or !(Select-String -LiteralPath $launch.RedirectStandardOutput -Pattern '^AWG_CACHE_DONE ' -Quiet)) {
            throw "Cache build did not complete. See $base.stderr.log"
        }
    }
}

function Invoke-AwgCache {
    param($BuildOptions = @{})
    $folder = Get-BenchPath $LibraryDir
    Assert-BenchArchiveSafe $folder
    $jobPath = "$folder\cache_job.json"
    $job = Read-CacheJson $jobPath
    $proc = if ($job) { Get-Process -Id $job.pid -ErrorAction SilentlyContinue }
    if ($DryRun) { Write-Host "DryRun awg-cache $SubCommand -LibraryDir $folder cache_job.json" }
    switch ($SubCommand) {
        start {
            if ($proc) { throw "Already running: PID $($proc.Id)" }
            Start-CacheBuild $folder $jobPath $BuildOptions
        }
        status { Show-CacheStatus $folder $job $proc }
        logs {
            if ($DryRun) { Write-Host "Stream=$Stream Tail=$Tail Follow=$Follow"; return }
            if (!$job) { throw "Missing $jobPath" }
            $log = if ($Stream -eq 'stderr') { $job.stderr_log } else { $job.stdout_log }
            Write-Host $log
            Get-Content -LiteralPath $log -Tail $Tail -Wait:$Follow
        }
        stop {
            if ($proc -and !$DryRun) {
                if (!(Test-CacheIdentity $job $proc) -or $proc.Id -eq $PID) { throw 'PID/StartTime mismatch, refusing stop' }
                Write-BenchText "$folder\.cache.stop" 'stop'
                if (!$proc.WaitForExit(30000)) { Write-Host 'Stop pending at chunk boundary; check status before restarting.' }
                else { Write-Host "Stopped MATLAB PID $($proc.Id)" }
            } elseif (!$proc) { Write-Host 'No running cache job.' }
            Write-Host 'Preserved .bin, .bin.part, .cbin, .cbin.part, .runs.json and .state.json. Repeat the same awg-cache start command to resume.'
        }
    }
}
