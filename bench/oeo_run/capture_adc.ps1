param(
    [Parameter(Mandatory=$true)][int64]$Sid,
    [Parameter(Mandatory=$true)][int]$Job,
    [Parameter(Mandatory=$true)][ValidateRange(0,789)][double]$DelayUs,
    [Parameter(Mandatory=$true)][ValidateSet(6,156,157)][int]$Frames,
    [switch]$SingleWindow,
    [string]$ReleaseDir,
    [switch]$Live
)
if (-not $Live) {throw 'Live bench operation requires -Live and an armed, matched receiver'}
if ($Job -lt 1 -or $Sid -lt 1 -or [Math]::Abs($DelayUs*400-[Math]::Round($DelayUs*400)) -gt 1e-5) {throw 'Argument range'}
if ($Frames -eq 156 -and !$SingleWindow) {throw 'Exactly 5 seconds requires -SingleWindow'}
$Samples = if ($Frames -eq 156){1000000000}else{6406656*$Frames}
$mode = if ($SingleWindow){0}else{2}
$expected = if ($SingleWindow){$Samples}else{0}
$Delay = $DelayUs.ToString([cultureinfo]::InvariantCulture)
$Width = '196.32125'
$N = 32
$runFolder=(Get-Location).ProviderPath
if ($runFolder -eq $PSScriptRoot -or (Test-Path -LiteralPath (Join-Path $runFolder ('step{0:D2}.txt' -f $Job)))) {throw 'Use a new session directory/job'}
$ram=if ($Samples -gt 100000000){2304}else{144}
if ((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory -lt 9000000) {throw 'Insufficient memory'}
$ErrorActionPreference='Stop'
$siteDir='M:\OEO_A_200us_20261225_1236'
$b=Import-PowerShellDataFile -LiteralPath "$siteDir\site.psd1"
$p=Import-PowerShellDataFile -LiteralPath $b.Profile
$folder=Join-Path $runFolder "s$Sid"
$null=New-Item -ItemType Directory -Path $folder
$release="$($b.RawRoot)\release_r2"
if ($ReleaseDir) { $release=(Resolve-Path -LiteralPath $ReleaseDir).ProviderPath }
$cmd="$release\raw_rx.exe"
foreach ($f in @($cmd,"$release\pl_udp_raw_adc.ltx")) {
    if (-not (Test-Path -LiteralPath $f -PathType Leaf)) {throw "Missing $f"}
}
$log="$folder\rx.out"
if (Get-NetUDPEndpoint -LocalPort 12001 -ErrorAction SilentlyContinue) {throw 'UDP port occupied'}
if ((Get-NetIPInterface -InterfaceIndex 2 -AddressFamily IPv4).NlMtu -lt 8076) {throw 'MTU mismatch'}
Get-NetAdapterStatistics -Name (Get-NetAdapter -InterfaceIndex 2).Name | ConvertTo-Json > "$folder\netBefore.json"
$rx=Start-Process -FilePath $cmd -ArgumentList @("$Sid","$expected","$ram",'rx','192.168.10.100','192.168.10.2') -WorkingDirectory $folder -PassThru -WindowStyle Hidden -RedirectStandardOutput $log -RedirectStandardError "$folder\rx.err"
$null=$rx.Handle
try {
    for($i=0; $i -lt 100; $i++) {
        if($rx.HasExited) {throw 'Receiver exited early'}
        if((Test-Path $log) -and (Get-Content -Raw -LiteralPath $log) -match "READY session=$Sid port=12001") {break}
        Start-Sleep -Milliseconds 100
    }
    if ($i -ge 100) {throw 'No receiver READY'}
    Get-Content -LiteralPath $log
    Set-Location -LiteralPath $folder
    & $p.Vivado -mode batch -nolog -nojournal -source "$PSScriptRoot\cpi32.tcl" -tclargs "$PSScriptRoot\runtime\raw_vio.tcl" "$PSScriptRoot\runtime\raw_adc_arm.tcl" "$release\pl_udp_raw_adc.ltx" "$Sid" "$Samples" "$Job" "$Delay" "$Width" "$N" "$mode" 2>&1 | ForEach-Object {"$_"} | Tee-Object -FilePath "$folder\board.log" | Where-Object {$_ -match '^(BEFORE |PRECHECK |FINISH |CPI32_|LIVE_ARM |ARMED |WAITING |ABORTED |ERROR:)'}
    $code=$LASTEXITCODE
    if($code -ne 0) {
        if ((Get-Content -Raw -LiteralPath "$folder\board.log") -match 'CPI32_FAILED: Wrong (sample|marker) count') {
            $null = $rx.WaitForExit(45000)
            Get-Content -LiteralPath $log
        }
        throw "Board failed $code"
    }
    if (!$rx.WaitForExit(90000)) {throw 'No receiver completion'}
    Get-Content -LiteralPath $log
    if ($rx.ExitCode -ne 0 -or (Get-Content -LiteralPath $log -Raw) -notmatch 'PASS packets=') {throw 'Host verification failed'}
    if ((Get-Content -LiteralPath "$folder\board.log" -Raw) -notmatch "CPI32_BOARD_OK $Sid") {throw 'VIO did not report success'}
    Get-Content -LiteralPath "$folder\rx\capture.json"
    Write-Output "SESSION_OK $Sid"
} finally {
    Set-Location -LiteralPath $runFolder
    if (!$rx.HasExited) {$rx.Kill(); $null=$rx.WaitForExit(3000)}
    Get-Content -LiteralPath "$folder\rx.err" -ErrorAction SilentlyContinue
    Get-NetAdapterStatistics -Name (Get-NetAdapter -InterfaceIndex 2).Name | ConvertTo-Json > "$folder\netAfter.json"
}
