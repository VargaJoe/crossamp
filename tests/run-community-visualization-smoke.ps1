param(
    [string]$Flutter,
    [string]$Python,
    [string]$OpenSsl,
    [string]$FixtureEncoder,
    [string]$ExternalPresetManifest,
    [ValidateRange(1, 600)][int]$TimeoutSeconds = 240
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$root = Join-Path $repo 'build/community-validation'
$release = Join-Path $repo 'build/windows/x64/runner/Release'
$application = Join-Path $release 'cross_amp.exe'
$renderer = Join-Path $release 'crossamp_visualizer.exe'
$reportPath = Join-Path $root 'smoke.json'
$restartReportPath = Join-Path $root 'restart-smoke.json'
$phasePath = Join-Path $root 'phase.json'
$telemetryPath = Join-Path $root 'telemetry.json'
if (-not $FixtureEncoder) { throw 'Pass -FixtureEncoder <full FFmpeg with lavfi/libmp3lame/libvorbis>; the bundled decoder is audio-decode-only.' }
$ffmpeg = (Resolve-Path -LiteralPath $FixtureEncoder).Path
$fixtureScript = Join-Path $PSScriptRoot 'remote_fixture_server.py'
$servers = [System.Collections.Generic.List[object]]::new()
$helpers = @{}
$helperIds = [System.Collections.Generic.HashSet[int]]::new()
$samples = [System.Collections.Generic.List[object]]::new()
$cpuPrevious = @{}
$cleanupErrors = [System.Collections.Generic.List[string]]::new()
$app = $null
$applications = [System.Collections.Generic.List[object]]::new()
$buildAttempted = $false
$mainExitedNaturally = $false
$normalReleaseRestored = $null
$failure = $null
$lastPhase = 'startup'
$gpuStatus = [ordered]@{ available = $null; counter = '\GPU Engine(*)\Utilization Percentage'; error = $null }
$lifecycle = [ordered]@{ helperPids = @(); runs = @(); aliveAfterMainExit = @(); allGoneBeforeCleanup = $false; allGoneAfterCleanup = $false }
$previousEnvironment = @{}
foreach ($name in @('CROSSAMP_CA_FILE', 'CROSSAMP_STATE_DIR')) {
    $previousEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
}

function Resolve-Tool([string]$Requested, [string]$Name) {
    if ($Requested) {
        if (-not (Test-Path -LiteralPath $Requested -PathType Leaf)) { throw "Tool not found: $Requested" }
        return [IO.Path]::GetFullPath($Requested)
    }
    $command = Get-Command $Name -ErrorAction SilentlyContinue
    if ($command) { return $command.Source }
    throw "Required tool not found: $Name. Add it to PATH or pass its executable path with the corresponding tool parameter."
}

function Invoke-Logged([string]$Executable, [string[]]$Arguments, [string]$Log) {
    & $Executable @Arguments *>> $Log
    if ($LASTEXITCODE -ne 0) { throw "$([IO.Path]::GetFileName($Executable)) failed ($LASTEXITCODE); see $Log" }
}

function Process-Identity($Process, [string]$ExpectedPath) {
    # Keep the original kernel handle: it identifies this process even if its PID is
    # later reused. A fresh Get-Process lookup can also have no Path during startup.
    $handle = $Process.Handle
    if ($handle -eq [IntPtr]::Zero) { throw "Cannot retain the handle for owned PID $($Process.Id)" }
    $Process.Refresh()
    return [pscustomobject]@{
        Process = $Process; Id = $Process.Id; Path = [IO.Path]::GetFullPath($ExpectedPath)
        StartTicks = $Process.StartTime.ToUniversalTime().Ticks; Handle = $handle
    }
}

function Get-OwnedProcess($Identity) {
    if ($null -eq $Identity) { return $null }
    $current = $Identity.Process
    try {
        $current.Refresh()
        if ($current.HasExited) { return $null }
        $currentPath = $current.Path
        if ($current.Id -ne $Identity.Id -or $current.Handle -ne $Identity.Handle -or
            ($currentPath -and [IO.Path]::GetFullPath($currentPath) -ine $Identity.Path) -or
            $current.StartTime.ToUniversalTime().Ticks -ne $Identity.StartTicks) {
            throw "PID $($Identity.Id) no longer identifies the owned process"
        }
    } catch {
        if ($current.HasExited) { return $null }
        throw "Cannot verify owned PID $($Identity.Id) before acting: $($_.Exception.Message)"
    }
    return $current
}

function Stop-OwnedProcess($Identity) {
    $current = Get-OwnedProcess $Identity
    if ($current) {
        $current.Kill()
        if (-not $current.WaitForExit(5000)) { throw "Owned PID $($Identity.Id) did not exit after cleanup" }
    }
}

function Register-Helper([int]$HelperId) {
    if ($HelperId -le 0) { return }
    [void]$helperIds.Add($HelperId)
    $process = Get-Process -Id $HelperId -ErrorAction SilentlyContinue
    if (-not $process) { return }
    try {
        $information = Get-CimInstance Win32_Process -Filter "ProcessId = $HelperId"
        if (-not $information) { return }
        if ($information.ParentProcessId -ne $app.Id -or
            -not $information.ExecutablePath -or
            [IO.Path]::GetFullPath($information.ExecutablePath) -ine [IO.Path]::GetFullPath($renderer) -or
            $process.StartTime.ToUniversalTime().Ticks -lt $app.StartTicks) {
            throw "Reported helper PID $HelperId is not this smoke application's renderer"
        }
        $helpers[$HelperId] = Process-Identity $process $renderer
    } catch {
        if ($process.HasExited) { return }
        throw
    }
}

function Collect-HelperIds($Value) {
    if ($null -eq $Value -or $Value -is [string] -or $Value -is [ValueType]) { return }
    if ($Value -is [System.Collections.IDictionary]) {
        foreach ($key in $Value.Keys) {
            if ($key -eq 'helperPid') { Register-Helper ([int]$Value[$key]) }
            elseif ($key -eq 'helperPids') { foreach ($id in $Value[$key]) { Register-Helper ([int]$id) } }
            else { Collect-HelperIds $Value[$key] }
        }
    } elseif ($Value -is [System.Collections.IEnumerable]) {
        foreach ($item in $Value) { Collect-HelperIds $item }
    } else {
        foreach ($property in $Value.PSObject.Properties) {
            if ($property.Name -eq 'helperPid') { Register-Helper ([int]$property.Value) }
            elseif ($property.Name -eq 'helperPids') { foreach ($id in $property.Value) { Register-Helper ([int]$id) } }
            else { Collect-HelperIds $property.Value }
        }
    }
}

function Alive-Helpers {
    $alive = [System.Collections.Generic.List[int]]::new()
    foreach ($id in $helperIds) {
        if ($helpers.ContainsKey($id) -and (Get-OwnedProcess $helpers[$id])) { $alive.Add($id) }
    }
    return @($alive.ToArray())
}

function Add-Telemetry([double]$ElapsedMs) {
    $identities = [System.Collections.Generic.List[object]]::new()
    if ($app) { $identities.Add([pscustomobject]@{ role = 'main'; identity = $app }) }
    foreach ($entry in $helpers.Values) { $identities.Add([pscustomobject]@{ role = 'helper'; identity = $entry }) }
    $cpu = [System.Collections.Generic.List[object]]::new()
    $activeIds = [System.Collections.Generic.HashSet[int]]::new()
    foreach ($entry in $identities) {
        $process = Get-OwnedProcess $entry.identity
        if (-not $process) { continue }
        [void]$activeIds.Add($process.Id)
        $total = $process.TotalProcessorTime.TotalMilliseconds
        $key = "$($entry.identity.Id):$($entry.identity.StartTicks)"
        $previous = $cpuPrevious[$key]
        $wall = $null; $delta = $null; $percent = $null
        if ($previous -and $ElapsedMs -gt $previous.wallMs) {
            $wall = $ElapsedMs - $previous.wallMs
            $delta = $total - $previous.cpuMs
            $percent = 100.0 * $delta / $wall
        }
        $cpu.Add([pscustomobject]@{
            pid = $process.Id; role = $entry.role; cumulativeCpuMs = $total
            intervalWallMs = $wall; intervalCpuMs = $delta; oneCorePercent = $percent
            machinePercent = if ($null -eq $percent) { $null } else { $percent / [Environment]::ProcessorCount }
            workingSetBytes = $process.WorkingSet64
        })
        $cpuPrevious[$key] = @{ wallMs = $ElapsedMs; cpuMs = $total }
    }
    $gpu = [System.Collections.Generic.List[object]]::new()
    $sampleErrors = @()
    $counters = @()
    $gpuQueryError = $null
    try {
        # Windows can return valid samples together with errors for unrelated or
        # disappearing instances. Consume those samples and retry on every tick.
        $counters = @(Get-Counter -Counter $gpuStatus.counter -MaxSamples 1 -ErrorAction SilentlyContinue -ErrorVariable sampleErrors)
        if ($counters.Count -gt 0) { $gpuStatus.available = $true }
        elseif ($null -eq $gpuStatus.available) { $gpuStatus.available = $false }
        foreach ($set in $counters) {
            foreach ($counter in $set.CounterSamples) {
                if ($counter.InstanceName -match '^pid_(\d+)_' -and
                    $activeIds.Contains([int]$Matches[1]) -and $counter.Status -in @(0, 1) -and
                    -not [double]::IsNaN($counter.CookedValue) -and -not [double]::IsInfinity($counter.CookedValue)) {
                    $gpu.Add([pscustomobject]@{
                        pid = [int]$Matches[1]; instance = $counter.InstanceName
                        utilizationPercent = $counter.CookedValue; timestampUtc = $counter.Timestamp.ToUniversalTime().ToString('o')
                    })
                }
            }
        }
        if ($sampleErrors.Count -gt 0) {
            $gpuQueryError = (@($sampleErrors | ForEach-Object { $_.Exception.Message } | Select-Object -Unique) -join '; ')
        }
    } catch {
        $gpuQueryError = $_.Exception.Message
        if ($null -eq $gpuStatus.available) { $gpuStatus.available = $false }
    }
    if ($gpu.Count -eq 0) {
        if (-not $gpuQueryError) {
            $gpuQueryError = if ($counters.Count -eq 0) { 'GPU Engine query returned no sample set; a later tick will retry.' }
                else { 'No valid GPU Engine counter matched the active owned PIDs in this sample.' }
        }
        $gpuStatus.error = $gpuQueryError
    } else {
        $gpuStatus.error = $null
    }
    $samples.Add([pscustomobject]@{
        elapsedMs = $ElapsedMs; phase = $lastPhase; timestampUtc = [DateTime]::UtcNow.ToString('o')
        cpu = $cpu.ToArray(); gpuEngines = $gpu.ToArray(); gpuMatchingInstances = $gpu.Count
        gpuQueryReturned = $counters.Count -gt 0; gpuQueryError = $gpuQueryError
    })
}

function Test-LoopbackPort([int]$Port) {
    $client = [Net.Sockets.TcpClient]::new()
    try {
        $connect = $client.ConnectAsync('127.0.0.1', $Port)
        if ($connect.Wait(300)) { return $client.Connected }
        return $false
    } catch { return $false }
    finally { $client.Dispose() }
}

function Assert-ReleaseAvailable {
    foreach ($running in @(Get-Process -Name 'cross_amp' -ErrorAction SilentlyContinue)) {
        try {
            $running.Refresh()
            if ($running.HasExited) { continue }
            $runningPath = $running.Path
        }
        catch { throw "Cannot verify running CrossAmp PID $($running.Id). Close CrossAmp before building this smoke test." }
        if (-not $runningPath) { throw "Cannot verify running CrossAmp PID $($running.Id). Close CrossAmp before building this smoke test." }
        if ([IO.Path]::GetFullPath($runningPath) -ieq [IO.Path]::GetFullPath($application)) {
            throw "CrossAmp PID $($running.Id) is using the Release executable. Close it before running this smoke; the runner will not stop your application."
        }
    }
}

function Start-Fixture([int]$Port, [string]$FixtureRoot, [switch]$Tls) {
    New-Item -ItemType Directory -Force -Path $FixtureRoot | Out-Null
    $arguments = @($fixtureScript, '--ffmpeg', $ffmpeg, '--port', "$Port", '--root', $FixtureRoot, '--tls-port', '18786')
    if ($Tls) { $arguments += @('--cert', (Join-Path $root 'tls/server.crt'), '--key', (Join-Path $root 'tls/server.key')) }
    # Windows Start-Process joins ArgumentList; quote every path explicitly.
    $quoted = $arguments | ForEach-Object { '"' + $_ + '"' }
    $stdout = Join-Path $root "fixture-$Port.stdout.log"
    $startArguments = @{
        FilePath = $Python; ArgumentList = $quoted; WorkingDirectory = $repo; WindowStyle = 'Hidden'; PassThru = $true
        RedirectStandardOutput = $stdout; RedirectStandardError = (Join-Path $root "fixture-$Port.stderr.log")
    }
    $process = Start-Process @startArguments
    $identity = Process-Identity $process $Python
    $servers.Add($identity)
    $deadline = [DateTime]::UtcNow.AddSeconds(45)
    do {
        if ($process.HasExited) { throw "Fixture server $Port exited; see its stderr log" }
        if (Test-Path -LiteralPath $stdout) {
            $ready = Get-Content -LiteralPath $stdout -Raw
            if ($ready -match '"ready":\s*true' -and (Test-LoopbackPort $Port)) { break }
        }
        Start-Sleep -Milliseconds 200
    } while ([DateTime]::UtcNow -lt $deadline)
    if (-not (Test-LoopbackPort $Port)) { throw "Fixture server $Port did not become ready" }
    # Existing generator's six-second HLS segments remain intact. Ordinary
    # media and radio endpoints serve this runner's longer diagnostic tones.
    foreach ($extension in @('wav', 'mp3', 'flac', 'ogg')) {
        Copy-Item -LiteralPath (Join-Path $root "tone.$extension") -Destination (Join-Path $FixtureRoot "tone.$extension")
    }
}

Push-Location $repo
try {
    Assert-ReleaseAvailable
    $Flutter = Resolve-Tool $Flutter 'flutter'
    $Python = Resolve-Tool $Python 'python.exe'
    $OpenSsl = Resolve-Tool $OpenSsl 'openssl.exe'
    if (-not (Test-Path -LiteralPath (Join-Path $repo 'vendor/ffmpeg/ffmpeg.exe'))) { throw 'Run tests/setup-remote-backend.ps1 before this smoke test' }
    if (-not (Test-Path -LiteralPath (Join-Path $repo 'tool/community_visualization_smoke.dart'))) { throw 'Community visualization harness is not ready' }
    foreach ($port in @(18785, 18786)) {
        if (Test-LoopbackPort $port) { throw "Loopback port $port is already occupied; existing processes will not be stopped" }
    }
    New-Item -ItemType Directory -Force -Path $root, (Join-Path $root 'state'), (Join-Path $root 'tls') | Out-Null
    foreach ($ownedFile in @($reportPath, $restartReportPath, (Join-Path $root 'restart-expected.json'), $phasePath, $telemetryPath, (Join-Path $root 'state/player.json'), (Join-Path $root 'state/visualizations.json'))) {
        if (Test-Path -LiteralPath $ownedFile) { Remove-Item -LiteralPath $ownedFile }
    }
    $fixtureLog = Join-Path $root 'fixture-generation.log'
    foreach ($format in @(
        @{ name = 'mono8000.wav'; rate = 8000; stereo = $false },
        @{ name = 'stereo44100.wav'; rate = 44100; stereo = $true },
        @{ name = 'stereo48000.wav'; rate = 48000; stereo = $true },
        @{ name = 'stereo96000.wav'; rate = 96000; stereo = $true }
    )) {
        $filter = "sine=frequency=120:sample_rate=$($format.rate):duration=90,volume=0.8"
        if ($format.stereo) { $filter += ',pan=stereo|c0=c0|c1=c0' }
        Invoke-Logged $ffmpeg @('-nostdin', '-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', $filter,
            '-c:a', 'pcm_s16le', (Join-Path $root $format.name)) $fixtureLog
    }
    Copy-Item -LiteralPath (Join-Path $root 'stereo48000.wav') -Destination (Join-Path $root 'tone.wav')
    foreach ($codec in @(@{ extension = 'mp3'; codec = 'libmp3lame' }, @{ extension = 'flac'; codec = 'flac' }, @{ extension = 'ogg'; codec = 'libvorbis' })) {
        Invoke-Logged $ffmpeg @('-nostdin', '-hide_banner', '-loglevel', 'error', '-y', '-i', (Join-Path $root 'tone.wav'),
            '-c:a', $codec.codec, (Join-Path $root "tone.$($codec.extension)")) $fixtureLog
    }
    foreach ($tone in @(@{ name = 'short.wav'; frequency = 120; duration = 1.2 }, @{ name = 'alt.wav'; frequency = 900; duration = 90 })) {
        $filter = "sine=frequency=$($tone.frequency):sample_rate=48000:duration=$($tone.duration),volume=0.8,pan=stereo|c0=c0|c1=c0"
        Invoke-Logged $ffmpeg @('-nostdin', '-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', $filter,
            '-c:a', 'pcm_s16le', (Join-Path $root $tone.name)) $fixtureLog
    }
    $tls = Join-Path $root 'tls'
    $sslLog = Join-Path $root 'tls-generation.log'
    Invoke-Logged $OpenSsl @('req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '2', '-sha256',
        '-subj', '/CN=Crossamp Community Smoke CA', '-addext', 'basicConstraints=critical,CA:TRUE',
        '-keyout', (Join-Path $tls 'ca.key'), '-out', (Join-Path $tls 'ca.crt')) $sslLog
    Invoke-Logged $OpenSsl @('req', '-newkey', 'rsa:2048', '-nodes', '-sha256', '-subj', '/CN=127.0.0.1',
        '-keyout', (Join-Path $tls 'server.key'), '-out', (Join-Path $tls 'server.csr')) $sslLog
    @('basicConstraints=critical,CA:FALSE', 'keyUsage=critical,digitalSignature,keyEncipherment',
        'extendedKeyUsage=serverAuth', 'subjectAltName=IP:127.0.0.1,DNS:localhost') |
        Set-Content -LiteralPath (Join-Path $tls 'server.ext') -Encoding ascii
    Invoke-Logged $OpenSsl @('x509', '-req', '-in', (Join-Path $tls 'server.csr'), '-CA', (Join-Path $tls 'ca.crt'),
        '-CAkey', (Join-Path $tls 'ca.key'), '-CAcreateserial', '-days', '2', '-sha256',
        '-extfile', (Join-Path $tls 'server.ext'), '-out', (Join-Path $tls 'server.crt')) $sslLog
    Start-Fixture 18785 (Join-Path $root 'http-fixtures')
    Start-Fixture 18786 (Join-Path $root 'https-fixtures') -Tls
    [Environment]::SetEnvironmentVariable('CROSSAMP_CA_FILE', (Join-Path $tls 'ca.crt'), 'Process')
    [Environment]::SetEnvironmentVariable('CROSSAMP_STATE_DIR', (Join-Path $root 'state'), 'Process')
    if (-not $ExternalPresetManifest) {
        $defaultManifest = Join-Path $repo 'build/user-preset-research/candidates.json'
        if (Test-Path -LiteralPath $defaultManifest -PathType Leaf) { $ExternalPresetManifest = $defaultManifest }
    }
    if ($ExternalPresetManifest) {
        if (-not (Test-Path -LiteralPath $ExternalPresetManifest -PathType Leaf)) { throw "External preset manifest missing: $ExternalPresetManifest" }
        $ExternalPresetManifest = [IO.Path]::GetFullPath($ExternalPresetManifest)
    }
    Assert-ReleaseAvailable
    $buildAttempted = $true
    $flutterArguments = @(
        'build', 'windows', '--release', '--no-pub', '-t', 'tool/community_visualization_smoke.dart',
        '--dart-define=CROSSAMP_TEST=true', "--dart-define=CROSSAMP_TEST_SUPPORT=$(Join-Path $root 'state')",
        "--dart-define=CROSSAMP_COMMUNITY_ROOT=$root", '--dart-define=CROSSAMP_COMMUNITY_HTTP=http://127.0.0.1:18785',
        '--dart-define=CROSSAMP_COMMUNITY_HTTPS=https://127.0.0.1:18786'
    )
    if ($ExternalPresetManifest) { $flutterArguments += "--dart-define=CROSSAMP_EXTERNAL_PRESET_MANIFEST=$ExternalPresetManifest" }
    & $Flutter @flutterArguments
    if ($LASTEXITCODE -ne 0) { throw 'Community visualization Release build failed' }
    $process = Start-Process -FilePath $application -WorkingDirectory $release -WindowStyle Hidden -PassThru -RedirectStandardOutput (Join-Path $root 'app.stdout.log') -RedirectStandardError (Join-Path $root 'app.stderr.log')
    $app = Process-Identity $process $application
    $applications.Add($app)
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $nextSample = 0.0
    while (-not $process.HasExited -and $clock.Elapsed.TotalSeconds -lt $TimeoutSeconds) {
        if (Test-Path -LiteralPath $phasePath) {
            try { $phase = Get-Content -LiteralPath $phasePath -Raw | ConvertFrom-Json }
            catch { $phase = $null }
            if ($phase) {
                $lastPhase = [string]$phase.label
                Register-Helper ([int]$phase.helperPid)
            }
        }
        if ($clock.Elapsed.TotalMilliseconds -ge $nextSample) {
            Add-Telemetry $clock.Elapsed.TotalMilliseconds
            $nextSample = $clock.Elapsed.TotalMilliseconds + 1000
        }
        Start-Sleep -Milliseconds 200
        $process.Refresh()
    }
    $mainExitedNaturally = $process.HasExited
    if (-not $mainExitedNaturally) { throw "Community visualization smoke timed out after $TimeoutSeconds seconds; phase=$lastPhase" }
    if (-not (Test-Path -LiteralPath $reportPath)) { throw 'Community visualization smoke produced no smoke.json report' }
    $report = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json
    Collect-HelperIds $report
    foreach ($child in @(Get-CimInstance Win32_Process -Filter "ParentProcessId = $($app.Id)")) {
        if ($child.ExecutablePath -and [IO.Path]::GetFullPath($child.ExecutablePath) -ieq [IO.Path]::GetFullPath($renderer)) {
            Register-Helper ([int]$child.ProcessId)
        }
    }
    $deadline = [DateTime]::UtcNow.AddSeconds(3)
    do {
        $alive = @(Alive-Helpers)
        if ($alive.Count -eq 0) { break }
        Start-Sleep -Milliseconds 100
    } while ([DateTime]::UtcNow -lt $deadline)
    $lifecycle.aliveAfterMainExit = $alive
    $lifecycle.allGoneBeforeCleanup = $alive.Count -eq 0
    $lifecycle.runs += [pscustomobject]@{ phase = 'initial'; mainPid = $app.Id; exitedNaturally = $mainExitedNaturally; helperPidsStillAlive = $alive }
    if (-not $lifecycle.allGoneBeforeCleanup) { throw "Renderer helper leak after app exit: $($alive -join ', ')" }
    if ($process.ExitCode -ne 0) { throw "Community visualization application exited with code $($process.ExitCode)" }
    if ($report.passed -isnot [bool] -or $report.passed -ne $true) { throw "Community visualization smoke failed: $($report.error)" }
    if (-not (Test-Path -LiteralPath (Join-Path $root 'restart-expected.json'))) { throw 'First process did not prepare restart expectations' }
    # Launch the actual application again with the SAME isolated state. Never
    # substitute a second service instance for persistence across processes.
    if (Test-Path -LiteralPath $phasePath) { Remove-Item -LiteralPath $phasePath }
    $process = Start-Process -FilePath $application -ArgumentList '--verify-library-restart' -WorkingDirectory $release -WindowStyle Hidden -PassThru -RedirectStandardOutput (Join-Path $root 'restart.stdout.log') -RedirectStandardError (Join-Path $root 'restart.stderr.log')
    $app = Process-Identity $process $application
    $applications.Add($app)
    $lastPhase = 'restart-startup'
    $restartClock = [Diagnostics.Stopwatch]::StartNew()
    while (-not $process.HasExited -and $restartClock.Elapsed.TotalSeconds -lt 60) {
        if (Test-Path -LiteralPath $phasePath) {
            try { $phase = Get-Content -LiteralPath $phasePath -Raw | ConvertFrom-Json }
            catch { $phase = $null }
            if ($phase) { $lastPhase = [string]$phase.label; Register-Helper ([int]$phase.helperPid) }
        }
        if ($clock.Elapsed.TotalMilliseconds -ge $nextSample) {
            Add-Telemetry $clock.Elapsed.TotalMilliseconds
            $nextSample = $clock.Elapsed.TotalMilliseconds + 1000
        }
        Start-Sleep -Milliseconds 200
        $process.Refresh()
    }
    $mainExitedNaturally = $process.HasExited
    if (-not $mainExitedNaturally) { throw "Library restart smoke timed out; phase=$lastPhase" }
    if (-not (Test-Path -LiteralPath $restartReportPath)) { throw 'Library restart produced no restart-smoke.json' }
    $restartReport = Get-Content -LiteralPath $restartReportPath -Raw | ConvertFrom-Json
    Collect-HelperIds $restartReport
    $deadline = [DateTime]::UtcNow.AddSeconds(3)
    do {
        $alive = @(Alive-Helpers)
        if ($alive.Count -eq 0) { break }
        Start-Sleep -Milliseconds 100
    } while ([DateTime]::UtcNow -lt $deadline)
    $lifecycle.aliveAfterMainExit = $alive
    $lifecycle.allGoneBeforeCleanup = $alive.Count -eq 0
    $lifecycle.runs += [pscustomobject]@{ phase = 'restart'; mainPid = $app.Id; exitedNaturally = $mainExitedNaturally; helperPidsStillAlive = $alive }
    if ($alive.Count -gt 0) { throw "Renderer helper leak after restart: $($alive -join ', ')" }
    if ($process.ExitCode -ne 0 -or $restartReport.passed -ne $true) { throw "Library restart failed (exit $($process.ExitCode)): $($restartReport.error)" }
    Write-Output "Community visualization AOT smoke passed; telemetry: $telemetryPath"
} catch {
    $failure = $_.Exception.Message
} finally {
    foreach ($identity in $applications) {
        try { Stop-OwnedProcess $identity } catch { $cleanupErrors.Add($_.Exception.Message) }
    }
    foreach ($identity in $helpers.Values) {
        try { Stop-OwnedProcess $identity } catch { $cleanupErrors.Add($_.Exception.Message) }
    }
    foreach ($identity in $servers) {
        try { Stop-OwnedProcess $identity } catch { $cleanupErrors.Add($_.Exception.Message) }
    }
    try {
        $lifecycle.helperPids = @($helperIds | Sort-Object)
        $lifecycle.allGoneAfterCleanup = @(Alive-Helpers).Count -eq 0
    } catch { $cleanupErrors.Add($_.Exception.Message) }
    # Retained identity handles can keep exited Windows process objects visible
    # to Get-Process. Release only handles whose owned process has exited, after
    # lifecycle evidence has been collected and before the normal rebuild guard.
    foreach ($identity in @($applications) + @($helpers.Values) + @($servers)) {
        try {
            $identity.Process.Refresh()
            if ($identity.Process.HasExited) { $identity.Process.Dispose() }
        } catch { $cleanupErrors.Add("Owned process handle release failed: $($_.Exception.Message)") }
    }
    foreach ($name in $previousEnvironment.Keys) {
        try { [Environment]::SetEnvironmentVariable($name, $previousEnvironment[$name], 'Process') }
        catch { $cleanupErrors.Add($_.Exception.Message) }
    }
    if ($buildAttempted) {
        try {
            if ($cleanupErrors.Count -gt 0) { throw 'Owned-process cleanup did not finish; refusing to rebuild a possibly running Release executable' }
            Assert-ReleaseAvailable
            & $Flutter build windows --release --no-pub
            $normalReleaseRestored = $LASTEXITCODE -eq 0
            if (-not $normalReleaseRestored) { $cleanupErrors.Add('Normal Release restoration failed') }
        } catch { $normalReleaseRestored = $false; $cleanupErrors.Add("Normal Release restoration failed: $($_.Exception.Message)") }
    }
    if (Test-Path -LiteralPath $root) {
        try {
            [ordered]@{
                mainPid = if ($app) { $app.Id } else { $null }
                mainPids = @($applications | ForEach-Object { $_.Id })
                mainExitedNaturally = $mainExitedNaturally; logicalProcessors = [Environment]::ProcessorCount
                normalReleaseRestored = $normalReleaseRestored
                gpuCounter = $gpuStatus; lifecycle = $lifecycle; samples = $samples.ToArray()
                failure = $failure; cleanupErrors = $cleanupErrors.ToArray()
                note = 'GPU entries are actual matching Engine counters; absent/unavailable counters are not replaced with zero. Actual FPS and helper CPU are measured by the Dart harness.'
            } | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $telemetryPath -Encoding utf8
        } catch { $cleanupErrors.Add("Telemetry write failed: $($_.Exception.Message)") }
    }
    Pop-Location
}
if ($cleanupErrors.Count) {
    $details = $cleanupErrors -join '; '
    if ($failure) { throw "$failure. Cleanup/restoration: $details" }
    throw "Community visualization cleanup/restoration failed: $details"
}
if ($failure) { throw $failure }
