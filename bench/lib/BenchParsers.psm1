Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'

function ConvertTo-BenchNumbers {
    param([string]$Text,[string]$Label,[switch]$Range)
    $culture = [cultureinfo]::InvariantCulture
    $isRange = $Range -and $Text.Contains(':')
    $sep = if ($isRange) { ':' } else { ',' }
    $values = foreach ($token in $Text.Split($sep)) {
        $number = 0D
        if (![decimal]::TryParse($token,[Globalization.NumberStyles]::Float,$culture,[ref]$number)) {
            throw "Invalid $Label value: $token"
        }
        $number
    }
    if (!$isRange) { return [double[]]$values }
    if (@($values).Count -ne 3 -or $values[1] -le 0 -or $values[0] -gt $values[2]) {
        throw "Invalid $Label range, use start:positiveStep:stop"
    }
    # Decimal arithmetic keeps decimal endpoints such as 0:0.1:0.3 inclusive.
    $steps = [decimal]::Floor(($values[2]-$values[0])/$values[1])
    if ($steps -ge 100000) { throw "$Label range too large" }
    for ($i=0; $i -le $steps; $i++) { [double]($values[0]+$i*$values[1]) }
}

function ConvertTo-BenchEpochs {
    param([string]$Text, [switch]$Multi)
    $values = @(ConvertTo-BenchNumbers $Text Epochs -Range)
    if ($Multi -and $values.Count -lt 2) { throw 'Epochs needs at least two times' }
    for ($i=1; $i -lt $values.Count; $i++) {
        if ($values[$i] -le $values[$i-1]) { throw 'Epochs must increase strictly' }
    }
    $values
}

function ConvertTo-BenchIds {
    param([string]$Text,[string]$Label)
    $seen = @{}
    foreach ($token in $Text.Split(',')) {
        if ($token -notmatch '^\s*([0-9]{1,10})(?:\.\.([0-9]{1,10}))?\s*$') { throw "Invalid $Label" }
        $first = [long]$Matches[1]
        $last = if ($Matches[2]) { [long]$Matches[2] } else { $first }
        if ($last -gt 4294967295L -or $last -lt $first -or $last-$first -ge 100000) { throw "Invalid $Label range" }
        for ($id=$first; $id -le $last; $id++) {
            if ($seen.ContainsKey($id)) { throw "Duplicate $Label value $id" }
            $seen[$id] = $true
            $id
        }
    }
}

function Get-BenchVioSummary {
    param([string]$Log)
    $fields = Get-LogFields $Log
    $items = foreach ($name in 'enabled','host_mode','delay_us','rcmc_radius','effective_radius','ready',
        'link','configured','udp_link_up','udp_configured','udp_cfg_fault','ARP_peer_ready','local_ip','peer_ip') {
        if ($fields.ContainsKey($name)) { "$name=$($fields[$name])" }
    }
    "read-only VIO $($items -join ' ')"
}

function Test-BenchBootLog {
    param([ValidateSet('count','hrrp')][string]$Target, [string]$XsctLog,
          [string]$UartLog, [int]$ExitCode, [switch]$SkipUartCheck)
    if ($ExitCode -ne 0 -or $XsctLog -notmatch '\bCOUNT_PS_INIT_LAUNCH_PASS\b') { return $false }
    if ($SkipUartCheck) { return $true }
    if ($Target -eq 'count') {
        $dual = $UartLog -match 'LMK.*(PLL1\s*(and|/|&|\+)\s*PLL2|dual)\s+locked\b'
        $locks = $UartLog -match 'lmk' -and $UartLog -match 'pll1[_ ](locked\b|lock\s*[=:]\s*(0x)?0*1\b)' -and
                 $UartLog -match 'pll2[_ ](locked\b|lock\s*[=:]\s*(0x)?0*1\b)'
        return ($dual -or $locks) -and $UartLog -match 'Successfully ran MTS Example'
    }
    if ($UartLog -notmatch '\bPL_UDP_INIT_READY\b' -or $UartLog -match 'ERROR expected TileState') { return $false }
    $tiles = 0
    foreach ($id in 0,1) {
        $states = [regex]::Matches($UartLog, "(?i)ADC$id\b.*?TileState=(0x\w+)")
        if ($states.Count) { $tiles++ }
        if ($states.Count -and $states[$states.Count-1].Groups[1].Value -ne '0x0F') { return $false }
    }
    return $tiles -ne 1 -and $UartLog -match '\bTileState=0x0F\b'
}

function Get-LogFields {
    param([string]$Text)
    $values = @{}
    foreach ($m in [regex]::Matches($Text,'\b(\w+)\s*=\s*([^\s,;]+)')) {
        $values[$m.Groups[1].Value] = $m.Groups[2].Value
    }
    $values
}

function Test-NetworkReadback {
    param($Fields, $Board, $HostIp, [switch]$RequireLinkFlags)
    foreach ($name in 'link','configured','ARP_peer_ready') {
        if (($RequireLinkFlags -or $Fields.ContainsKey($name)) -and $Fields[$name] -ne '1') { return $false }
    }
    if ($Fields.ContainsKey('cfg_fault') -and $Fields.cfg_fault -ne '0') { return $false }
    return $Fields['local_ip'] -eq $Board.Ip -and $Fields['peer_ip'] -eq $HostIp -and
           $Fields['local_port'] -eq $Board.Port -and $Fields['peer_port'] -eq $Board.HostPort -and
           $Fields['board_id'] -eq $Board.BoardId -and (!$Fields.ContainsKey('MAC') -or $Fields.MAC -eq $Board.Mac)
}

function Test-BenchCountArmLog {
    param([string]$Log, [hashtable]$Profile)
    $f = Get-LogFields $Log
    return (Test-NetworkReadback $f $Profile.Count $Profile.HostIp) -and
        $f['udp_link_up'] -eq '1' -and $f['udp_configured'] -eq '1' -and
        $f['udp_cfg_fault'] -eq '0' -and $f['ARP_peer_ready'] -eq '1'
}

function Test-BenchHrrpArmLog {
    param([string]$Log, [hashtable]$Profile, [ValidateSet('A','B')][string]$Mode = 'A',
          [int]$DelayUs = $Profile.DelayUs, [int]$RcmcRadius = $Profile.Modes[$Mode].DefaultRcmcRadius,
          [string]$Image, [bool]$PassRcmcRadius = $Profile.Modes[$Mode].PassRcmcRadius)
    if ($Image) {
        $defaults = if ($Profile['Images']) { $Profile.Images[$Image] }
        if (!$PSBoundParameters.ContainsKey('PassRcmcRadius')) {
            $PassRcmcRadius = if ($defaults) { $defaults.PassRcmcRadius } else { $Image -ne 'dly_d3' }
        }
        if (!$PSBoundParameters.ContainsKey('DelayUs')) {
            if ($defaults) { $DelayUs = $defaults.DefaultDelayUs } elseif ($Image -eq '6us_d1') { $DelayUs = 0 }
        }
        if (!$PSBoundParameters.ContainsKey('RcmcRadius')) {
            if ($defaults) { $RcmcRadius = $defaults.DefaultRcmcRadius }
            elseif ($Image -eq '6us_d1') { $RcmcRadius = 80 }
        }
    }
    $f = Get-LogFields $Log
    $ready = ($f['DDR'] -eq '3' -and !$f.ContainsKey('ready')) -or ($f['ready'] -eq '3' -and
              (!$f.ContainsKey('DDR') -or $f['DDR'] -match '^(3|0x[0-9a-f]+)$'))
    return $ready -and (Test-NetworkReadback $f $Profile.Hrrp $Profile.HostIp -RequireLinkFlags) -and
        $f['host_mode'] -eq '1' -and $f['delay_us'] -eq $DelayUs -and
        ($f['enabled'] -eq '1' -or ($DelayUs -eq 0 -and $f['enabled'] -eq '0')) -and
        ((!$PassRcmcRadius -and $Image -ne '6us_d1') -or
            ($f['rcmc_radius'] -eq $RcmcRadius -and $f['effective_radius'] -eq $RcmcRadius))
}

function ConvertFrom-BenchFftScale {
    param([Parameter(Mandatory)][int]$Value, [Parameter(Mandatory)][ValidateSet(32768,4096,2048)][int]$Points)
    # Same low-group-first order as fpga.compare.decode_scale_schedule.
    $groups = if ($Points -eq 32768) { 8 } else { 6 }
    $limit = (1 -shl (2 * $groups)) - 1
    if ($Value -lt 0 -or $Value -gt $limit) { throw "FFT scale for $Points points must be in range 0..$limit" }
    $hex = if ($groups -eq 8) { '0x{0:x4}' -f $Value } else { '0x{0:x3}' -f $Value }
    $total = 0
    $stages = for ($i=0; $i -lt $groups; $i++) {
        $shift = ($Value -shr (2 * $i)) -band 3
        $total += $shift
        $shift
    }
    [pscustomobject]@{Value=$Value; Hex=$hex; Stages=$stages; TotalShift=$total
        MaxTotalShift=[int][math]::Log($Points,2); Points=$Points}
}

function Resolve-BenchFftScaleInput {
    param([string]$InputText, [int]$CurrentValue, [ValidateSet(32768,4096,2048)][int]$Points)
    $token = $InputText.Trim()
    if ($token -match '^[+-][1-9][0-9]*$') {
        if (!$PSBoundParameters.ContainsKey('CurrentValue')) { throw "Relative FFT step $token requires CurrentValue" }
        $current = ConvertFrom-BenchFftScale $CurrentValue $Points
        $step = 0
        if (![int]::TryParse($token,[ref]$step) -or $current.TotalShift + $step -notin (0..$current.MaxTotalShift)) {
            throw "FFT step $token exceeds total shift range 0..$($current.MaxTotalShift) (current $($current.TotalShift))"
        }
        # Add at the input first. On a decrease preserve input headroom as long as possible.
        $value = $CurrentValue
        $last = $current.Stages.Count - 1
        for ($i=0; $i -le $last -and $step; $i++) {
            $stage = if ($step -gt 0) { $i } else { $last - $i }
            $max = if ($stage -eq $last -and $current.MaxTotalShift % 2) { 1 } else { 2 }
            $old = $current.Stages[$stage]
            $delta = if ($step -gt 0) { [math]::Min($step,[math]::Max(0,$max-$old)) }
                     else { [math]::Max($step,-$old) }
            $value += $delta * (1 -shl (2 * $stage))
            $step -= $delta
        }
    } elseif ($token -match '^(?:0x)?[0-9a-f]+$') {
        $base = if ($token -match '^[0-9]+$') { 10 } else { 16 }
        try { $value = [Convert]::ToInt32($token,$base) }
        catch { throw "FFT scale out of range: $token" }
    } else { throw "Invalid FFT scale '$token'. Use hex, decimal or a relative step (+1/-1)." }
    ConvertFrom-BenchFftScale $value $Points
}

function Parse-BenchFftScaleLog {
    param([string]$Log, [ValidateSet('fixg5_d2','dly_d3','6us_d1')][string]$Image)
    $f = Get-LogFields $Log
    $ok = $Log -cmatch '(?m)^\s*HRRP_FFT_SCALE_PASS\s*$'
    $scales = @{}
    foreach ($key in 'range_fft_scale','rcmc_fft_scale','rcmc_ifft_scale','effective_range_fft_scale') {
        if ($f[$key] -match '^0x[0-9a-f]{1,4}$') { $scales[$key] = [Convert]::ToInt32($f[$key],16) }
        elseif ($key -ne 'effective_range_fft_scale') { $ok = $false }
    }
    $effective = $scales['range_fft_scale']
    if ($Image -eq '6us_d1' -and $null -ne $effective) {
        $effective = $effective -band 0xfff
        if ($scales.ContainsKey('effective_range_fft_scale')) { $effective = $scales.effective_range_fft_scale }
    }
    $bits = @{}
    $perCore = $f['overflow_detected'] -match '^[01]$'
    foreach ($key in 'g4_lane0_overflow','g4_lane1_overflow','g6_fft_overflow','g6_ifft_overflow','g9_error_sticky') {
        if ($f[$key] -match '^[01]$') { $bits[$key] = [int]$f[$key] }
        else { $perCore = $false }
    }
    $detected = if ($perCore) { $f.overflow_detected -eq '1' }
    $ila = if ($Log -match 'isar_status\[48\]=([01])\b') { [int]$Matches[1] }
    [pscustomobject]@{
        Passed=$ok; Image=$Image; RangeFftScale=$scales['range_fft_scale']; EffectiveRangeFftScale=$effective
        RcmcFftScale=$scales['rcmc_fft_scale']; RcmcIfftScale=$scales['rcmc_ifft_scale']
        OverflowDetected=$detected; PerCoreAvailable=$perCore
        G4Lane0Overflow=$bits['g4_lane0_overflow']; G4Lane1Overflow=$bits['g4_lane1_overflow']
        G6FftOverflow=$bits['g6_fft_overflow']; G6IfftOverflow=$bits['g6_ifft_overflow']
        G9ErrorSticky=$bits['g9_error_sticky']; IlaStatusBit48=$ila
    }
}

function ConvertFrom-ViewerMetric {
    param([string]$Value)
    # Python emits inf for disabled phase compensation and -inf for zero-power SNR.
    switch ($Value) {
        'inf'  { [double]::PositiveInfinity }
        '-inf' { [double]::NegativeInfinity }
        'nan'  { [double]::NaN }
        default { [double]$Value }
    }
}

function Parse-BenchViewerIsarSummary {
    param([string]$Log)
    $last = $null
    $rows = [ordered]@{}
    $cpi = $null
    foreach ($line in $Log -split '\r?\n') {
        if ($line -notmatch '^\s*ISAR(_TIMING)?\s+cpi=(\d+)\b') { continue }
        $timing = [bool]$Matches[1]
        if ($cpi -ne $Matches[2]) { $rows.Clear(); $cpi = $Matches[2] }
        $f = Get-LogFields $line
        if ($timing) {
            if ($rows.Count -and $f['targets'] -eq "$($rows.Count)" -and $f['backend'] -and
                $f['compute_ms'] -and $f['plot_ms']) {
                $last = [pscustomobject]@{Cpi=[long]$cpi; Backend=$f.backend; ComputeMs=[double]$f.compute_ms
                    Targets=@($rows.Values)}
            }
            $rows.Clear()
        } elseif ($f['target'] -match '^\d+$' -and $f['phase_valid'] -match '^[01]$' -and
            $f['peak_power'] -and $f['snr_db'] -and $f['entropy'] -and $f['dominant_bin'] -and $f['min_norm_var']) {
            $rows[$f.target] = [pscustomobject][ordered]@{
                Target=[int]$f.target; PeakPower=ConvertFrom-ViewerMetric $f.peak_power
                SnrDb=ConvertFrom-ViewerMetric $f.snr_db; Entropy=ConvertFrom-ViewerMetric $f.entropy
                DominantBin=[int]$f.dominant_bin; MinNormVar=ConvertFrom-ViewerMetric $f.min_norm_var
                PhaseValid=[int]$f.phase_valid
            }
        }
    }
    $last
}

# RV logs use frame_id. The relay writes rv_frame_id and LO outcomes to the manifest.
function Read-FrameLog {
    param([string]$Path, [switch]$Smoke, [long]$FirstId = -1, [int]$EpochCount, [switch]$Manifest)
    $result = @{rows=0; last=$null; errors=0; bad=0; sent=0}
    if ([IO.File]::Exists($Path)) {
        $reader = [IO.StreamReader]::new([IO.File]::Open($Path,'Open','Read','ReadWrite'),[Text.Encoding]::UTF8)
        try {
            while ($null -ne ($line = $reader.ReadLine())) {
                try { $row = ConvertFrom-Json -InputObject $line -ErrorAction Stop }
                catch { $result.bad++; continue }
                if ($null -eq $row) { $result.bad++; continue }
                $keys = @($row.PSObject.Properties | ForEach-Object Name)
                $id = if ($keys -contains 'rv_frame_id') { $row.rv_frame_id } elseif ($keys -contains 'frame_id') { $row.frame_id }
                if ("$id" -notmatch '^\d{1,10}$' -or [long]$id -gt 4294967295) { $result.bad++; continue }
                $result.last = $id
                $result.rows++
                if ($FirstId -ge 0) {
                    $expected = ($FirstId+$result.rows-1) % 4294967296L
                    if ([long]$id -ne $expected) { throw "rv_frame_id mismatch: expected $expected got $id" }
                    if ($Manifest) {
                        if ($keys -notcontains 'rv_frame_id' -or $keys -notcontains 'hrrp_frame_id' -or
                            $row.hrrp_frame_id -ne (($expected+1) % 4294967296L)) {
                            throw "Invalid HRRP mapping for rv_frame_id=$id"
                        }
                        $status = if ($result.rows -eq $EpochCount) { 'no_next_epoch' } else { 'sent' }
                        if ($row.status -ne $status -or ($status -eq 'sent' -and (!$row.hrrp_sent -or !$row.lo_sent))) {
                            throw "Relay failed for rv_frame_id=$id (expected $status)"
                        }
                    }
                }
                if (($keys -contains 'lo_error' -and $row.lo_error) -or
                    ($keys -contains 'status' -and $row.status -eq 'lo_error') -or
                    ($keys -contains 'lo_result' -and $row.lo_result)) { $result.errors++ }
                if (($keys -contains 'hrrp_sent' -and $row.hrrp_sent) -or
                    ($keys -contains 'lo_sent' -and $row.lo_sent)) { $result.sent++ }
                if ($Smoke -and $keys -contains 'status' -and $row.status -ne 'dry_run') { $result.bad++ }
            }
        } finally { $reader.Dispose() }
    }
    $result
}

function Test-BenchBatchProgress {
    param([string]$Session,[long]$FirstId,[int]$BatchIndex,[int]$EpochCount)
    # RV(k) feeds HRRP(k+1). The final manifest row must have no successor.
    $rv = Read-FrameLog "$Session\rv_frames.jsonl" -FirstId $FirstId
    $detail = Read-FrameLog "$Session\frame_manifest.jsonl" -FirstId $FirstId -EpochCount $EpochCount -Manifest
    foreach ($log in $rv,$detail) {
        if ($log.rows -gt $BatchIndex) { throw "Unexpected rv_frame_id advance at batch $BatchIndex" }
        if ($log.errors) { throw "LO failure at batch $BatchIndex" }
    }
    return !$rv.bad -and !$detail.bad -and $rv.rows -eq $BatchIndex -and $detail.rows -eq $BatchIndex
}

function Parse-BenchDryRunSummary {
    param([string]$Log, [string]$Session, [int]$MaxFrames = 3, [int]$ExitCode = 0)
    # The relay also prints RV_ERR_SUMMARY frames=... after its transport counters.
    $f = Get-LogFields ($Log -replace '(?m)^RV_ERR(?:_SUMMARY)?\b[^\r\n]*','')
    $rv = Read-FrameLog "$Session\rv_frames.jsonl" -Smoke
    $manifest = "$Session\frame_manifest.jsonl"
    $detail = Read-FrameLog $manifest -Smoke
    $errors = if ($f.ContainsKey('lo_errors')) { $f.lo_errors } else { $f['lo_error'] }
    $ok = $ExitCode -eq 0 -and $f['frames'] -eq "$MaxFrames" -and $rv.rows -eq $MaxFrames -and
          $f['invalid'] -eq '0' -and $f['hrrp_sent'] -eq '0' -and $f['lo_sent'] -eq '0' -and $errors -eq '0' -and
          (!$f.ContainsKey('stale') -or $f.stale -eq '0') -and (!$f.ContainsKey('skipped') -or $f.skipped -eq '0') -and
          !$rv.errors -and !$rv.bad -and !$rv.sent -and !$detail.errors -and !$detail.bad -and !$detail.sent -and
          (![IO.File]::Exists($manifest) -or ($detail.rows -eq $MaxFrames -and $detail.last -eq $rv.last))
    $reported = 0
    if (![int]::TryParse($errors,[ref]$reported)) { $ok = $false }
    [pscustomobject]@{Passed=$ok; frames=$f['frames']; invalid=$f['invalid']; hrrp_sent=$f['hrrp_sent']
        lo_sent=$f['lo_sent']; lo_error=[Math]::Max($reported,[Math]::Max($rv.errors,$detail.errors)); rv_frame_id=$rv.last}
}

function Read-CalibrationJson {
    param([string]$Path, [switch]$RequireObject)
    try {
        $json = [IO.File]::ReadAllText($Path)
        # Check the root before PowerShell can unwrap a single-element array.
        if ($RequireObject -and !$json.TrimStart().StartsWith('{')) { throw 'Expected a JSON object' }
        ConvertFrom-Json -InputObject $json
    }
    catch { throw "Cannot read calibration JSON '$Path': $($_.Exception.Message)" }
}

function Read-BenchCalibrationConfig {
    param([string]$Path)
    $file = Get-Item -LiteralPath $Path -ErrorAction SilentlyContinue
    if ($file -isnot [IO.FileInfo]) { throw "Missing CalibrationJson file: $Path" }
    $doc = Read-CalibrationJson $file.FullName -RequireObject
    $config = [pscustomobject]@{path=$file.FullName; countSession=$null; ddsSession=$null}
    foreach ($property in $doc.PSObject.Properties) {
        $field = $property.Name
        if ($field -cin 'comment','note') { continue }
        if ($field -cnotin 'countSession','ddsSession') { throw "Unknown CalibrationJson field '$field' in $Path" }
        $value = $property.Value
        if ($null -eq $value) { continue }
        if ($value -isnot [string]) { throw "Expected a session path string for $field in $Path" }
        if ($value.Trim()) { $config.$field = $value.Trim() }
    }
    if (!$config.countSession -and !$config.ddsSession) {
        throw "CalibrationJson requires at least one of countSession or ddsSession in $Path"
    }
    $config
}

function Read-CalibrationReport {
    param([string]$Session, [string]$ResultFile, [string]$Section)
    $dir = Get-Item -LiteralPath $Session -ErrorAction SilentlyContinue
    if ($dir -isnot [IO.DirectoryInfo]) { throw "Missing self-test session directory: $Session" }
    $path = Join-Path $dir.FullName $ResultFile
    if ([IO.File]::Exists($path)) {
        $result = Read-CalibrationJson $path
        if ($result -is [pscustomobject] -and $result.PSObject.Properties[$Section] -and $null -ne $result.$Section) {
            return @{source=$path; data=$result.$Section}
        }
    }
    if ($Section -eq 'rv') {
        $pattern = 'dryrun_*\rv_error_summary.json'
        $files = Get-ChildItem -LiteralPath $dir.FullName -Directory -Filter 'dryrun_*' |
            ForEach-Object { Get-Item -LiteralPath "$($_.FullName)\rv_error_summary.json" -ErrorAction SilentlyContinue } |
            Where-Object { !$_.PSIsContainer }
    } else {
        $pattern = 'lo_eval_*.json'
        $files = Get-ChildItem -LiteralPath $dir.FullName -File -Filter $pattern
    }
    $latest = $files | Sort-Object LastWriteTimeUtc,FullName -Descending | Select-Object -First 1
    if (!$latest) { throw "Missing calibration data: $path ($Section) or $Session\$pattern" }
    return @{source=$latest.FullName; data=(Read-CalibrationJson $latest.FullName)}
}

function Get-CalibrationNumber {
    param($Record, [string]$Field, [string]$Source)
    # Casting null, empty strings or booleans directly to double can yield a plausible offset.
    $message = "Expected a finite number for $Field in $Source"
    if ($null -eq $Record -or !$Record.PSObject.Properties[$Field]) { throw $message }
    $value = $Record.$Field
    if ($value -is [double] -or $value -is [decimal] -or $value -is [int] -or $value -is [long]) {
        $number = [double]$value
    } elseif ($value -is [string]) {
        $number = 0.0
        if (![double]::TryParse($value, [Globalization.NumberStyles]::Float,
            [cultureinfo]::InvariantCulture, [ref]$number)) { throw $message }
    } else { throw $message }
    if ([double]::IsNaN($number) -or [double]::IsInfinity($number)) { throw $message }
    $number
}

function Get-BenchSelfTestCalibration {
    param([string]$CountSession, [string]$DdsSession)
    $cal = [pscustomobject]@{rangeOffsetM=$null; loOffsetUs=$null; countSource=$null; ddsSource=$null; commonOffsetUs=$null}
    if ($CountSession) {
        $report = Read-CalibrationReport $CountSession 'selftest_count_result.json' 'rv'
        $cal.countSource = $report.source
        $rv = $report.data
        if ($rv -isnot [pscustomobject]) { throw "Missing RV object in $($cal.countSource)" }
        foreach ($field in 'matched_targets','matched_count') {
            if ($rv.PSObject.Properties[$field] -and (Get-CalibrationNumber $rv $field $cal.countSource) -le 0) {
                throw "$field must be positive in $($cal.countSource)"
            }
        }
        if ($rv.PSObject.Properties['suggest_range_offset_m']) {
            $cal.rangeOffsetM = Get-CalibrationNumber $rv 'suggest_range_offset_m' $cal.countSource
        } elseif ($rv.PSObject.Properties['range_err_m']) {
            $cal.rangeOffsetM = -(Get-CalibrationNumber $rv.range_err_m 'mean' $cal.countSource)
        } else {
            throw "Missing suggest_range_offset_m or range_err_m.mean in $($cal.countSource)"
        }
    }
    if ($DdsSession) {
        $report = Read-CalibrationReport $DdsSession 'selftest_dds_result.json' 'lo'
        $cal.ddsSource = $report.source
        $cal.commonOffsetUs = Get-CalibrationNumber $report.data 'commonOffsetUs' $cal.ddsSource
        # The relay already applies .3's range correction to LO. Only cancel .1's common delay here.
        $cal.loOffsetUs = -$cal.commonOffsetUs
    }
    $cal
}

function Test-CompleteCpi {
    param([IO.FileInfo]$File)
    if ($File.Length -lt 262176) { return $false }
    try {
        $stream = [IO.File]::Open($File.FullName,'Open','Read','ReadWrite')
        try {
            $reader = [IO.BinaryReader]::new($stream)
            if ($reader.ReadUInt32() -ne 0x50525248 -or $reader.ReadByte() -ne 1) { return $false }
            $n = $reader.ReadByte()
            $header = $reader.ReadUInt16()
            $stream.Position = 12
            $bytes = $reader.ReadUInt32()
            if ($n -lt 1 -or $n -gt 16 -or $bytes -ne 262144*$n -or
                $header -ne 8*[math]::Ceiling((16+12*$n)/8) -or $File.Length -ne $header+$bytes) { return $false }
            for ($i=0; $i -lt $n; $i++) {
                if ($reader.ReadUInt32() -ne $i) { return $false }
                $stream.Position += 8
            }
            while ($stream.Position -lt $header) { if ($reader.ReadByte()) { return $false } }
            return $true
        } finally { $stream.Dispose() }
    } catch [IO.IOException] { return $false }
}

function Get-BenchCaptureStats {
    param([string]$Session)
    $count = 0
    foreach ($file in Get-ChildItem -LiteralPath $Session -Filter 'cpi_*.bin' -File) {
        if (Test-CompleteCpi $file) { $count++ }
    }
    $rv = Read-FrameLog "$Session\rv_frames.jsonl"
    $manifest = Read-FrameLog "$Session\frame_manifest.jsonl"
    $latest = if ($null -ne $rv.last) { $rv.last } else { $manifest.last }
    [pscustomobject]@{complete_cpi=$count; rv_frame_id=$latest; lo_error=[Math]::Max($rv.errors,$manifest.errors)
                       invalid_rows=($rv.bad+$manifest.bad)}
}

function Get-LatencyStats {
    param([double[]]$Values)
    $stats = [ordered]@{count=0; min=$null; mean=$null; p95=$null; max=$null}
    if ($null -ne $Values -and $Values.Length -gt 0) {
        [array]::Sort($Values)
        $stats.count = $Values.Length
        $stats.min = $Values[0]
        $stats.mean = [Linq.Enumerable]::Average($Values)
        # Match statistics.quantiles(..., n=100, method="inclusive")[94] in the relay.
        $rank = 95L * ($Values.Length-1)
        $i = [int][math]::Floor($rank/100)
        $weight = $rank % 100
        $stats.p95 = $Values[$i]
        if ($weight) { $stats.p95 = ($Values[$i]*(100-$weight) + $Values[$i+1]*$weight)/100 }
        $stats.max = $Values[-1]
    }
    [pscustomobject]$stats
}

function Get-LogTimestamp {
    param($Row,[string]$Name)
    $prop = $Row.PSObject.Properties[$Name]
    if ($prop -and $null -ne $prop.Value) {
        if ("$($prop.Value)" -notmatch '^\d+$') { throw "Invalid timestamp: $Name" }
        # Keep epoch nanoseconds in Int64 until after subtraction.
        [long]$prop.Value
    }
}

function Get-BenchLatencySummary {
    param([string]$Session)
    # Do not combine smoke-test measurements with a later live capture.
    $dir = $Session
    if (![IO.File]::Exists("$Session\rv_error_summary.json") -and ![IO.File]::Exists("$Session\rv_frames.jsonl") -and
        ![IO.File]::Exists("$Session\frame_manifest.jsonl") -and ![IO.File]::Exists("$Session\hrrp_frames.jsonl")) {
        $latest = Get-ChildItem -LiteralPath $Session -Directory -Filter 'dryrun_*' |
            Where-Object { [IO.File]::Exists("$($_.FullName)\rv_error_summary.json") -or [IO.File]::Exists("$($_.FullName)\rv_frames.jsonl") } |
            Sort-Object LastWriteTimeUtc,FullName -Descending | Select-Object -First 1
        if ($latest) { $dir = $latest.FullName }
    }
    # Support the manual filenames and the CLI's timestamped ILA exports.
    $timings = @($Session,"$Session\ila") | Where-Object { [IO.Directory]::Exists($_) } |
        ForEach-Object { Get-ChildItem -LiteralPath $_ -File -Filter '*timing*' } |
        Sort-Object LastWriteTimeUtc,FullName -Descending
    $sources = [ordered]@{
        rv_error_summary = "$dir\rv_error_summary.json"
        rv_frames = "$dir\rv_frames.jsonl"
        frame_manifest = "$dir\frame_manifest.jsonl"
        hrrp_frames = "$Session\hrrp_frames.jsonl"
        ila_timing = $timings | Where-Object Name -Like 'ila*timing*.csv' | Select-Object -First 1 -ExpandProperty FullName
        count_ila_timing = $timings | Where-Object Name -Like 'count*timing*.json' | Select-Object -First 1 -ExpandProperty FullName
    }
    foreach ($key in @($sources.Keys)) {
        if (![IO.File]::Exists($sources[$key])) { $sources[$key] = $null }
    }
    if (!($sources.Values -ne $null)) { throw "No latency inputs in $Session" }

    $proc = $null
    if ($sources.rv_error_summary) {
        $summary = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($sources.rv_error_summary))
        if ($summary.PSObject.Properties['proc_latency_us']) { $proc = $summary.proc_latency_us }
    }
    $sources.proc_latency_us = $sources.rv_error_summary
    # Forced process termination can leave flushed JSONL rows but no final summary.
    $useRows = !$proc -or !$proc.count
    $samples = @{}
    foreach ($metric in 'proc','rx_to_hrrp_tx_us','rx_to_lo_tx_us','lo_tx_to_ack_us','rx_to_lo_ack_us','arrival') {
        $samples[$metric] = [Collections.Generic.List[double]]::new()
    }
    $first = $last = $null
    $arrivals = $invalid = 0
    foreach ($log in 'rv_frames','frame_manifest','hrrp_frames') {
        if (!$sources[$log] -or ($log -eq 'rv_frames' -and !$useRows)) { continue }
        foreach ($line in [IO.File]::ReadLines($sources[$log])) {
            try {
                $row = ConvertFrom-Json -InputObject $line
                if ($log -eq 'rv_frames') {
                    if ($row.PSObject.Properties['proc_latency_us'] -and $null -ne $row.proc_latency_us) {
                        $latency = [double]$row.proc_latency_us
                        if ($latency -ge 0 -and ![double]::IsInfinity($latency)) { $samples.proc.Add($latency) }
                        else { $invalid++ }
                    }
                    continue
                }
                $rx = Get-LogTimestamp $row rx_unix_ns
                if ($log -eq 'hrrp_frames') {
                    if ($null -eq $rx -or $rx -lt $last) { $invalid++; continue }
                    if ($null -eq $first) { $first = $rx }
                    else { $samples.arrival.Add(($rx-$last)/1e6) }
                    $last = $rx
                    $arrivals++
                    continue
                }
                $tx = Get-LogTimestamp $row hrrp_tx_unix_ns
                $lo = Get-LogTimestamp $row lo_tx_unix_ns
                $ack = Get-LogTimestamp $row lo_ack_unix_ns
            } catch { $invalid++; continue }
            if (($null -ne $tx -and $tx -lt $rx) -or ($null -ne $lo -and $lo -lt $rx) -or
                ($null -ne $ack -and ($ack -lt $lo -or $ack -lt $rx))) { $invalid++; continue }
            if ($null -ne $rx) {
                if ($null -ne $tx) { $samples.rx_to_hrrp_tx_us.Add(($tx-$rx)/1000) }
                if ($null -ne $lo) { $samples.rx_to_lo_tx_us.Add(($lo-$rx)/1000) }
                if ($null -ne $ack) { $samples.rx_to_lo_ack_us.Add(($ack-$rx)/1000) }
            }
            if ($null -ne $lo -and $null -ne $ack) { $samples.lo_tx_to_ack_us.Add(($ack-$lo)/1000) }
        }
    }
    if ($useRows) {
        $proc = Get-LatencyStats $samples.proc
        $sources.proc_latency_us = $sources.rv_frames
    }

    $hrrpMs = [ordered]@{}
    if ($sources.ila_timing) {
        $groups = Import-Csv -LiteralPath $sources.ila_timing -Encoding UTF8 |
            Where-Object status -eq 'ok' | Group-Object measurement
        foreach ($group in $groups) {
            $values = foreach ($row in $group.Group) {
                [double]::Parse($row.ms_at_200MHz,[cultureinfo]::InvariantCulture)
            }
            $hrrpMs[$group.Name] = Get-LatencyStats $values
        }
    }
    $countIla = if ($sources.count_ila_timing) {
        ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($sources.count_ila_timing))
    }
    $hostStats = [ordered]@{}
    $missing = @(
        if (!$proc.count) { 'proc_latency_us' }
        foreach ($metric in 'rx_to_hrrp_tx_us','rx_to_lo_tx_us','lo_tx_to_ack_us','rx_to_lo_ack_us') {
            $hostStats[$metric] = Get-LatencyStats $samples[$metric]
            if (!$hostStats[$metric].count) { "host.$metric" }
        }
        if (!$arrivals) { 'hrrp_frames' }
        if (!$hrrpMs.Count) { 'ila_timing' }
        if (!$countIla) { 'count_ila_timing' }
    )
    [pscustomobject]@{
        proc_latency_us=$proc; host=$hostStats; invalid_rows=$invalid; sources=$sources; missing=$missing
        hrrp=[ordered]@{count=$arrivals; first_rx_unix_ns=$first; last_rx_unix_ns=$last
            arrival_dt_ms=(Get-LatencyStats $samples.arrival)}
        ila=[ordered]@{hrrp_ms=$hrrpMs; count=$countIla}
    }
}

Export-ModuleMember -Function *-Bench*
