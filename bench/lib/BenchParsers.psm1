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
          [int]$DelayUs = $Profile.DelayUs, [int]$RcmcRadius = $Profile.Modes[$Mode].DefaultRcmcRadius)
    $f = Get-LogFields $Log
    $ready = ($f['DDR'] -eq '3' -and !$f.ContainsKey('ready')) -or ($f['ready'] -eq '3' -and
              (!$f.ContainsKey('DDR') -or $f['DDR'] -match '^(3|0x[0-9a-f]+)$'))
    return $ready -and (Test-NetworkReadback $f $Profile.Hrrp $Profile.HostIp -RequireLinkFlags) -and
        $f['host_mode'] -eq '1' -and $f['delay_us'] -eq $DelayUs -and $f['enabled'] -eq '1' -and
        (!$Profile.Modes[$Mode].PassRcmcRadius -or
            ($f['rcmc_radius'] -eq $RcmcRadius -and $f['effective_radius'] -eq $RcmcRadius))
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

Export-ModuleMember -Function *-Bench*
