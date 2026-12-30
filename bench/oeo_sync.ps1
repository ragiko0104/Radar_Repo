#requires -Version 5.1
# Standalone OEO 1 ms test. Default mock and file never open a VISA session.
[CmdletBinding()]
param(
    [ValidateSet('mock','file','scope','joint','marker','stop')][string]$Mode='mock',
    [ValidateRange(2,64)][int]$Shots=8,
    [ValidateRange(0,600)][double]$SpanSec=5.2,
    [string]$InputDir,
    [string]$OutputRoot,
    [string]$Profile,
    [switch]$Isolated
)
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath("$PSScriptRoot\..")
$Mode=$Mode.ToLowerInvariant()
if ($Mode -in 'joint','marker' -and !$Isolated) {throw 'Isolate CH3+ from B12 and CH4 from C14, then confirm AWG replacement with -Isolated.'}
if ($Mode -eq 'file') {
    if (!$InputDir -or !(Test-Path -LiteralPath "$InputDir\survey.mat" -PathType Leaf)) {throw 'Use -InputDir with an original capture folder.'}
    $InputDir=(Resolve-Path -LiteralPath $InputDir).ProviderPath
}
if (!$OutputRoot) { $OutputRoot="$root\results" }
$OutputRoot=$ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputRoot)
$site=[IO.Path]::GetFullPath("$root\..\site.psd1")
if (!$Profile -and [IO.File]::Exists($site)) { $Profile=(Import-PowerShellDataFile -LiteralPath $site).Profile }
if ($Profile) {
    $p=Import-PowerShellDataFile -LiteralPath $Profile
    $matlab=$p.Matlab
    $jre="$($p.XilinxVivado)\tps\win64\jre11.0.2"
    $awg=$p.AwgIp
    $dso=$p.UxrIp
} else {
    $matlab=(Get-Command matlab.exe -CommandType Application | Select-Object -First 1).Source
    $awg='192.168.1.4'
    $dso='192.168.1.3'
    $jre=''
}
if ($Mode -notin 'mock','file' -and ($awg -ne '192.168.1.4' -or $dso -ne '192.168.1.3')) {throw 'Confirm site profile addresses before live use.'}
$settings=@{mode=$Mode;shots=$Shots;span=$SpanSec;inputDir="$InputDir";outputRoot=$OutputRoot
    awgIp=$awg;dsoIp=$dso;isolated=[bool]$Isolated}
$priorConfig=$env:OEO_SYNC_ARGS
$priorJava=$env:MATLAB_JAVA
try {
    if (!$env:MATLAB_JAVA -and $matlab -like '*Matlab2026b*' -and $jre -and [IO.File]::Exists("$jre\bin\server\jvm.dll")) {
        $env:MATLAB_JAVA=$jre
    }
    $env:OEO_SYNC_ARGS=ConvertTo-Json -InputObject $settings -Compress
    $batch="a=jsondecode(getenv('OEO_SYNC_ARGS')); oeoMode=a.mode; oeoInputDir=a.inputDir; oeoOutputRoot=a.outputRoot; "
    $batch+="oeoAwgIp=a.awgIp; oeoDsoIp=a.dsoIp; oeoShots=a.shots; oeoSpanSec=a.span; oeoShow=false; oeoIsolated=a.isolated; "
    $batch+="run('code/hil_oeo_live_debug.m');"
    Write-Host "OEO_SYNC mode=$Mode AWG=$awg DSO=$dso output=$OutputRoot"
    & $matlab -wait -sd $root -batch $batch
    if ($LASTEXITCODE -ne 0) {throw "MATLAB failed. Mode=$Mode. Check the latest log and any active outputs."}
} finally {
    $env:OEO_SYNC_ARGS=$priorConfig
    $env:MATLAB_JAVA=$priorJava
}
