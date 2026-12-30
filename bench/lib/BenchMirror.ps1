# File-only workflow. No DDS transport, instrument, AWG or session_live calls.
function Invoke-MirrorExperiment {
    param($Options)
    $source = 'TxMatlab ModelFile StartUs AuxStartUs AuxStopUs ProbeGain MaxAuxGain'
    $saved = 'Session CaptureManifest'
    $valid = @{prepare=$source;simulate=$source;calibrate=$saved;verify=$saved}
    if (!$SubCommand -or !$valid.ContainsKey($SubCommand)) { throw 'Use exp.ps1 help mirror' }
    $keys = ("Command SubCommand SessionRoot Profile DryRun Verbose Debug ErrorAction " + $valid[$SubCommand]) -split ' '
    foreach ($key in $Options.Keys) { if ($key -notin $keys) { throw "Invalid -$key for mirror $SubCommand" } }
    $p = Import-BenchProfile $Profile
    if (!$Options.ContainsKey('Profile') -and ![IO.File]::Exists($p.Matlab)) {
        $hostMatlab = Get-Command matlab.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($hostMatlab) { $p.Matlab = $hostMatlab.Source }
    }
    Set-RawMatlabRuntime $p
    $root = [IO.Path]::GetFullPath("$PSScriptRoot\..\..")
    if (!$SessionRoot) { $SessionRoot = "$root\results\lo_mirror" }
    $stamp = (Get-Date -Format yyyyMMdd_HHmmssfff) + '_' + [guid]::NewGuid().ToString('N').Substring(0,8)
    $folder = "$(Get-BenchPath $SessionRoot)\mirror_$($SubCommand)_$stamp"
    $config = @{action=$SubCommand;sessionDir=$folder}
    if ($SubCommand -in 'prepare','simulate') {
        if (!($ProbeGain -gt 0 -and $MaxAuxGain -ge $ProbeGain -and $MaxAuxGain -le 1)) {
            throw 'Require 0 < ProbeGain <= MaxAuxGain <= 1'
        }
        if (!($AuxStartUs -ge 45.70 -and $AuxStartUs -le 46.08 -and $AuxStopUs -ge 46.42 -and $AuxStopUs -le 46.6666)) {
            throw 'Auxiliary window must cover the fitting region and precede the 14.8 GHz seam'
        }
        if (!$TxMatlab) {
            $TxMatlab = "$($p.DdsRoot)\MATLAB"
            if ([IO.File]::Exists("$root\bench\raw\tx\+multilfm\compileChassis18.m")) {
                $TxMatlab = "$root\bench\raw\tx"
            }
        }
        if (!$ModelFile) { $ModelFile = "$($p.DdsRoot)\build\compress_20261207_232359\chassis18_H.mat" }
        $config.txMatlab = Get-BenchPath $TxMatlab
        $config.modelFile = if ($ModelFile -eq 'unity' -and $SubCommand -eq 'simulate') { 'unity' } else { Get-BenchPath $ModelFile }
        Assert-RawFiles @("$($config.txMatlab)\+multilfm\compileChassis18.m","$($config.txMatlab)\+multilfm\compileDac.m")
        if ($config.modelFile -ne 'unity') { Assert-RawFiles @($config.modelFile) }
        $config.startUs = $StartUs
        $config.auxStartUs = $AuxStartUs
        $config.auxStopUs = $AuxStopUs
        $config.probeGain = $ProbeGain
        $config.maxAuxGain = $MaxAuxGain
    } else {
        if (!$Session -or !$CaptureManifest) { throw 'Specify -Session and -CaptureManifest' }
        $config.sourceDir = Get-BenchPath $Session
        $config.manifest = Get-BenchPath $CaptureManifest
        $src = if ($SubCommand -eq 'calibrate') { 'probes.mat' } else { 'correction.mat' }
        Assert-RawFiles @("$($config.sourceDir)\$src",$config.manifest)
    }
    if (!$DryRun) {
        Assert-BenchArchiveSafe $folder
        if (Test-Path -LiteralPath $folder) { throw 'Choose a new mirror session' }
    }
    $argv = @('-wait') + @(Get-BenchMatlabArguments $p $folder bench_mirror $config -DryRun:$DryRun)
    Write-Output "MIRROR_SESSION=$folder"
    $out = Invoke-Tool $p.Matlab $argv "$folder\logs\mirror_$stamp.log"
    if (!$DryRun -and $out -notmatch "(?m)^MIRROR_OK $SubCommand\s*$") { throw 'Mirror action did not complete' }
}
