Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$utf8 = [System.Text.UTF8Encoding]::new($false)
Import-Module "$PSScriptRoot\BenchParsers.psm1" -DisableNameChecking

function Write-BenchText {
    param([string]$Path, [string]$Text)
    [IO.File]::WriteAllText($Path, $Text, $utf8)
}

function Get-BenchPath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { throw 'Empty path' }
    # File-system paths also work on a development host without drive M:.
    if (![IO.Path]::IsPathRooted($Path)) { $Path = [IO.Path]::Combine($PWD.Path, $Path) }
    [IO.Path]::GetFullPath($Path).TrimEnd('\')
}

function Assert-BenchComSafe {
    param([string]$Com, [ValidateSet('bias','uart')][string]$Purpose = 'bias')
    if ($Com -match 'COM0*23') { throw 'COM23 is manual only. Access forbidden.' }
    if (($Purpose -eq 'bias' -and $Com -ne 'COM13') -or
        ($Purpose -eq 'uart' -and $Com -notin @('COM11','COM21'))) {
        throw "Unsafe $Purpose port: $Com"
    }
}

function Import-BenchProfile {
    param([string]$Path = "$PSScriptRoot\..\profiles\amd495_default.psd1")
    $p = Import-PowerShellDataFile -LiteralPath $Path
    Assert-BenchComSafe $p.BiasCom
    if ($p.ForbiddenBiasCom -ne 'COM23' -or $p.BiasBaud -ne 9600 -or $p.UartBaud -ne 115200) {
        throw 'Invalid fixed COM mapping'
    }
    # Only these two physical cables are allowed. No wildcard from a profile.
    foreach ($name in 'Count','Hrrp') {
        $b = $p[$name]
        Assert-BenchComSafe $b.Uart uart
        $binding = "$($b.BoardId)/$($b.Ip)/$($b.JtagSn)/$($b.Uart)"
        $expected = @{Count='3/192.168.10.3/47DRCOUNT001/COM11'; Hrrp='2/192.168.10.2/47DRHRRP0002/COM21'}
        if ($binding -cne $expected[$name]) { throw "Unsafe JTAG mapping: $binding" }
    }
    if ($p.Dds.BoardId -ne 1 -or $p.Dds.Ip -ne '192.168.10.1' -or $p.Dds.ContainsKey('JtagSn')) {
        throw 'DDS .1 is loaded separately. No .1 JTAG binding on AMD495.'
    }
    $p
}

function Resolve-BenchImageConfig {
    param([hashtable]$Profile, [ValidateSet('fixg5_d2','dly_d3','6us_d1')][string]$Image,
          [hashtable]$ModeDefaults = @{})
    $images = $Profile['Images']
    if (!$images) {
        # Older profiles use the bundled image definitions, but keep their own FPGA root.
        $images = (Import-PowerShellDataFile -LiteralPath "$PSScriptRoot\..\profiles\amd495_default.psd1").Images
    }
    if (!$images[$Image]) { throw "Missing image configuration: $Image" }
    $cfg = $images[$Image].Clone()
    foreach ($key in $ModeDefaults.Keys) {
        if ($cfg.ContainsKey($key)) { $cfg[$key] = $ModeDefaults[$key] }
    }
    $cfg.ImageName = $cfg.ExportDir
    $export = "$($Profile.FpgaRoot)\exports\$($cfg.ExportDir)"
    $init = "$($Profile.FpgaRoot)\exports\$($cfg.InitDir)"
    $cfg.Bit = "$export\$($cfg.ImageBase).bit"
    $cfg.Ltx = "$export\$($cfg.ImageBase).ltx"
    $cfg.Xsa = "$export\$($cfg.XsaName)"
    $cfg.Fsbl = "$init\$($cfg.FsblName)"
    $cfg.Elf = "$init\$($cfg.ElfName)"
    $cfg
}

function Resolve-BenchModeConfig {
    param([hashtable]$Profile, [string]$Mode = $Profile.DefaultMode, [string]$Image)
    if ($Mode -notin 'A','B') { throw 'Mode must be A or B' }
    $mode = $mode.ToUpperInvariant()
    $cfg = $Profile.Modes[$mode].Clone()
    $cfg.Mode = $mode
    if ($Image) {
        $hardware = Resolve-BenchImageConfig $Profile $Image
    } else {
        $hardware = Resolve-BenchImageConfig $Profile $cfg.ExportDir $cfg
        if ($hardware.PassRcmcRadius -ne ($mode -eq 'A')) { throw 'Invalid radius policy' }
    }
    foreach ($key in $hardware.Keys) { $cfg[$key] = $hardware[$key] }
    $cfg
}

function Assert-BenchArchiveSafe {
    param([string]$Session)
    $dir = [IO.DirectoryInfo]::new((Get-BenchPath $Session))
    while ($null -ne $dir) {
        if ($dir.Name.TrimEnd(' ','.') -eq 'session_live_fixg5' -or
            ($dir.Exists -and ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
            throw "Protected archive or junction: $dir"
        }
        $dir = $dir.Parent
    }
}

function Assert-BenchSessionWritable {
    param([string]$Session)
    Assert-BenchArchiveSafe $Session
    foreach ($name in 'rv_frames.jsonl','frame_manifest.jsonl','rv_frames.csv','lo_delays_us.csv') {
        if ([IO.File]::Exists("$Session\$name")) { throw "Existing capture log: $Session\$name" }
    }
}

function Read-BenchSessionMeta {
    param([string]$Session)
    [IO.File]::ReadAllText("$Session\session_meta.json", $utf8) | ConvertFrom-Json
}

function Save-BenchSessionMeta {
    param([string]$Session, $Meta)
    Assert-BenchArchiveSafe $Session
    Write-BenchText "$Session\session_meta.json" (ConvertTo-Json -InputObject $Meta -Depth 12)
}

function Get-TargetNumber {
    param($Row, [string]$Field)
    $value = $Row.$Field
    if (($value -isnot [int] -and $value -isnot [long] -and $value -isnot [double] -and $value -isnot [decimal]) -or
        [double]::IsInfinity($value) -or [double]::IsNaN($value)) { throw "Expected finite number for $Field" }
    [double]$value
}

function Resolve-BenchTargetsConfig {
    param([string]$TargetsJson, [string]$TargetIndices, [string]$Session, [switch]$DryRun)
    if ($TargetsJson -and $TargetIndices) { throw 'TargetsJson conflicts with TargetIndices' }
    if (!$TargetsJson) { $TargetsJson = "$PSScriptRoot\..\profiles\targets_default10.json" }
    $path = Get-BenchPath $TargetsJson
    if (![IO.File]::Exists($path)) { throw "Missing TargetsJson: $path" }
    $json = [IO.File]::ReadAllText($path,$utf8).Trim()
    # Keep singleton arrays intact in Windows PowerShell.
    if ($json.StartsWith('[')) { $json = '{"targets":' + $json + '}' }
    $doc = ConvertFrom-Json -InputObject $json
    if (!$doc -or $doc.PSObject.Properties.Name -cnotcontains 'targets' -or
        $doc.targets -isnot [array] -or $doc.targets.Count -notin 1..10) {
        throw 'TargetsJson requires an array of 1..10 targets'
    }
    $rows = $doc.targets
    if ($TargetIndices) {
        $indices = @(ConvertTo-BenchIds $TargetIndices TargetIndices)
        if ($indices.Count -notin 1..10 -or ($indices | Where-Object { $_ -lt 1 -or $_ -gt 10 } | Measure-Object).Count) {
            throw 'TargetIndices must be in 1..10'
        }
        $rows = @($indices | ForEach-Object { $rows[$_-1] })
    }
    $velocityScale = 340 * [math]::Cos([math]::PI/4)
    $accelScale = 10 * [math]::Cos([math]::PI/4)
    $seen = @{}
    $targets = for ($i=0; $i -lt $rows.Count; $i++) {
        $row = $rows[$i]
        if ($row -isnot [pscustomobject]) { throw "Invalid target at index $i" }
        $fields = @($row.PSObject.Properties | ForEach-Object Name)
        if ($fields -cnotcontains 'R0_m') { throw 'Missing R0_m' }
        $range = Get-TargetNumber $row R0_m
        if ($range -lt 0) { throw 'R0_m must be nonnegative' }
        $id = [double]$i
        if ($fields -ccontains 'id') { $id = Get-TargetNumber $row id }
        if ($id -lt 0 -or $id -gt 9007199254740991L -or [math]::Floor($id) -ne $id -or $seen.ContainsKey($id)) {
            throw 'Target id must be a unique nonnegative integer'
        }
        $seen[$id] = $true
        if ($fields -ccontains 'v_radial_mps') {
            $speed = Get-TargetNumber $row v_radial_mps
            $mach = $speed / $velocityScale
        } elseif ($fields -ccontains 'v_Mach') {
            $mach = Get-TargetNumber $row v_Mach
            $speed = $mach * $velocityScale
        } else { throw 'Missing v_radial_mps or v_Mach' }
        if ($fields -ccontains 'a_radial_mps2') {
            $accel = Get-TargetNumber $row a_radial_mps2
            $gravity = $accel / $accelScale
        } else {
            $gravity = 0.0
            if ($fields -ccontains 'a_g') { $gravity = Get-TargetNumber $row a_g }
            $accel = $gravity * $accelScale
        }
        if ([double]::IsInfinity($speed) -or [double]::IsInfinity($accel)) { throw 'Non-finite target motion' }
        [pscustomobject][ordered]@{id=[long]$id; R0_m=$range; v_radial_mps=$speed; a_radial_mps2=$accel
                                  v_Mach=$mach; a_g=$gravity}
    }
    $truth = [pscustomobject]@{targets=@($targets)}
    if ($Session) {
        Assert-BenchArchiveSafe $Session
        $dest = "$Session\targets_truth.json"
        Write-Host "targets_truth=$dest target_count=$($truth.targets.Count)"
        if (!$DryRun) {
            if ([IO.File]::Exists($dest)) { throw "Existing targets_truth.json: $dest" }
            [void][IO.Directory]::CreateDirectory($Session)
            Write-BenchText $dest (ConvertTo-Json -InputObject $truth -Depth 5)
        }
    }
    $truth
}

function New-BenchSession {
    param([string]$SessionRoot, [ValidateSet('A','B')][string]$Mode = 'A',
          [string]$Tag, [string]$Profile, [switch]$DryRun, [string]$TargetsJson, [string]$TargetIndices)
    if ($Tag -and $Tag -notmatch '^[\p{L}\p{N}_-]{1,64}$') { throw 'Invalid session tag' }
    $root = Get-BenchPath $SessionRoot
    $dir = "$root\session_$(Get-Date -Format yyyyMMdd_HHmmssfff)_$([guid]::NewGuid().ToString('N').Substring(0,8))"
    if ($Tag) { $dir += "_$Tag" }
    Assert-BenchSessionWritable $dir
    $truth = Resolve-BenchTargetsConfig -TargetsJson $TargetsJson -TargetIndices $TargetIndices -Session $dir -DryRun:$DryRun
    $meta = [ordered]@{session=$dir; mode=$Mode.ToUpperInvariant(); tag=$Tag; profile=$Profile
                       targets_truth="$dir\targets_truth.json"; target_count=$truth.targets.Count
                       created_utc=[datetime]::UtcNow.ToString('o')}
    if (!$DryRun) {
        [void][IO.Directory]::CreateDirectory("$dir\logs")
        Save-BenchSessionMeta $dir $meta
        Write-BenchText "$root\.current_session" $dir
    }
    $dir
}

function Resolve-BenchSession {
    param([string]$Session, [string]$SessionRoot, [switch]$DryRun)
    if (!$Session) {
        $pointer = "$(Get-BenchPath $SessionRoot)\.current_session"
        if ([IO.File]::Exists($pointer)) { $Session = [IO.File]::ReadAllText($pointer,$utf8).Trim() }
        elseif ($DryRun) { $Session = "$SessionRoot\session_preview" }
        else { throw 'Run init first or specify -Session' }
    }
    $dir = Get-BenchPath $Session
    if (!$DryRun -and ![IO.Directory]::Exists($dir)) { throw "Missing session: $dir" }
    $dir
}

function Get-BenchBoardArguments {
    param([hashtable]$Profile, [hashtable]$Config, [ValidateSet('count','hrrp')][string]$Target,
          [ValidateSet('boot','arm','ila')][string]$Command, [hashtable]$Options)
    $b = $Profile[$Target]
    $sn = $b.JtagSn + 'A'
    $root = $Profile.CountRoot
    if ($Command -eq 'boot') {
        $image = $Config
        if ($Target -eq 'count') {
            $image = @{Bit="$root\myrftest_udp_vio_v1.bit"; Xsa="$root\myrftest_udp_vio_v1.xsa"
                       Fsbl="$root\count_rvudp_vio_fsbl.elf"; Elf="$root\count_rvudp_vio_init.elf"}
        }
        return @("$root\launch_count_ps_init.tcl",'-cable',"*$sn*",'-bit',$image.Bit,
                 '-xsa',$image.Xsa,'-fsbl',$image.Fsbl,'-elf',$image.Elf)
    }
    $scriptDir = "$($Profile.FpgaRoot)\repo\script"
    $cmd = @('-mode','batch','-nolog','-nojournal','-source')
    $device = "*/$sn/xczu47dr*"
    if ($Command -eq 'ila') {
        $cmd += @("$scriptDir\$($Target)_ila_export.tcl",'-tclargs',$Options.Csv,'-device',$device)
        if ($Target -eq 'hrrp') { $cmd += @('-ltx',$Config.Ltx,'-timeout_sec',$Options.TimeoutSec) }
        else { $cmd += @('-ltx',"$root\myrftest_udp_vio_v1.ltx",'-timeout_ms',($Options.TimeoutSec*1000)) }
        if ($Options.Immediate) { $cmd += '-immediate' }
        return $cmd
    }
    $cmd += @("$scriptDir\$($Target)_board_arm.tcl",'-tclargs','-device',$device)
    if ($Target -eq 'hrrp') { $cmd += @('-ltx',$Config.Ltx) }
    if ($Options.StatusOnly) { return $cmd + '-status_only' }
    $cmd += @('-local_mac',$b.Mac,'-local_ip',$b.Ip,'-peer_ip',$Profile.HostIp,
              '-local_port',$b.Port,'-peer_port',$b.HostPort,'-board_id',$b.BoardId)
    if ($Target -eq 'count') { return $cmd + @('-samples',$Options.Samples,'-run_enable',1) }
    $cmd += @('-delay_us',$Options.DelayUs,'-host_params',1,'-mode','continuous','-clear_sticky',1)
    if ($Config.PassRcmcRadius) { $cmd += @('-rcmc_radius',$Options.RcmcRadius) }
    if ($Options['BiasKhz']) { $cmd += @('-bias_khz',$Options.BiasKhz) }
    $cmd + @(Get-ScaleWriteArguments $Options)
}

function Get-ScaleWriteArguments {
    param([hashtable]$Options)
    $flags = [ordered]@{RangeFftScale='-range_fft_scale'; RcmcFftScale='-rcmc_fft_scale'; RcmcIfftScale='-rcmc_ifft_scale'}
    foreach ($key in $flags.Keys) {
        if ($null -ne $Options[$key]) { $flags[$key]; $Options[$key] }
    }
    if ($Options['ClearOverflow']) { '-clear_overflow' }
}

function Get-BenchFftScaleArguments {
    param([hashtable]$Profile, [hashtable]$Config, [hashtable]$Options = @{})
    $writes = @(Get-ScaleWriteArguments $Options)
    if ($Options['StatusOnly'] -and $writes.Count) { throw '-StatusOnly conflicts with scale writes or -ClearOverflow' }
    $cmd = @('-mode','batch','-nolog','-nojournal','-source',"$($Profile.FpgaRoot)\repo\script\hrrp_fft_scale.tcl",
        '-tclargs','-device',"*/$($Profile.Hrrp.JtagSn)A/xczu47dr*",'-ltx',$Config.Ltx)
    if (!$writes.Count) { $cmd += '-status_only' } else { $cmd += $writes }
    if ($Options['WatchMs']) { $cmd += @('-watch_ms',$Options.WatchMs) }
    if ($Options['CheckIla'] -or (!$writes.Count -and !$Config.SupportsPerCoreOverflow)) { $cmd += '-check_ila' }
    if ($Options['FailOnOverflow']) { $cmd += '-fail_on_overflow' }
    $cmd
}

function Get-BenchLoPushArguments {
    param([hashtable]$Profile, [hashtable]$Config, [string]$Session, [string]$TargetsJson,
          [double]$LoOffsetUs = $Profile.LoOffsetUs)
    if (!$TargetsJson) { $TargetsJson = 'default10' }
    $dds = $Profile.Dds
    @("$($Profile.FpgaRoot)\repo\script\rv_hrrp_host_relay.py",
      '--push-lo-truth',$TargetsJson,'--lo-push-out',"$Session\lo_pushed_table.json",
      '--lo-host',$dds.Ip,'--lo-port',$dds.Port,'--lo-board',$dds.BoardId,
      '--lo-bind',$Profile.HostIp,'--lo-local-port',$dds.HostPort,'--lo-mode',$Config.RelayLoMode,
      '--lo-pri-sec',"$($Profile.LoPriSec)",'--lo-offset-us',"$LoOffsetUs",
      '--lo-sync-status','--lo-relock-first','--lo-ack-timeout-ms',$Profile.LoAckTimeoutMs)
}

function Get-BenchRelayArguments {
    param([hashtable]$Profile, [hashtable]$Config, [string]$OutputDir, [hashtable]$Options)
    $p = $Profile
    $cmd = @("$($p.FpgaRoot)\repo\script\rv_hrrp_host_relay.py",
        '--rv-bind',$p.HostIp,'--rv-port',$p.Count.HostPort,'--rv-peer',$p.Count.Ip,'--rv-board',$p.Count.BoardId,
        '--hrrp-host',$p.Hrrp.Ip,'--hrrp-port',$p.Hrrp.Port,'--hrrp-board',$p.Hrrp.BoardId,
        '--lo-host',$p.Dds.Ip,'--lo-port',$p.Dds.Port,'--lo-board',$p.Dds.BoardId,
        '--lo-mode',$Config.RelayLoMode,'--lo-pri-sec',"$($p.LoPriSec)",
        '--lo-bind',$p.HostIp,'--lo-local-port',$p.Dds.HostPort,
        '--range-offset-m',"$($Options.RangeOffsetM)",'--lo-offset-us',"$($Options.LoOffsetUs)",'--lo-relock-first')
    if ($Options.Smoke) { $cmd += '--dry-run' }
    else {
        $cmd += @('--lo-sync-status','--lo-ack-timeout-ms',$p.LoAckTimeoutMs,
                  '--drop-stale-backlog','--high-priority')
    }
    if ($Options.UseSchedule) { $cmd += @('--epoch-schedule',"$OutputDir\epoch_schedule.json") }
    else { $cmd += @('--dt-sec',"$($Options.DtSec)") }
    if ($Options.MaxFrames) { $cmd += @('--max-frames',$Options.MaxFrames) }
    if (!$Options['NoRvError']) {
        $truth = $Options['TargetsJson']
        if (!$truth -and [IO.File]::Exists("$OutputDir\targets_truth.json")) { $truth = "$OutputDir\targets_truth.json" }
        if (!$truth) { $truth = 'default10' }
        $cmd += @('--rv-truth',$truth,'--print-rv-error')
        if ($Options.ContainsKey('RvMatchGateM')) { $cmd += @('--rv-match-gate-m',"$($Options.RvMatchGateM)") }
        if ($Options['RvErrorInterval']) { $cmd += @('--rv-error-interval',$Options.RvErrorInterval) }
    }
    $cmd + @('--output',$OutputDir)
}

function Get-BenchMatlabArguments {
    param([hashtable]$Profile, [string]$Session,
          [ValidateSet('bench_mirror','bench_replay','bench_raw_capture','bench_config_dds','bench_uxr_capture','bench_eval_single_frame','bench_awg_tx','bench_awg_cache_build','bench_eval_md_zt','bench_lo_eval','hil_hrrp_udp_eval')][string]$Entry,
          [hashtable]$Config, [switch]$DryRun)
    $paths = @([IO.Path]::GetFullPath("$PSScriptRoot\..\matlab"))
    $batch = ''
    if ($Entry -eq 'bench_mirror') {
        if ($Config['txMatlab']) { $paths += @($Config.txMatlab,"$($Config.txMatlab)\reference") }
    } elseif ($Entry -eq 'bench_replay') {
        $root = [IO.Path]::GetFullPath("$PSScriptRoot\..\..")
        $paths += @("$root\functions","$root\functions\hil","$root\config")
        if ($Config['txMatlab']) { $paths += @($Config.txMatlab,"$($Config.txMatlab)\reference") }
        if ($Config.action -in 'eval','simulate') {
            $library = "$($Profile.MatlabResearchLibRoot)\lib"
            if ([IO.File]::Exists("$root\bench\raw\lib\+radar\phase_cmp.m")) { $library = "$root\bench\raw\lib" }
            $paths += $library
        }
    } elseif ($Entry -eq 'bench_raw_capture') {
        $paths += [IO.Path]::GetFullPath("$PSScriptRoot\..\..\functions\hil")
        if ($Config.action -ne 'stop') { $paths += @($Config.txMatlab,"$($Config.txMatlab)\reference") }
    } elseif ($Entry -eq 'bench_config_dds') {
        $paths += @("$($Profile.DdsRoot)\MATLAB","$($Profile.DdsRoot)\MATLAB\reference")
    } else {
        $lib = $Profile.MatlabResearchLibRoot.Replace("'","''")
        $rv = $Profile.RvRoot.Replace("'","''")
        # Set the fallback only inside MATLAB. Each startup gives its local_config.m priority.
        $batch = "if isfolder('$lib') || isempty(getenv('MATLAB_RESEARCH_LIB_ROOT')), setenv('MATLAB_RESEARCH_LIB_ROOT','$lib'); end; "
        $batch += "run('$rv\startup_project.m'); "
        if ($Entry -eq 'hil_hrrp_udp_eval') {
            $index = "'all'"
            if ($Config.plotTargetIndex -ne 'all') {
                $ids = @(ConvertTo-BenchIds $Config.plotTargetIndex plotTargetIndex)
                if (@($ids | Where-Object { $_ -notin 1..10 }).Count) { throw 'plotTargetIndex must be all or 1..10' }
                $index = "[$($ids -join ' ')]"
            }
            $batch += "sessionDir='$($Session.Replace("'","''"))'; plotTargetIndex=$index; figVisible='off'; enableSaveOutputs=true; "
            $batch += "fpgaRoot='$($Profile.FpgaRoot.Replace("'","''"))'; mode='$($Config.mode)'; "
            if ($Config['targetsJson']) { $batch += "targetsJson='$($Config.targetsJson.Replace("'","''"))'; " }
            return @('-batch', "$batch run('$rv\code\hil_hrrp_udp_eval.m')")
        }
        if ($Entry -eq 'bench_eval_md_zt') {
            $md = $Profile.MdRoot.Replace("'","''")
            $batch += "setenv('RV_ISAR_PATH_ROOT','$rv'); run('$md\startup_project.m'); "
        }
        if ($Entry -eq 'bench_eval_single_frame') { $paths += "$($Profile.FpgaRoot)\repo\script" }
    }
    $names = @{bench_config_dds='dds'; bench_uxr_capture='uxr'; bench_eval_single_frame='eval-single'
               bench_awg_tx='awg'; bench_awg_cache_build='awg-cache'; bench_eval_md_zt='eval-md'; bench_lo_eval='lo-eval'}
    $names['bench_raw_capture'] = 'raw'
    $names['bench_replay'] = 'replay'
    $names['bench_mirror'] = 'mirror'
    $suffix = $names[$Entry] + '_' + (Get-Date -Format yyyyMMdd_HHmmssfff) + '_' + [guid]::NewGuid().ToString('N').Substring(0,8)
    $path = "$Session\logs\matlab_cfg_$suffix.json"
    if ($Entry -in 'bench_config_dds','bench_awg_tx') { $Config.resultJsonPath = "$Session\logs\result_$suffix.json" }
    $quoted = foreach ($folder in $paths) { "'" + $folder.Replace("'","''") + "'" }
    $batch += "addpath($($quoted -join ',')); "
    $batch += "$Entry('$($path.Replace("'","''"))')"
    $json = ConvertTo-Json -InputObject $Config -Depth 10 -Compress
    Write-Host "MATLAB JSON $json"
    if (!$DryRun) {
        Assert-BenchArchiveSafe "$Session\logs"
        [void][IO.Directory]::CreateDirectory("$Session\logs")
        Write-BenchText $path $json
    }
    @('-batch',$batch)
}

Export-ModuleMember -Function *-Bench*
