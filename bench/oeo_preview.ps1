#requires -Version 5.1
# Offline only. No flag enables real equipment, JTAG, UDP or VISA.
[CmdletBinding()]
param(
    [string]$TxMatlab,
    [string]$ModelFile,
    [string]$Profile,
    [ValidateRange(0,800)][double]$StartUs=0
)
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath("$PSScriptRoot\..")
$opts = @{}
$site = [IO.Path]::GetFullPath("$root\..\site.psd1")
if ([IO.File]::Exists($site)) {
    $settings = Import-PowerShellDataFile -LiteralPath $site
    foreach ($key in 'RawRoot','SessionRoot') {
        if ($settings[$key]) { $opts[$key] = $settings[$key] }
    }
    if (!$Profile) { $Profile = $settings.Profile }
}
$DryRun = $false
. "$PSScriptRoot\lib\BenchRaw.ps1"
. "$PSScriptRoot\lib\BenchOeo.ps1"
if (!$TxMatlab) { $TxMatlab = Get-OeoMirrorClient "$PSScriptRoot\raw" }
$TxMatlab = (Resolve-Path -LiteralPath $TxMatlab).ProviderPath
Assert-OeoMirrorClient $TxMatlab
if (!$ModelFile) { $ModelFile = "$TxMatlab\calibration\chassis18_H.mat" }
$ModelFile = (Resolve-Path -LiteralPath $ModelFile).ProviderPath
$priorJava = $env:MATLAB_JAVA
$priorCfg = $env:OEO_PREVIEW_ARGS
try {
    if ($Profile) {
        $opts.Profile = (Resolve-Path -LiteralPath $Profile).ProviderPath
        $p = Import-PowerShellDataFile -LiteralPath $opts.Profile
        Set-RawMatlabRuntime $p
        $matlab = $p.Matlab
    } else {
        $matlab = (Get-Command matlab.exe -CommandType Application | Select-Object -First 1).Source
    }
    $env:OEO_PREVIEW_ARGS = ConvertTo-Json -Compress -InputObject @{
        tx=$TxMatlab; model=$ModelFile; startUs=$StartUs
    }
    $batch = "q=jsondecode(getenv('OEO_PREVIEW_ARGS')); addpath(q.tx,fullfile(q.tx,'reference'),'bench/matlab','bench/tests','functions/hil'); "
    $batch += "assert(strcmpi(which('multilfm.Client'),fullfile(q.tx,'+multilfm','Client.m'))); "
    $batch += "p=run_single_lfm('preview',WidthUs=200,PeriodUs=1000,DelayUs=q.startUs,PulseCount=32,ModelFile=q.model,ReuseChassis18=true); "
    $batch += "test_oeo_waveform(q.model); c=struct('action','mock','modelFile',q.model,'leadUs',1000,'cpiCount',152,'oeo',struct('startUs',q.startUs)); "
    $batch += "r=bench_raw_capture(c); assert(p.delayWords==round(400*r.delaysUs(1)) && r.sequenceTable(2).segLoop==3299); "
    $batch += "assert(multilfm.crc32(multilfm.wordsToBytes(p.cal))==r.waveform.calibrationCrc32); disp('OEO_MIRROR_MOCK_OK');"
    & $matlab -wait -sd $root -batch $batch
    if ($LASTEXITCODE -ne 0) { throw 'MATLAB Mirror preview failed' }
    & "$PSScriptRoot\exp.ps1" oeo run -DryRun -TxMatlab $TxMatlab -ModelFile $ModelFile -StartUs $StartUs @opts
    Write-Host 'OEO_MIRROR_OFFLINE_OK (no equipment)'
} finally {
    $env:MATLAB_JAVA = $priorJava
    $env:OEO_PREVIEW_ARGS = $priorCfg
}
