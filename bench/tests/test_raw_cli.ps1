#requires -Version 5.1
# No device access. The CLI is only called with -DryRun. Two local PowerShell
# children stand in for MATLAB and raw_rx in the subsequent coordination test.
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$bench = [IO.Path]::GetFullPath("$PSScriptRoot\..")
$root = "$env:TEMP\raw test $([guid]::NewGuid().ToString('N'))"
$cli = "$bench\exp.ps1"
$Sid = 1798094005515L
function Require-Result($ok, $message) { if (!$ok) { throw $message } }
foreach ($op in 'prepare','status','boot','stop','abort','verify','run') {
    $opts = @{SessionRoot=$root; DryRun=$true}
    if ($op -eq 'verify') { $opts.Session = "$root\earlier" }
    if ($op -eq 'abort') { $opts.Sid = $Sid }
    if ($op -eq 'run') { $opts.Sid = $Sid; $opts.ColdBoot = $true }
    $preview = (& $cli raw $op @opts 6>&1 | Out-String -Width 4096)
    Require-Result ($preview -notmatch 'COM23|47DRCOUNT|rv_hrrp_host_relay') "Unexpected device for $op"
    if ($op -eq 'run') {
        foreach ($text in '47DRHRRP0002A','raw_adc_init.elf','bench_raw_capture',
            'raw_rx.exe 1798094005515 0 2304 rx 192.168.10.100 192.168.10.2',
            'raw-batch arm','raw-batch finish','check_151.py') {
            Require-Result ($preview.Contains($text)) "Missing $text"
        }
    }
}
foreach ($op in 'abort','verify','unknown') {
    $failed = $false
    try { & $cli raw $op -DryRun -SessionRoot $root } catch { $failed = $true }
    Require-Result $failed "Should reject $op"
}
Require-Result (![IO.Directory]::Exists($root)) 'DryRun wrote a directory'
Import-Module "$bench\lib\BenchCommon.psm1" -DisableNameChecking
Import-Module "$bench\lib\BenchProcess.psm1" -DisableNameChecking
. "$bench\lib\BenchRaw.ps1"
$p = Import-BenchProfile "$bench\profiles\amd495_default.psd1"
$p.Matlab = 'MOCK_TX'
$p.Vivado = 'MOCK_VIO'
$p.Python = 'MOCK_VERIFY'
$release = $RawRoot = $rawTools = $stem = $ModelFile = $TxMatlab = 'MOCK'
$SubCommand = 'run'
$DryRun = $false
function Start-Process {
    param($FilePath,$ArgumentList,$WorkingDirectory,[switch]$PassThru,$WindowStyle,
        $RedirectStandardOutput,$RedirectStandardError)
    if ($FilePath -eq 'MOCK_TX') {
        $code = @'
[IO.File]::WriteAllText("$pwd\tx_ready.txt","1798094005515")
for ($i = 0; $i -lt 200; $i++) {
    if (Test-Path cancel.txt) { exit 1 }
    if (Test-Path rx_armed.txt) {
        if ((Get-Content rx_armed.txt) -ne '1798094005515') { exit 2 }
        Copy-Item -LiteralPath tx_ready.txt -Destination tx_done.txt
        exit 0
    }
    Start-Sleep -Milliseconds 50
}
exit 3
'@
    } elseif ($FilePath -eq 'MOCK\raw_rx.exe') {
        $code = @'
if (!(Test-Path tx_ready.txt)) { exit 4 }
Write-Output "READY session=1798094005515 port=12001"
for ($i = 0; $i -lt 200; $i++) {
    if (Test-Path tx_done.txt) { Write-Output "PASS packets=250814"; exit 0 }
    Start-Sleep -Milliseconds 50
}
exit 5
'@
    } else { throw "Unexpected child $FilePath" }
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($code))
    $PSBoundParameters.FilePath = "$PSHOME\powershell.exe"
    $PSBoundParameters.ArgumentList = "-NoProfile -NonInteractive -EncodedCommand $encoded"
    Microsoft.PowerShell.Management\Start-Process @PSBoundParameters
}
function Invoke-Tool($file,$argv,$log) {
    if ($file -eq 'MOCK_VERIFY') { return 'RX_FILE_PASS mock' }
    Require-Result ($file -eq 'MOCK_VIO') "Unexpected tool $file"
    if ($argv -contains 'arm') {
        Require-Result (!(Test-Path "$Session\rx_armed.txt")) 'Premature release'
        if ($rejectArm) { throw 'Mock receiver refused arm' }
        return "RAW_ARMED sid=$Sid" + [Environment]::NewLine + 'RAW_VIO_OK'
    }
    Require-Result ($argv -contains 'finish' -and (Test-Path "$Session\tx_done.txt")) 'Missing TX completion'
    return 'RAW_VIO_OK'
}
foreach ($rejectArm in $true,$false) {
    $Session = "$root\reject_$rejectArm"
    $logs = "$Session\logs"
    [void][IO.Directory]::CreateDirectory($logs)
    $failed = $false
    try { Invoke-RawStream } catch {
        if (!$rejectArm -or $_.Exception.Message -ne 'Mock receiver refused arm') { throw }
        $failed = $true
    }
    Require-Result ($failed -eq $rejectArm) 'Wrong status'
    Require-Result ((Test-Path "$Session\cancel.txt") -eq $rejectArm) 'Wrong cancellation'
    Require-Result ((Test-Path "$Session\rx_armed.txt") -ne $rejectArm) 'Wrong trigger release'
    Require-Result ((Test-Path "$Session\RAW_PASS.txt") -ne $rejectArm) 'Wrong result'
}
Write-Host "RAW_CLI_TEST_PASS $root"
