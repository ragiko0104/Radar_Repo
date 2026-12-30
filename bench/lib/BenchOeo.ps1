# OEO scheme A. Only .1 and the AWG run during tuning. A live .2 arm
# begins at the next periodic CH4 edge, without another INIT.
function Get-OeoMirrorClient {
    param([string]$RawTools)
    # The equipment profile can still point to the older 2x10 driver.
    $bundle = "$RawTools\tx"
    if ([IO.File]::Exists("$bundle\+multilfm\compileSingleLfm.m")) { return $bundle }
    $local = 'D:\FPGAProj\DDS_SingleLFM_47DR_Mirror\DDS_MultiLFM_UDP\MATLAB'
    if ([IO.File]::Exists("$local\+multilfm\compileSingleLfm.m")) { return $local }
    if ($DryRun) { return $bundle }
    throw 'Use the Mirror package or supply -TxMatlab with the adapted Mirror MATLAB directory.'
}

function Assert-OeoMirrorClient {
    param([string]$ClientDir)
    foreach ($name in 'Client','compileSingleLfm','compileChassis18','chassisPulse','compileDac',
             'crc32','packet','parseReply','wordsToBytes') {
        Assert-RawFiles @("$ClientDir\+multilfm\$name.m")
    }
    Assert-RawFiles @("$ClientDir\reference\+dac_math\quantizeAmplitude.m",
                      "$ClientDir\reference\+dac_math\quantizePhase.m")
    $compiler = [IO.File]::ReadAllText("$ClientDir\+multilfm\compileSingleLfm.m")
    $client = [IO.File]::ReadAllText("$ClientDir\+multilfm\Client.m")
    if (!$compiler.Contains('opts.ReuseChassis18')) { throw 'Missing Mirror ReuseChassis18 support' }
    foreach ($entry in 'setBurstCycle','pushBurst','burstStatus','singleStatus','shapeStatus','upload') {
        if (!$client.Contains("$entry(")) { throw "Missing Mirror method $entry" }
    }
}

function Invoke-OeoExperiment {
    param($Options)
    $allowed = @{run='StartUs RawRoot TxMatlab ModelFile Sid SessionRoot'; stop='TxMatlab SessionRoot RawRoot'
                 verify='Session'; eval='Session AdcDelayUs'}
    if (!$allowed.ContainsKey($SubCommand)) { throw 'Use exp.ps1 help oeo' }
    $keys = ('Command SubCommand Profile DryRun ErrorAction Verbose Debug ' + $allowed[$SubCommand]) -split ' '
    foreach ($k in $Options.Keys) {
        if ($k -notin $keys) { throw "Invalid -$k for oeo $SubCommand" }
    }
    if ($SubCommand -in 'verify','eval') {
        if (!$Session) { throw 'Supply -Session for OEO review' }
        $p = Import-BenchProfile $Profile
        $Session = Get-BenchPath $Session
        Invoke-OeoReview -Evaluate:($SubCommand -eq 'eval')
        return
    }
    if (!($StartUs -ge 0 -and $StartUs -le 800)) { throw 'StartUs outside 0..800' }
    $opts = @{}
    foreach ($k in $Options.Keys) { if ($k -ne 'StartUs') { $opts[$k] = $Options[$k] } }
    Invoke-RawExperiment -Options $opts -Oeo @{startUs=$StartUs}
}

function Invoke-OeoReview {
    param([switch]$Evaluate,[switch]$New)
    $check = [IO.Path]::GetFullPath("$PSScriptRoot\..\raw\oeo_review.py")
    $params = @('-B',$check,$Session)
    if ($New) { $params += '--create-index' }
    if ($Evaluate) {
        $params += @('--eval','--adc-delay-us',$AdcDelayUs.ToString([Globalization.CultureInfo]::InvariantCulture))
    }
    $out = Invoke-Tool $p.Python $params
    if (!$DryRun -and $out -notmatch '(?m)^OEO_TRANSPORT_OK ') { throw 'No verified OEO record' }
}

function Invoke-OeoStop {
    $config = @{action='oeo_stop'; txMatlab=$TxMatlab; ipAddress=$p.AwgIp
                hostIp=$p.HostIp; ddsIp=$p.Dds.Ip}
    $argsTx = Get-BenchMatlabArguments $p $Session bench_raw_capture $config -DryRun:$DryRun
    $out = Invoke-Tool $p.Matlab (@('-wait')+$argsTx) "$logs\stop.log"
    if (!$DryRun -and $out -notmatch 'OEO_STOPPED') { throw 'Check .1 and AWG manually' }
}

function Send-OeoRequest {
    param($Worker,[int]$Number,[string]$Op,[double]$Delay)
    $key = "$Session\request_$Number"
    $json = @{sid="$Sid";op=$Op;startUs=$Delay} | ConvertTo-Json -Compress
    Write-BenchText "$key.tmp" $json
    [IO.File]::Move("$key.tmp","$key.json")
    Wait-RawReady $Worker "$key.ack" "^$Sid " 10
    Write-Host "OEO $([IO.File]::ReadAllText("$key.ack"))"
}

function Invoke-OeoStream {
    $cfg = @{action='run';oeo=$Oeo;sessionDir=$Session;txMatlab=$TxMatlab;modelFile=$ModelFile
        sid="$Sid";ipAddress=$p.AwgIp;hostIp=$p.HostIp;ddsIp=$p.Dds.Ip;cpiCount=152;leadUs=1000}
    $argsTx = @('-wait') + @(Get-BenchMatlabArguments $p $Session bench_raw_capture $cfg -DryRun:$DryRun)
    $argsRx = @("$Sid",'0','2192','rx',$p.HostIp,$p.Hrrp.Ip)
    Write-Host "OEO_SESSION=$Session"
    Write-Host 'OEO_PLAN pulseUs=200 priUs=1000 rfGHz=12-18 segmentUs=20 adcSamplesPerPulse=40000 cpis=152 edges=153 periodUs=33000 leadUs=1000 pulses=4864 samples=1003200000 bytes=2006400000'
    Write-Host 'CH3+/CH4 simultaneous, CH1 off. DDS cyclic 1 ms quiet + 32 rows. One AWG start.'
    if ($DryRun) {
        Start-RawWorker tx $p.Matlab $argsTx
        Write-Host 'Tune the .1 table then freeze before starting RX'
        Start-RawWorker rx "$release\raw_rx.exe" $argsRx
        Invoke-RawVio arm_live 152 1000
        Invoke-RawVio finish 152 1000
        Invoke-OeoReview -New
        return
    }
    Write-BenchText "$Session\capture_cpis.txt" '152'
    Write-BenchText "$Session\capture_lead_us.txt" '1000'
    $tx = $rx = $null
    $armAttempted = $ok = $false
    try {
        $tx = Start-RawWorker tx $p.Matlab $argsTx
        Wait-RawReady $tx "$Session\tuning.txt" "^$Sid " 150
        Write-Host "OEO $([IO.File]::ReadAllText("$Session\tuning.txt"))"
        Write-Host 'Scope AUX to LO = 1000 us + StartUs + path delay. Aim for 50 MHz. A 0.1 us step shifts the signed beat by 3 MHz.'
        $id = 0
        while ($true) {
            $answer = Read-Host 'Absolute StartUs (0..800), capture, or quit'
            if ($tx.HasExited) { throw "DDS worker exited. See $logs\tx.err" }
            if (!$answer -or $answer.Trim() -eq 'quit') { Write-Host 'Cancelled before RX'; return }
            $answer = $answer.Trim()
            if ($answer -eq 'capture') {
                Send-OeoRequest $tx (++$id) freeze 0
                break
            }
            if ($answer -notmatch '^(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)$' -or [double]$answer -gt 800) {
                Write-Warning 'Enter an absolute delay in us (0..800), e.g. 64.1675'
                continue
            }
            Send-OeoRequest $tx (++$id) tune ([double]$answer)
        }
        Wait-RawReady $tx "$Session\tx_ready.txt" "^$Sid\s*$" 10
        $rx = Start-RawWorker rx "$release\raw_rx.exe" $argsRx
        Wait-RawReady $rx "$logs\rx.out" "(?m)^READY session=$Sid port=12001\s*$" 20
        if ($tx.HasExited -or $rx.HasExited) { throw 'Worker exited before arm' }
        $armAttempted = $true
        Invoke-RawVio arm_live 152 1000
        if ($tx.HasExited) { throw 'LO stopped before capture confirmation' }
        Write-BenchText "$Session\go.tmp" "$Sid"
        [IO.File]::Move("$Session\go.tmp","$Session\rx_armed.txt")
        if (!$tx.WaitForExit(55000) -or $tx.ExitCode -ne 0 -or ![IO.File]::Exists("$Session\tx_done.txt")) {
            throw "TX failed. See $logs\tx.err"
        }
        Invoke-RawVio finish 152 1000
        $armAttempted = $false
        if (!$rx.WaitForExit(180000) -or $rx.ExitCode -ne 0) { throw "RX failed. See $logs\rx.err" }
        $rx.WaitForExit()
        Invoke-OeoReview -New
        Write-BenchText "$Session\OEO_TRANSPORT_OK.txt" "$Sid"
        $ok = $true
        Write-Host "OEO_CAPTURE_COMPLETE sid=$Sid session=$Session"
    } finally {
        if (!$ok) {
            Write-BenchText "$Session\cancel.txt" "$Sid"
            if ($tx) {
                if (!$tx.WaitForExit(10000) -or ![IO.File]::Exists("$Session\stopped.txt")) {
                    Write-Warning 'Check .1 and AWG. Use oeo stop if outputs are still active.'
                }
            }
            if ($armAttempted -and [IO.File]::Exists("$logs\vio_arm_live.log") -and
                (Select-String -LiteralPath "$logs\vio_arm_live.log" -Pattern "^RAW_ARM_BEGIN sid=$Sid\s*$" -Quiet)) {
                try { Invoke-RawVio abort } catch { Write-Warning "Check receiver SID $Sid manually: $_" }
            }
            if ($rx -and !$rx.HasExited) { $rx.Kill() }
        }
    }
}
