Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$utf8 = [System.Text.UTF8Encoding]::new($false)

function Get-BenchUdpPortOwners {
    param([int[]]$Ports = @(12000,12001,12002))
    Get-NetUDPEndpoint -ErrorAction Stop | Where-Object { $_.LocalPort -in $Ports } |
        Select-Object LocalAddress, LocalPort, OwningProcess
}

function Read-ProcessRecords {
    param([string]$Session)
    $path = "$Session\procs.json"
    if ([IO.File]::Exists($path)) {
        foreach ($record in (ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($path,$utf8)))) {
            $record
        }
    }
}

function Test-ProcessIdentity {
    param($Record, [Diagnostics.Process]$Process)
    $start = [DateTimeOffset]::Parse($Record.start_time_utc,[cultureinfo]::InvariantCulture).UtcDateTime
    return $Record.pid -eq $Process.Id -and
        [math]::Abs(($Process.StartTime.ToUniversalTime() - $start).TotalSeconds) -le 2
}

function Get-BenchManagedProcesses {
    param([string]$Session, [string]$Service = 'all')
    foreach ($record in Read-ProcessRecords $Session) {
        if ($Service -ne 'all' -and $record.service -ne $Service) { continue }
        $proc = Get-Process -Id $record.pid -ErrorAction SilentlyContinue
        $state = if (!$proc) { 'exited' }
                 elseif (Test-ProcessIdentity $record $proc) { 'running' }
                 else { 'identity_mismatch' }
        $record | Add-Member -NotePropertyName state -NotePropertyValue $state -PassThru
    }
}

function Get-ViewerWorker {
    param($Record, [Diagnostics.Process]$Parent)
    # The Python viewer spawns one multiprocessing worker even with --no-gui.
    if ($Record.service -ne 'receiver' -or
        [IO.Path]::GetFileName($Record.arguments[0]) -ne 'hrrp_realtime_isar_viewer.py') { return }
    $children = Get-CimInstance Win32_Process -Filter "ParentProcessId=$($Parent.Id)"
    foreach ($child in $children) {
        if ($child.ExecutablePath -ne $Parent.Path -or $child.CommandLine -notmatch '--multiprocessing-fork' -or
            $child.CommandLine -notmatch "\bparent_pid=$($Parent.Id)\b") { continue }
        $worker = Get-Process -Id $child.ProcessId -ErrorAction SilentlyContinue
        if (!$worker) { continue }
        [void]$worker.Handle
        if ($worker.StartTime -ge $Parent.StartTime -and
            [math]::Abs(($worker.StartTime.ToUniversalTime() - $child.CreationDate.ToUniversalTime()).TotalSeconds) -le 2) {
            $worker
        }
    }
}

function Get-AwgWorker {
    param($Record,[Diagnostics.Process]$Parent)
    # On Windows the MATLAB launcher may keep a separate bin\win64 worker.
    if ($Record.service -ne 'awg' -or [IO.Path]::GetFileName($Record.executable) -ne 'matlab.exe') { return }
    $bin = [IO.Path]::GetDirectoryName($Record.executable)
    foreach ($child in Get-CimInstance Win32_Process -Filter "ParentProcessId=$($Parent.Id)") {
        if ($child.ExecutablePath -notin $Record.executable,"$bin\win64\MATLAB.exe") { continue }
        $worker = Get-Process -Id $child.ProcessId -ErrorAction SilentlyContinue
        if (!$worker) { continue }
        [void]$worker.Handle
        if ($worker.StartTime -lt $Parent.StartTime -or $worker.Path -ne $child.ExecutablePath -or
            [math]::Abs(($worker.StartTime.ToUniversalTime()-$child.CreationDate.ToUniversalTime()).TotalSeconds) -gt 2) { continue }
        Get-AwgWorker $Record $worker
        $worker
    }
}

function Start-DetachedAwg {
    param([hashtable]$Launch)
    # Win32_Process.Create runs the log pump outside the SSH session job.
    # Marshal launch parameters as data, never as executable PowerShell.
    $json = ConvertTo-Json -InputObject $Launch -Compress
    $worker = {
        param($Options)
        $ErrorActionPreference = 'Stop'
        $params = @{}
        foreach ($property in $Options.PSObject.Properties) { $params[$property.Name] = $property.Value }
        try {
            if ($params.ContainsKey('CachePidFile')) {
                $ready = $params.CachePidFile
                $params.Remove('CachePidFile')
                $process = Start-Process @params
                $process.PriorityClass = 'BelowNormal'
                [IO.File]::WriteAllText("$ready.tmp",[string]$process.Id)
                [IO.File]::Move("$ready.tmp",$ready)
                $process.WaitForExit()
            } else {
                $process = Start-Process @params -Wait
            }
            exit $process.ExitCode
        } catch {
            if ($ready -and $process -and !$process.HasExited) { [IO.File]::WriteAllText("$($params.WorkingDirectory)\.cache.stop",'stop') }
            [IO.File]::AppendAllText($params.RedirectStandardError,$_.Exception.Message)
            exit 1
        }
    }
    $script = "& { $worker } (ConvertFrom-Json -InputObject '$($json.Replace("'","''"))')"
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($script))
    $command = '"{0}\powershell.exe" -NoProfile -NonInteractive -WindowStyle Hidden -EncodedCommand {1}' -f $PSHOME,$encoded
    $created = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{
        CommandLine=$command; CurrentDirectory=$Launch.WorkingDirectory
    }
    if ($created.ReturnValue -ne 0) { throw "Detached AWG launch failed: $($created.ReturnValue)" }
    $proc = Get-Process -Id $created.ProcessId -ErrorAction Stop
    # Keep StartTime available to the caller even if the log pump exits early.
    [void]$proc.Handle
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $ready = if ($Launch.ContainsKey('CachePidFile')) { $Launch.CachePidFile } else { $Launch.RedirectStandardOutput }
    while (![IO.File]::Exists($ready)) {
        $remainingMs = 5000 - $timer.ElapsedMilliseconds
        if ($remainingMs -le 0 -or $proc.WaitForExit([Math]::Min(100,$remainingMs))) { break }
    }
    $proc
}

function Start-BenchCacheProcess {
    param([hashtable]$Launch)
    $Launch.CachePidFile = $Launch.RedirectStandardOutput + '.pid'
    $pump = Start-DetachedAwg $Launch
    if (![IO.File]::Exists($Launch.CachePidFile)) {
        [IO.File]::WriteAllText("$($Launch.WorkingDirectory)\.cache.stop",'stop')
        throw "Cache launcher PID $($pump.Id) did not report MATLAB PID. Check $($Launch.RedirectStandardError)"
    }
    Get-Process -Id ([int][IO.File]::ReadAllText($Launch.CachePidFile)) -ErrorAction Stop
}

function Stop-BenchManagedProcess {
    param([string]$Session, [string]$Service = 'all', [switch]$DryRun)
    foreach ($record in Read-ProcessRecords $Session) {
        if ($Service -ne 'all' -and $record.service -ne $Service) { continue }
        $proc = Get-Process -Id $record.pid -ErrorAction SilentlyContinue
        if (!$proc) { continue }
        # Keep the handle open from identity check through termination.
        [void]$proc.Handle
        if (!(Test-ProcessIdentity $record $proc) -or $proc.Id -eq $PID) {
            throw "PID/StartTime mismatch, refusing stop: $($record.service) PID $($record.pid)"
        }
        if (!$DryRun) {
            $workers = @(Get-ViewerWorker $record $proc)
            $workers += @(Get-AwgWorker $record $proc)
            $proc.Kill()
            foreach ($worker in $workers) {
                if (!$worker.HasExited) { $worker.Kill() }
            }
            if (!$proc.WaitForExit(5000)) { throw "Stop timeout: $($proc.Id)" }
        }
    }
}

function Join-BenchArguments {
    param([string[]]$Arguments)
    # Start-Process joins arrays with spaces in Windows PowerShell 5.1.
    $parts = foreach ($item in $Arguments) {
        if ($item -match '[\r\n"]') { throw "Unexpected quote or newline: $item" }
        if (!$item -or $item -match '\s') { '"' + ($item -replace '(\\+)$','$1$1') + '"' }
        else { $item }
    }
    $parts -join ' '
}

function Start-BenchManagedProcess {
    param([string]$Session, [ValidateSet('receiver','relay','awg')][string]$Service,
          [string]$Executable, [string[]]$Arguments)
    $records = @(Read-ProcessRecords $Session)
    if (Get-BenchManagedProcesses $Session $Service | Where-Object state -ne 'exited') {
        throw "Already managed: $Service"
    }
    [void][IO.Directory]::CreateDirectory("$Session\logs")
    $base = "$Session\logs\$($Service)_$(Get-Date -Format yyyyMMdd_HHmmssfff)"
    $launch = @{
        FilePath=$Executable; ArgumentList=(Join-BenchArguments $Arguments)
        WorkingDirectory=$Session; PassThru=$true; WindowStyle='Hidden'
        RedirectStandardOutput="$base.stdout.log"; RedirectStandardError="$base.stderr.log"
    }
    if ($Service -eq 'awg' -and ($env:SSH_CONNECTION -or $env:SSH_CLIENT) -and
        [IO.Path]::GetFileName($Executable) -eq 'matlab.exe') {
        $proc = Start-DetachedAwg $launch
    } else { $proc = Start-Process @launch }
    try {
        $record = [pscustomobject]@{
            service=$Service; pid=$proc.Id; start_time_utc=$proc.StartTime.ToUniversalTime().ToString('o')
            executable=$Executable; arguments=$Arguments
            stdout_log=$launch.RedirectStandardOutput; stderr_log=$launch.RedirectStandardError
        }
        $records = @($records | Where-Object service -ne $Service) + @($record)
        $json = ConvertTo-Json -InputObject $records -Depth 6
        [IO.File]::WriteAllText("$Session\procs.json",$json,$utf8)
        $record
    } catch {
        if (!$proc.HasExited) { $proc.Kill() }
        throw
    }
}

Export-ModuleMember -Function *-Bench*
