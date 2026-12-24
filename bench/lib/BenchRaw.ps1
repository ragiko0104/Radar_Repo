# Dot-sourced by exp.ps1 for raw only. Keep the legacy session pointer and A/B profiles untouched.
function Assert-RawFiles {
    param([string[]]$Paths)
    if ($DryRun) { return }
    foreach ($path in $Paths) {
        if (![IO.File]::Exists($path)) { throw "Missing raw bench file: $path" }
    }
}

function Invoke-RawVio {
    param([string]$Op)
    $argv = @('-mode','batch','-nolog','-nojournal','-source',"$rawTools\raw_vio.tcl",
        '-tclargs','raw-batch',$Op,"$Sid","$RawRoot\raw_adc_arm.tcl","$stem.ltx")
    $out = Invoke-Tool $p.Vivado $argv "$logs\vio_$Op.log"
    if (!$DryRun -and $out -notmatch '(?m)^RAW_VIO_OK\s*$') { throw "VIO $Op failed" }
    if ($Op -eq 'arm' -and !$DryRun -and $out -notmatch "(?m)^RAW_ARMED sid=$Sid\s*$") {
        throw 'No confirmation that .2 is armed'
    }
}

function Start-RawWorker {
    param([string]$Name, [string]$File, [string[]]$Arguments)
    $line = Join-BenchArguments $Arguments
    Write-Host "$Name $File $line"
    if ($DryRun) { return }
    $proc = Start-Process -FilePath $File -ArgumentList $line -WorkingDirectory $Session -PassThru -WindowStyle Hidden -RedirectStandardOutput "$logs\$Name.out" -RedirectStandardError "$logs\$Name.err"
    $null = $proc.Handle  # Preserve the exit code on Windows PowerShell 5.1.
    Write-Host "$Name PID=$($proc.Id) logs=$logs"
    return $proc
}

function Wait-RawReady {
    param($Worker, [string]$File, [string]$Pattern, [int]$Seconds)
    $watch = [Diagnostics.Stopwatch]::StartNew()
    while (!$Worker.HasExited -and $watch.Elapsed.TotalSeconds -lt $Seconds) {
        if ([IO.File]::Exists($File) -and (Get-Content -LiteralPath $File -Raw) -match $Pattern) { return }
        Start-Sleep -Milliseconds 100
    }
    throw "No READY from $File. See $logs"
}

function Test-RawCapture {
    $params = @('-B',"$rawTools\check_151.py","$Session\rx",'--tx',"$Session\tx_frames.csv",
        '--session', $Session)
    if ($SubCommand -eq 'run') { $params += @('--index',"$Session\cpi_index.csv") }
    $out = Invoke-Tool $p.Python $params
    if (!$DryRun -and $out -notmatch '(?m)^RX_FILE_PASS ') { throw 'Missing RX file validation' }
}

function Assert-RawHost {
    Assert-FreePorts @(12000,12001)
    if ($DryRun) { return }
    if ($p.HostIp -ne '192.168.10.100' -or $p.Dds.HostPort -ne 12000 -or $p.Hrrp.HostPort -ne 12001) {
        throw 'a4_r2 requires host 192.168.10.100 and UDP 12000/12001'
    }
    $net = Get-NetIPAddress -IPAddress $p.HostIp -AddressFamily IPv4 -ErrorAction Stop
    $link = Get-NetIPInterface -InterfaceIndex $net.InterfaceIndex -AddressFamily IPv4
    if ($link.NlMtu -lt 8076 -or $link.ConnectionState -ne 'Connected') { throw 'Check jumbo MTU and link' }
    if (![IO.File]::ReadAllText("$TxMatlab\+multilfm\runSingleLfm.m").Contains('opts.OnArmed') -or
        ![IO.File]::ReadAllText("$TxMatlab\+multilfm\Client.m").Contains('prepareBurst(')) {
        throw 'Update the .1 MATLAB client or set -TxMatlab to the matching folder.'
    }
    $drive = [IO.Path]::GetPathRoot($Session)
    if ($drive -match '^[a-z]:' -and [IO.DriveInfo]::new($drive).AvailableFreeSpace -lt 2200000000L) {
        throw "Insufficient disk space on $drive"
    }
}

function Invoke-RawStream {
    $txOpts = @{action='run'; sessionDir=$Session; txMatlab=$TxMatlab; modelFile=$ModelFile
        sid="$Sid"; ipAddress=$p.AwgIp; hostIp=$p.HostIp; ddsIp=$p.Dds.Ip}
    $txArgs = @('-wait') + @(Get-BenchMatlabArguments $p $Session bench_raw_capture $txOpts -DryRun:$DryRun)
    $rxArgs = @("$Sid",'0','2304','rx',$p.HostIp,$p.Hrrp.Ip)
    Write-Host 'AWG cyclic CH4 t=0, CH3+ t=1200 us, T=33200 us. CH1 OFF. 151 tables, 152 RX edges.'
    Write-Host 'AWG stays ON after capture. Use exp.ps1 raw stop to stop markers.'
    if ($DryRun) {
        Start-RawWorker tx $p.Matlab $txArgs
        Start-RawWorker rx "$release\raw_rx.exe" $rxArgs
        Invoke-RawVio arm
        Write-Host 'Wait TX_READY + RX_READY + RAW_ARMED before INIT:IMM'
        Invoke-RawVio finish
        Test-RawCapture
        return
    }
    $tx = $rx = $null
    $armAttempted = $false
    $ok = $false
    try {
        $tx = Start-RawWorker tx $p.Matlab $txArgs
        Wait-RawReady $tx "$Session\tx_ready.txt" "^$Sid\s*$" 150
        $rx = Start-RawWorker rx "$release\raw_rx.exe" $rxArgs
        Wait-RawReady $rx "$logs\rx.out" "(?m)^READY session=$Sid port=12001\s*$" 20
        $armAttempted = $true
        Invoke-RawVio arm
        if ($tx.HasExited -or $rx.HasExited) { throw 'Worker exited before trigger release' }
        Write-BenchText "$Session\go.tmp" "$Sid"
        [IO.File]::Move("$Session\go.tmp","$Session\rx_armed.txt")
        Write-Host 'Acquiring. Leave AWG running through the closing edge.'
        if (!$tx.WaitForExit(45000) -or $tx.ExitCode -ne 0 -or
            ![IO.File]::Exists("$Session\tx_done.txt")) { throw "TX failed. See $logs\tx.err" }
        Invoke-RawVio finish
        $armAttempted = $false
        if (!$rx.WaitForExit(180000) -or $rx.ExitCode -ne 0) {
            throw "RX failed. See $logs\rx.err"
        }
        $rx.WaitForExit()
        if (!(Select-String -LiteralPath "$logs\rx.out" -Pattern '^PASS packets=' -Quiet)) { throw 'No raw_rx PASS' }
        Test-RawCapture
        Write-BenchText "$Session\RAW_PASS.txt" "$Sid"
        $ok = $true
        Write-Host "RAW_CAPTURE_PASS sid=$Sid session=$Session"
    } finally {
        if (!$ok) {
            Write-BenchText "$Session\cancel.txt" "$Sid"
            if ($armAttempted -and [IO.File]::Exists("$logs\vio_arm.log") -and
                (Select-String -LiteralPath "$logs\vio_arm.log" -Pattern "^RAW_ARM_BEGIN sid=$Sid\s*$" -Quiet)) {
                try { Invoke-RawVio abort } catch { Write-Warning "Check .2 SID $Sid manually: $_" }
            }
            if ($rx -and !$rx.HasExited) { $rx.Kill() }
            if ($tx -and !$tx.WaitForExit(5000)) { Write-Warning "Check this run's TX worker $($tx.Id)" }
        }
        Write-Host 'Stop the AWG manually: exp.ps1 raw stop'
    }
}

function Invoke-RawExperiment {
    param($Options)
    $allowed = @{prepare='RawRoot'; boot='RawRoot BootSettleSec UartWatchSec'
        status='RawRoot'; abort='RawRoot Sid'; stop=''; verify='Session'
        run='RawRoot TxMatlab ModelFile Sid ColdBoot BootSettleSec UartWatchSec'}
    if (!$allowed.ContainsKey($SubCommand)) { throw 'Use exp.ps1 help raw' }
    $keys = ('Command SubCommand Profile SessionRoot DryRun Verbose Debug ErrorAction ' + $allowed[$SubCommand]) -split ' '
    foreach ($name in $Options.Keys) {
        if ($name -notin $keys) { throw "Invalid option -$name for raw $SubCommand" }
    }
    $p = Import-BenchProfile $Profile
    # A standalone bundle must honor the instrument addresses on amd495.
    $deployed = "$($p.RvRoot)\bench\profiles\amd495_default.psd1"
    if (!$Options.ContainsKey('Profile') -and [IO.File]::Exists($deployed)) {
        $Profile = $deployed
        $p = Import-BenchProfile $Profile
    }
    Write-Host "RAW_PROFILE=$Profile AWG=$($p.AwgIp)"
    $rawTools = [IO.Path]::GetFullPath("$PSScriptRoot\..\raw")
    if ($SubCommand -eq 'verify') {
        if (!$Session) { throw 'raw verify needs -Session' }
        $Session = Get-BenchPath $Session
        Test-RawCapture
        return
    }
    if ($SubCommand -eq 'abort' -and !$Sid) { throw 'raw abort needs -Sid' }
    if (!$RawRoot) { $RawRoot = 'M:\FPGAProj\lms\pl_udp_raw_adc_tests\20261223_091440_a4_r2' }
    if (!$TxMatlab) {
        $TxMatlab = "$($p.DdsRoot)\MATLAB"
        if ([IO.File]::Exists("$rawTools\tx\+multilfm\runSingleLfm.m")) { $TxMatlab = "$rawTools\tx" }
    }
    if (!$ModelFile) { $ModelFile = "$($p.DdsRoot)\build\compress_20261207_232359\chassis18_H.mat" }
    $TxMatlab = Get-BenchPath $TxMatlab
    $ModelFile = Get-BenchPath $ModelFile
    $RawRoot = Get-BenchPath $RawRoot
    $release = "$RawRoot\release_r2"
    $stem = "$release\pl_udp_raw_adc"
    $ws = "$RawRoot\fsbl"
    if (!$Sid -and $SubCommand -eq 'run') { $Sid = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() }
    if (!$SessionRoot) { $SessionRoot = "$($p.RvRoot)\results" }
    $stamp = (Get-Date -Format yyyyMMdd_HHmmssfff) + '_' + [guid]::NewGuid().ToString('N').Substring(0,8)
    $Session = Get-BenchPath "$SessionRoot\raw_$($SubCommand)_$stamp"
    $logs = "$Session\logs"
    Write-Host "RAW_SESSION=$Session SID=$Sid"
    if (!$DryRun) {
        Assert-BenchArchiveSafe $Session
        [void][IO.Directory]::CreateDirectory($logs)
        $env:XILINX_VITIS = $p.XilinxVitis
        $env:XILINX_VIVADO = $p.XilinxVivado
    }
    if ($SubCommand -eq 'stop') {
        $argv = Get-BenchMatlabArguments $p $Session bench_raw_capture @{action='stop';ipAddress=$p.AwgIp} -DryRun:$DryRun
        $out = Invoke-Tool $p.Matlab (@('-wait')+$argv) "$logs\stop.log"
        if (!$DryRun -and $out -notmatch 'RAW_AWG_STOPPED') { throw 'AWG stop not confirmed' }
        return
    }
    if ($SubCommand -eq 'prepare' -and ![IO.Directory]::Exists($release)) {
        Write-Host "Extract pl_udp_raw_adc_a4_r2.zip -> $release"
        if (!$DryRun) { Expand-Archive -LiteralPath "$RawRoot\pl_udp_raw_adc_a4_r2.zip" -DestinationPath $RawRoot }
    }
    Assert-RawFiles @("$RawRoot\raw_adc_arm.tcl","$stem.ltx")
    if ($SubCommand -in 'status','abort') { Invoke-RawVio $SubCommand; return }
    Assert-RawFiles @("$RawRoot\pair.py","$stem.bit","$stem.xsa","$release\raw_adc_init.elf","$release\raw_rx.exe")
    $null = Invoke-Tool $p.Python @('-B',"$RawRoot\pair.py",$release,'--elf') "$logs\pair.log"
    if ($SubCommand -eq 'prepare' -and ![IO.Directory]::Exists($ws)) {
        $out = Invoke-Tool $p.Xsct @("$rawTools\build_fsbl.tcl","$stem.xsa",$ws) "$logs\build.log"
        if (!$DryRun) {
            if ($out -notmatch 'RAW_FSBL_READY') { throw "No FSBL export. Check $logs" }
            [IO.File]::Copy("$stem.xsa","$ws\source.xsa")
        }
    }
    if ($SubCommand -eq 'run') {
        Assert-RawFiles @($ModelFile,$p.Matlab,$p.Vivado,"$TxMatlab\+multilfm\compileSingleLfm18.m",
            "$TxMatlab\+multilfm\runSingleLfm.m","$TxMatlab\+multilfm\Client.m")
        Assert-RawHost
    }
    if ($SubCommand -in 'prepare','boot' -or $ColdBoot) {
        Assert-RawFiles @("$ws\fsbl_a53.elf","$ws\source.xsa")
        if (!$DryRun -and [Convert]::ToBase64String([IO.File]::ReadAllBytes("$stem.xsa")) -cne
            [Convert]::ToBase64String([IO.File]::ReadAllBytes("$ws\source.xsa"))) { throw 'FSBL platform XSA mismatch' }
        if ($SubCommand -eq 'prepare') { Write-Host 'Raw preparation complete (offline)'; return }
        $image = @{Bit="$stem.bit";Xsa="$stem.xsa";Fsbl="$ws\fsbl_a53.elf";Elf="$release\raw_adc_init.elf"}
        $argsBoot = Get-BenchBoardArguments $p $image hrrp boot @{}
        Invoke-BoardBoot hrrp $argsBoot
        if (!$DryRun) {
            $uart = [IO.File]::ReadAllText("$logs\hrrp_COM21_$stamp.log")
            foreach ($id in 0,1) {
                if ($uart -notmatch "(?im)ADC$id\b.*?TileState=0x0F\b") { throw "Unconfirmed ADC$id TileState" }
            }
            if ($uart -match 'LMK dual lock unconfirmed') { Write-Warning 'LMK dual lock unconfirmed. Inspect COM21 and clock status.' }
        }
    }
    if ($SubCommand -eq 'run') { Invoke-RawStream }
}
