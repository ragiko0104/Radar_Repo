# Offline only. Run after acquisition, outside the live receive window.
[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][ValidateSet('adc','segments')][string]$Kind,
    [Parameter(Mandatory=$true)][string]$Source,
    [Parameter(Mandatory=$true)][string]$Output,
    [Parameter(Mandatory=$true)][double]$Origin,
    [Parameter(Mandatory=$true)][double]$RefMHz,
    [Parameter(Mandatory=$true)][double]$LowMHz,
    [Parameter(Mandatory=$true)][double]$HighMHz,
    [Parameter(Mandatory=$true)][double]$ZeroMHz,
    [Parameter(Mandatory=$true)][double]$RoiLowMHz,
    [Parameter(Mandatory=$true)][double]$RoiHighMHz,
    [string]$Label='ISAR'
)
$ErrorActionPreference='Stop'
$culture=[Globalization.CultureInfo]::InvariantCulture
function ConvertTo-BenchNumber([double]$Number) {
    if([double]::IsNaN($Number) -or [double]::IsInfinity($Number)){throw 'Nonfinite setting'}
    $Number.ToString('G15',$culture)
}
$site='M:\OEO_A_200us_20261225_1236'
$profileData=Import-PowerShellDataFile -LiteralPath "$site\site.psd1"
$tools=Import-PowerShellDataFile -LiteralPath $profileData.Profile
$py=$tools.Python
$lib=Join-Path $tools.MatlabResearchLibRoot 'lib'
$raw=(Resolve-Path -LiteralPath $Source).ProviderPath
$dest=$ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output)
if(Test-Path -LiteralPath $dest){throw 'Use a new destination'}
if(-not (Test-Path -LiteralPath "$lib\+radar\ISAR_imaging.m")){throw 'Missing imaging library'}
if($HighMHz-$LowMHz -gt 1.12 -or $HighMHz-$LowMHz -lt .05 -or $HighMHz -ge 98.9 -or $LowMHz -le .1 -or
    $LowMHz -gt $RoiLowMHz -or $RoiLowMHz -ge $RoiHighMHz -or $RoiHighMHz -gt $HighMHz){throw 'Invalid image band or ROI'}
if ($Origin -lt 0 -or ($Kind -eq 'adc' -and $Origin -gt 789) -or $RefMHz -le 0 -or $RefMHz -ge 99){throw 'Origin or reference'}
if ($Kind -eq 'adc') {
    $hostLog=Join-Path (Split-Path -Parent $raw) 'rx.out'
    if (!(Test-Path -LiteralPath $hostLog) -or !(Select-String -LiteralPath $hostLog -Pattern '^PASS packets=' -Quiet)) {throw 'No verified host completion'}
}
$module=$PSScriptRoot
$clock=[Diagnostics.Stopwatch]::StartNew()
$lo=ConvertTo-BenchNumber $LowMHz
$hi=ConvertTo-BenchNumber $HighMHz
$zero=ConvertTo-BenchNumber $ZeroMHz
$start=ConvertTo-BenchNumber $Origin
$reference=ConvertTo-BenchNumber $RefMHz
$settings=[ordered]@{source=$raw;kind=$Kind;origin=$Origin;refMHz=$RefMHz;bandMHz=@($LowMHz,$HighMHz);
    zeroMHz=$ZeroMHz;roiMHz=@($RoiLowMHz,$RoiHighMHz);label=$Label;host=$env:COMPUTERNAME;started=(Get-Date -Format o)}
& $py -B -X utf8 "$module\echo.py" $Kind $raw $dest --origin $start --band (ConvertTo-BenchNumber ($LowMHz-.04)) (ConvertTo-BenchNumber ($HighMHz+.04)) --ref $reference
if ($LASTEXITCODE -ne 0) {throw 'Extraction failed. Inspect health.json if available'}
$settings.extractionSec=$clock.Elapsed.TotalSeconds
$health=Get-Content -LiteralPath "$dest\health.json" -Encoding UTF8 -Raw | ConvertFrom-Json
if ($health.whole_CPI -lt 4) {throw 'Not enough pulses for a movie'}
if ($Kind -eq 'adc' -and $health.capture_mode -eq 0) {
    & $py -B -X utf8 "$module\marker_audit.py" $raw "$dest\markers"
    if ($LASTEXITCODE -ne 0) {throw 'Single-window board or UDP fault'}
    $settings.fixedWindow=$true
    $settings.periodSamples=$health.period_samples
    $settings.remainingPulses=$health.unused_complete_pulses
} elseif ($Kind -eq 'adc') {
    & $py -B -X utf8 "$module\marker_audit.py" $raw "$dest\markers" --mat "$dest\input.mat"
    if ($LASTEXITCODE -ne 0) {throw 'Board or UDP consistency failure. Check capture and logs.'}
    $audit=Get-Content -LiteralPath "$dest\markers\audit.json" -Encoding UTF8 -Raw | ConvertFrom-Json
    $settings.missingMarkers=$audit.missing.Count
    $settings.timingOutliers=$audit.outliers.Count
    if ($audit.missing.Count -or $audit.outliers.Count) {
        Write-Warning 'Marker timing anomaly. Diagnostic images with waveform timing only. No hardware marker acceptance.'
    }
}
$settings | ConvertTo-Json | Set-Content -LiteralPath "$dest\processing.json" -Encoding UTF8
$code="addpath('"+$module.Replace("'","''")+"','"+$lib.Replace("'","''")+"');form_echo(pwd,[$lo $hi],$zero);"
$priorJava=$env:MATLAB_JAVA
try {
    $jre="$($tools.XilinxVivado)\tps\win64\jre11.0.2"
    if (!$priorJava -and (Test-Path -LiteralPath "$jre\bin\server\jvm.dll")) {$env:MATLAB_JAVA=$jre}
    $proc=Start-Process -FilePath $tools.Matlab -ArgumentList ('-wait -batch "'+$code+'"') -WorkingDirectory $dest -WindowStyle Hidden -Wait -PassThru -RedirectStandardOutput "$dest\matlab.log" -RedirectStandardError "$dest\matlab.err"
    if ($proc.ExitCode -ne 0 -or !(Test-Path -LiteralPath "$dest\mean_removed.mat")) {throw "MATLAB failed. See $dest\matlab.err"}
} finally {$env:MATLAB_JAVA=$priorJava}
$settings.matlabSec=$clock.Elapsed.TotalSeconds-$settings.extractionSec
& $py -B -X utf8 "$module\render.py" $dest --roi (ConvertTo-BenchNumber $RoiLowMHz) (ConvertTo-BenchNumber $RoiHighMHz) --label $Label
if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath "$dest\comparison.gif")) {throw 'Animation verification failed'}
$settings.totalSec=$clock.Elapsed.TotalSeconds
$settings.completed=Get-Date -Format o
$settings | ConvertTo-Json | Set-Content -LiteralPath "$dest\processing.json" -Encoding UTF8
Get-Content -LiteralPath "$dest\processing.json" -Encoding UTF8
