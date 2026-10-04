param([int]$Port = 18775)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
Push-Location $repo
$servers = @()
$oldFfmpeg = $env:CROSSAMP_FFMPEG
$oldUrl = $env:CROSSAMP_FIXTURE_URL
$oldCa = $env:CROSSAMP_CA_FILE
$oldRedirectCa = $env:CROSSAMP_REDIRECT_CA
try {
    & ./tests/setup-remote-backend.ps1
    $env:CROSSAMP_FFMPEG = Join-Path $repo 'vendor/ffmpeg/ffmpeg.exe'
    $fixtureRoot = Join-Path $repo 'build/remote-test-run'
    New-Item -ItemType Directory -Force -Path $fixtureRoot | Out-Null
    $openssl = Join-Path $env:ProgramFiles 'Git/usr/bin/openssl.exe'
    if (-not (Test-Path -LiteralPath $openssl)) {
        $openssl = (Get-Command openssl -ErrorAction Stop).Source
    }
    [IO.File]::WriteAllText("$fixtureRoot/leaf.ext", "basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
subjectAltName=IP:127.0.0.1,DNS:localhost
")
    foreach ($name in @('trusted','untrusted')) {
        & $openssl req -x509 -newkey rsa:2048 -nodes -keyout "$fixtureRoot/$name-ca.key" -out "$fixtureRoot/$name-ca.pem" -days 2 -subj "/CN=CrossAmp $name fixture CA" -addext 'basicConstraints=critical,CA:TRUE' 2> "$fixtureRoot/$name-cert.log"
        if ($LASTEXITCODE -ne 0) { throw 'TLS fixture CA generation failed' }
        & $openssl req -newkey rsa:2048 -nodes -keyout "$fixtureRoot/$name.key" -out "$fixtureRoot/$name.csr" -subj '/CN=localhost' 2>> "$fixtureRoot/$name-cert.log"
        if ($LASTEXITCODE -ne 0) { throw 'TLS fixture CSR generation failed' }
        & $openssl x509 -req -in "$fixtureRoot/$name.csr" -CA "$fixtureRoot/$name-ca.pem" -CAkey "$fixtureRoot/$name-ca.key" -CAcreateserial -out "$fixtureRoot/$name.pem" -days 2 -extfile "$fixtureRoot/leaf.ext" 2>> "$fixtureRoot/$name-cert.log"
        if ($LASTEXITCODE -ne 0) { throw 'TLS fixture leaf signing failed' }
    }
    foreach ($offset in @(0, 1, 2)) {
        $tls = $offset -gt 0
        $activePort = $Port + $offset
        $prefix = @('http','https','untrusted')[$offset]
        $log = "$fixtureRoot/$prefix-server.log"
        $args = @('tests/remote_fixture_server.py', '--ffmpeg', $env:CROSSAMP_FFMPEG, '--port', $activePort, '--root', "$fixtureRoot/$prefix", '--tls-port', ($Port + 1), '--bad-tls-port', ($Port + 2))
        if ($tls) {
            $certName = if ($offset -eq 1) { 'trusted' } else { 'untrusted' }
            $args += @('--cert', "$fixtureRoot/$certName.pem", '--key', "$fixtureRoot/$certName.key")
        }
        $server = Start-Process -FilePath (Get-Command python).Source -ArgumentList $args -PassThru -WindowStyle Hidden -RedirectStandardOutput $log -RedirectStandardError "$fixtureRoot/$prefix-server.err"
        $servers += $server
        $deadline = [DateTime]::UtcNow.AddSeconds(15)
        while ([DateTime]::UtcNow -lt $deadline -and -not $server.HasExited) {
            if ((Test-Path -LiteralPath $log) -and (Get-Content -LiteralPath $log -Raw) -match '"ready": true') { break }
            Start-Sleep -Milliseconds 100
        }
        if ($server.HasExited -or -not ((Get-Content -LiteralPath $log -Raw) -match '"ready": true')) { throw "$prefix fixture failed to start" }
    }
    $env:CROSSAMP_REDIRECT_CA = "$fixtureRoot/trusted-ca.pem"
    foreach ($tls in @($false, $true)) {
        $activePort = if ($tls) { $Port + 1 } else { $Port }
        $prefix = if ($tls) { 'https' } else { 'http' }
        $env:CROSSAMP_FIXTURE_URL = "${prefix}://127.0.0.1:$activePort"
        $env:CROSSAMP_CA_FILE = if ($tls) { "$fixtureRoot/trusted-ca.pem" } else { $null }
        cargo test --locked --manifest-path native/Cargo.toml -p rust_lib_cross_amp remote_fixture -- --ignored --nocapture --test-threads=1 2>&1 | Tee-Object -FilePath "$fixtureRoot/$prefix-tests.log"
        if ($LASTEXITCODE -ne 0) { throw "$prefix fixture tests failed" }
    }
    Write-Output 'HTTP + HTTPS network/decode/queue/transition fixtures passed.'
} finally {
    foreach ($server in $servers) { if (-not $server.HasExited) { Stop-Process -Id $server.Id } }
    $env:CROSSAMP_FFMPEG = $oldFfmpeg
    $env:CROSSAMP_FIXTURE_URL = $oldUrl
    $env:CROSSAMP_CA_FILE = $oldCa
    $env:CROSSAMP_REDIRECT_CA = $oldRedirectCa
    Pop-Location
}
