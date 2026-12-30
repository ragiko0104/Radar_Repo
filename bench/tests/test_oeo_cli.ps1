#requires -Version 5.1
# No device access. The CLI is only called with -DryRun. Two local PowerShell
# children stand in for MATLAB and raw_rx in the subsequent coordination test.
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$bench = [IO.Path]::GetFullPath("$PSScriptRoot\..")
$root = "$env:TEMP\oeo test $([guid]::NewGuid().ToString('N'))"
$cli = "$bench\exp.ps1"
$Sid = 1798094005515L
function Require-Result($ok, $message) { if (!$ok) { throw $message } }
$preview=(& $cli oeo run -SessionRoot $root -StartUs 35.1675 -DryRun 6>&1 | Out-String -Width 4096)
foreach ($word in 'OEO_TX_MATLAB=','reuseChassis18=1','calibrationUs=100','shape=off','mode=cyclicBurst','pulseUs=200','priUs=1000','rfGHz=12-18','adcSamplesPerPulse=40000','edges=153','samples=1003200000','arm_live','152 1000','oeo_review.py','35.1675') {
    Require-Result ($preview.Contains($word)) "Missing $word"
}
$override = "$root\Mirror Client"
$previewTx = (& $cli oeo run -SessionRoot $root -DryRun -TxMatlab $override 6>&1 | Out-String -Width 4096)
Require-Result ($previewTx.Contains("OEO_MODEL=$override\calibration\chassis18_H.mat")) 'Wrong model root'
$stopTx = (& $cli oeo stop -SessionRoot $root -RawRoot "$root\raw" -TxMatlab $override -DryRun 6>&1 | Out-String -Width 4096)
Require-Result ($stopTx.Contains("OEO_TX_MATLAB=$override") -and $stopTx.Contains('oeo_stop')) 'Wrong stop client'
$boundary=(& $cli oeo run -SessionRoot $root -StartUs 800 -DryRun 6>&1 | Out-String -Width 4096)
Require-Result ($boundary.Contains('pulseUs=200')) 'Upper limit failed'
$rejected=$false
try { & $cli oeo run -SessionRoot $root -StartUs 800.0001 -DryRun }
catch [Management.Automation.ParameterBindingException] { $rejected=$true }
catch { if ($_.Exception.Message -ne 'StartUs outside 0..800') { throw }; $rejected=$true }
Require-Result $rejected 'Accepted StartUs above 800'
Require-Result (!(Test-Path $root)) 'Preview wrote to disk'
Import-Module "$bench\lib\BenchCommon.psm1" -DisableNameChecking
Import-Module "$bench\lib\BenchProcess.psm1" -DisableNameChecking
. "$bench\lib\BenchRaw.ps1"
. "$bench\lib\BenchOeo.ps1"
$DryRun = $false
$client = Get-OeoMirrorClient "$bench\raw"
Assert-OeoMirrorClient $client
Require-Result ($preview.Contains("OEO_TX_MATLAB=$client")) 'Wrong default Mirror client'
$Oeo = @{startUs=35.1675}
function Read-Host { param($Prompt); $script:answers.Dequeue() }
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
[IO.File]::WriteAllText("$pwd\tuning.txt","1798094005515 tune")
$step = 1
for ($i = 0; $i -lt 200; $i++) {
    if (Test-Path cancel.txt) { [IO.File]::WriteAllText("$pwd\stopped.txt","1798094005515"); exit 0 }
    if (Test-Path "request_$step.json") {
        $q=Get-Content "request_$step.json" -Raw | ConvertFrom-Json
        if ($q.sid -ne '1798094005515') { exit 4 }
        if ($step -eq 1 -and ($q.op -ne 'tune' -or $q.startUs -ne 20.125)) { exit 5 }
        if ($step -eq 2 -and $q.op -eq 'freeze') { [IO.File]::WriteAllText("$pwd\tx_ready.txt","1798094005515") }
        [IO.File]::WriteAllText("$pwd\request_$step.ack","1798094005515 ok")
        $step++
    }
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
    if ($file -eq 'MOCK_VERIFY') { return 'OEO_TRANSPORT_OK mock' }
    Require-Result ($file -eq 'MOCK_VIO') "Unexpected tool $file"
    if ($argv -contains 'arm_live') {
        Require-Result (!(Test-Path "$Session\rx_armed.txt")) 'Premature release'
        if ($rejectArm) { throw 'Mock receiver refused arm' }
        return "RAW_ARMED sid=$Sid" + [Environment]::NewLine + 'RAW_VIO_OK'
    }
    Require-Result ($argv -contains 'finish' -and (Test-Path "$Session\tx_done.txt")) 'Missing TX completion'
    return 'RAW_VIO_OK'
}
foreach ($scenario in 'quit','reject','ok') {
    $rejectArm = $scenario -eq 'reject'
    $script:answers=[Collections.Queue]::new()
    $script:answers.Enqueue('800.0025')
    $script:answers.Enqueue('20.125')
    if ($scenario -eq 'quit') { $script:answers.Enqueue('quit') } else { $script:answers.Enqueue('capture') }
    $Session = "$root\$scenario"
    $logs = "$Session\logs"
    [void][IO.Directory]::CreateDirectory($logs)
    $failed = $false
    try { Invoke-OeoStream } catch {
        if (!$rejectArm -or $_.Exception.Message -ne 'Mock receiver refused arm') { throw }
        $failed = $true
    }
    Require-Result ($failed -eq $rejectArm) 'Wrong status'
    Require-Result ((Test-Path "$Session\cancel.txt") -eq ($scenario -ne 'ok')) 'Wrong cancellation'
    Require-Result ((Test-Path "$Session\rx_armed.txt") -eq ($scenario -eq 'ok')) 'Wrong trigger release'
    Require-Result ((Test-Path "$Session\OEO_TRANSPORT_OK.txt") -eq ($scenario -eq 'ok')) 'Wrong result'
}
Write-Host "OEO_CLI_TEST_OK $root"
