# Run from an interactive Windows desktop after installing the packages in tigr.modules.lock.
param(
    [Parameter(Mandatory)][string]$Compiler,
    [string]$Output,
    [ValidateRange(1, 600)][int]$Seconds = 8,
    [ValidateSet('both', 'control', 'ime')][string]$Variant = 'both'
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
if (!$IsWindows -or ![Environment]::UserInteractive -or (Get-Process -Id $PID).SessionId -eq 0) {
    throw 'This gate needs PowerShell 7 on the interactive Windows desktop.'
}

$repo = Split-Path (Split-Path $PSScriptRoot)
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
if (!$Output) { $Output = Join-Path $repo ('.tmp/win32-hidden-ime-' + [Guid]::NewGuid().ToString('N')) }
$Output = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output)
if (Test-Path -LiteralPath $Output) { throw 'Choose a new output directory.' }
New-Item -ItemType Directory -Path $Output | Out-Null

$lock = Join-Path $repo 'tigr.modules.lock'
$lockHash = (Get-FileHash -LiteralPath $lock).Hash
$text = Get-Content -LiteralPath $lock -Raw
$pins = [regex]::Matches($text, '(?m)^name = "(tigr_[a-z0-9_]+)"\r?\nversion = "(v\d+\.\d+\.\d+)"\r?\nurl = "[^"\r\n]+"\r?\nsha256 = "([a-f0-9]{64})"\r?$')
if (!$pins.Count -or $pins.Count -ne [regex]::Matches($text, '(?m)^\[\[package\]\]\r?$').Count) {
    throw 'Expected one complete record per locked module.'
}
$hostImage = Join-Path $Output 'host.exe'
$bridgeImage = Join-Path $Output 'mcp.exe'
$ui = Join-Path $repo 'modules/tigr_daomaiui'
$fixture = Join-Path $PSScriptRoot 'fixtures/native_win32_hidden_ime_soak.tg'

function Start-GateChild([string]$Image, [string[]]$Arguments, [bool]$WithInput) {
    $info = [Diagnostics.ProcessStartInfo]::new($Image)
    $info.WorkingDirectory = $Output
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.RedirectStandardInput = $WithInput
    foreach ($name in 'TEMP', 'TMP', 'TMPDIR', 'LOCALAPPDATA') { $info.Environment[$name] = $Output }
    $info.Environment.Remove('TIGR_MEM_QUARANTINE') | Out-Null
    $info.Environment.Remove('TIGR_PATH') | Out-Null
    foreach ($argument in $Arguments) { $info.ArgumentList.Add($argument) }
    [Diagnostics.Process]::Start($info)
}

function Read-GateLine([Diagnostics.Process]$Child, [int]$Timeout) {
    $read = $Child.StandardOutput.ReadLineAsync()
    if (!$read.Wait($Timeout)) { throw 'Timed out waiting for the hidden fixture or MCP bridge.' }
    $read.GetAwaiter().GetResult()
}

function Get-McpResult($Bridge, [int]$Id, [string]$Method, [hashtable]$Parameters) {
    $Bridge.StandardInput.WriteLine((@{jsonrpc='2.0'; id=$Id; method=$Method; params=$Parameters} | ConvertTo-Json -Depth 6 -Compress))
    $Bridge.StandardInput.Flush()
    $response = Read-GateLine $Bridge 4000 | ConvertFrom-Json
    if ($response.id -ne $Id -or $response.error -or $response.result.isError) { throw 'The owned MCP bridge rejected a request.' }
    $response.result
}

function Stop-GateChild($Child) {
    if ($Child -and !$Child.HasExited) {
        $Child.Kill()
        $null = $Child.WaitForExit(3000)
    }
}

function Invoke-HiddenRun([string]$Mode, [int]$Duration) {
    $token = [Guid]::NewGuid().ToString('N')
    $child = Start-GateChild $hostImage @($Mode, [string]$Duration, $token) $false
    $errors = $child.StandardError.ReadToEndAsync()
    $lines = [Collections.Generic.List[string]]::new()
    $bridge = $null
    $stderr = ''
    try {
        $ready = Read-GateLine $child 8000
        $lines.Add($ready)
        $info = [regex]::Match($ready, '^READY (\d+) (\d+) (\d+) (Tigr-IME-Probe-\d+) (\d+)$')
        if (!$info.Success -or [int]$info.Groups[1].Value -ne $child.Id) { throw 'The hidden fixture PID was not confirmed.' }
        $hwnd, $port, $label, $foreground = $info.Groups[2,3,4,5].Value
        if (!$hwnd -or !$foreground -or $hwnd -eq '0' -or $foreground -eq '0' -or $hwnd -eq $foreground -or
            $label -cne "Tigr-IME-Probe-$($child.Id)" -or [int]$port -lt 1 -or [int]$port -gt 65535) {
            throw 'The hidden fixture window, foreground, or port was not confirmed.'
        }
        $listeners = @(Get-NetTCPConnection -LocalPort ([int]$port) -State Listen -ErrorAction SilentlyContinue)
        if ($listeners.Count -ne 1 -or $listeners[0].OwningProcess -ne $child.Id -or $listeners[0].LocalAddress -cne '127.0.0.1') {
            throw 'The MCP listener must belong to the hidden fixture on loopback.'
        }
        $unauthenticated = Invoke-WebRequest "http://127.0.0.1:$port/health" -NoProxy -MaximumRedirection 0 -TimeoutSec 2 -SkipHttpErrorCheck
        if ($unauthenticated.StatusCode -ne 401) { throw 'The listener accepted an unauthenticated request.' }

        $bridge = Start-GateChild $bridgeImage @($port, $token) $true
        $bridgeErrors = $bridge.StandardError.ReadToEndAsync()
        $hello = Get-McpResult $bridge 1 initialize @{protocolVersion='2025-06-18'; capabilities=@{}; clientInfo=@{name='win32-hidden-ime-gate'; version='1'}}
        if ($hello.serverInfo.name -cne 'daomaiui-debug') { throw 'Unexpected MCP bridge identity.' }
        $inspect = Get-McpResult $bridge 2 'tools/call' @{name='ui.inspect_tree'; arguments=@{}}
        $tree = $inspect.content[0].text | ConvertFrom-Json
        $markers = @($tree.widgets | Where-Object { $_.label -like 'Tigr-IME-Probe-*' })
        if ($markers.Count -ne 1 -or $markers[0].label -cne $label) { throw 'The MCP tree did not identify the owned fixture.' }
        $type = Get-McpResult $bridge 3 'tools/call' @{name='ui.type'; arguments=@{text="$label-go"}}
        if (($type.content[0].text | ConvertFrom-Json).accepted -ne $true) { throw 'The fixture rejected its MCP input.' }
        $bridge.StandardInput.Close()
        if (!$bridge.WaitForExit(2000) -or $bridge.ExitCode -ne 0) { throw 'The MCP bridge did not exit cleanly.' }
        if ($bridgeErrors.GetAwaiter().GetResult()) { throw 'The MCP bridge emitted diagnostics.' }

        $consumed = Read-GateLine $child 4500
        $start = Read-GateLine $child 4500
        $lines.Add($consumed)
        $lines.Add($start)
        if ($consumed -cne 'MCP INPUT CONSUMED' -or $start -cne "START $Mode $($Duration * 1000) $($child.Id)") {
            throw 'The owned fixture did not consume the trigger and start.'
        }
        $startUtc = [DateTimeOffset]::UtcNow
        "$($startUtc.ToString('o')) $start" | Write-Host
        $clock = [Diagnostics.Stopwatch]::StartNew()
        $nextProgress = 60000
        $samples = [Collections.Generic.List[object]]::new()
        $pass = $null
        while ($clock.Elapsed.TotalSeconds -lt $Duration + 30) {
            $line = Read-GateLine $child 15000
            if ($null -eq $line) { break }
            if ($lines.Count -ge 150) { throw 'The fixture exceeded its output bound.' }
            $lines.Add($line)
            $sample = [regex]::Match($line, '^SAMPLE (\d+) (\d+) (\d+) (\d+) (\d+) (\d+) (\d+) (\d+)$')
            if ($sample.Success -and !$pass) {
                $time, $closed, $calls, $rss, $private, $handles, $gdi, $user = $sample.Groups[1..8].Value
                $samples.Add([pscustomobject]@{
                    elapsed_ms=[long]$time; closed=[long]$closed; ime_calls=[long]$calls; rss_kib=[long]$rss
                    private_kib=[long]$private; handles=[long]$handles; gdi=[long]$gdi; user=[long]$user
                })
                if ([long]$time -ge $nextProgress) {
                    "$Mode elapsed_ms=$time closed=$closed ime_calls=$calls" | Write-Host
                    $nextProgress += 60000
                }
                continue
            }
            $pass = [regex]::Match($line, "^PASS $Mode (\d+) (\d+) (\d+) (\d+)$")
            if (!$pass.Success) { throw 'Unexpected output from the hidden fixture.' }
            $endUtc = [DateTimeOffset]::UtcNow
        }
        if (!$child.WaitForExit(2000) -or $child.ExitCode -ne 0 -or !$pass -or !$pass.Success) { throw 'The hidden fixture did not exit cleanly.' }
        if (@(Get-NetTCPConnection -LocalPort ([int]$port) -State Listen -ErrorAction SilentlyContinue | Where-Object OwningProcess -eq $child.Id).Count) {
            throw 'The hidden fixture left an MCP listener.'
        }
        $stderr = $errors.GetAwaiter().GetResult()
        $memory = [regex]::Match($stderr, '(?m)^mem: alloc=(\d+) free=(\d+) live=(\d+)(?: |$)')
        if (!$memory.Success -or $samples.Count -eq 0) { throw 'Expected allocation counters and post-close samples.' }
        $elapsed, $opened, $closed, $calls = $pass.Groups[1..4].Value
        $alloc, $free, $live = $memory.Groups[1..3].Value
        if ([long]$elapsed -lt $Duration * 1000 -or [long]$closed -lt 1 -or $opened -cne $closed -or
            $samples[-1].closed -ne [long]$closed -or [long]$alloc - [long]$free -ne [long]$live -or
            [long]$calls -ne $(if ($Mode -eq 'ime') { 4 * [long]$closed } else { 0 })) { throw 'Window, IME, or allocation totals differ.' }
        $samples | Export-Csv -LiteralPath (Join-Path $Output "$Mode.post-close.csv")
        $result = [pscustomobject]@{
            variant=$Mode; start_utc=$startUtc; end_utc=$endUtc; elapsed_ms=[long]$elapsed; closed=[long]$closed
            ime_calls=[long]$calls; alloc=[long]$alloc; free=[long]$free; live=[long]$live; samples=$samples.Count
            pid=$child.Id; hwnd=$hwnd; foreground=$foreground; port=[int]$port
        }
        "$($endUtc.ToString('o')) PASS $Mode elapsed_ms=$elapsed closed=$closed ime_calls=$calls" | Write-Host
        $result | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $Output "$Mode.json")
        return $result
    } finally {
        Stop-GateChild $bridge
        Stop-GateChild $child
        $stderr = $errors.GetAwaiter().GetResult()
        ($lines -join [char]10).Replace($token, '<redacted>') | Set-Content -LiteralPath (Join-Path $Output "$Mode.out")
        $stderr.Replace($token, '<redacted>') | Set-Content -LiteralPath (Join-Path $Output "$Mode.err")
        if ($bridge) { $bridge.Dispose() }
        $child.Dispose()
    }
}

$previousTigrPath = $env:TIGR_PATH
$env:TIGR_PATH = $null
function Confirm-LockedModule([string]$Name, [string]$Tag, [string]$Digest) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        $status = & $Compiler install --locked "$Name-$($Tag.Substring(1))" 2>&1 | Out-String
        if ($LASTEXITCODE -eq 0) {
            $status.Trim() | Write-Host
            return
        }
        if ($status -notmatch 'another installation is active') { throw "Lock pin $Name $Tag $Digest failed. $status" }
        Start-Sleep -Milliseconds 200
    } while ($clock.Elapsed.TotalSeconds -lt 10)
    throw "The installer lock stayed busy while checking $Name."
}

Push-Location -LiteralPath $repo
try {
    $moduleArgs = foreach ($pin in $pins) {
        $name, $tag, $digest = $pin.Groups[1,2,3].Value
        $module = Join-Path $repo "modules/$name"
        if (!(Test-Path -LiteralPath $module -PathType Container)) { throw "Install $name $tag from the repository lock before running this gate." }
        Confirm-LockedModule $name $tag $digest
        '--path'
        $module
    }
    if ((Get-FileHash -LiteralPath $lock).Hash -cne $lockHash) { throw 'The package lock changed.' }
    & $Compiler build $fixture --target=windows-x64 --release --mem-stats --no-cache --features ui-debug @moduleArgs -o $hostImage
    if ($LASTEXITCODE) { throw 'Hidden fixture build failed.' }
    & $Compiler build (Join-Path $ui 'daomaiui/debug/mcp/main.tg') --target=windows-x64 --release --no-cache @moduleArgs -o $bridgeImage
    if ($LASTEXITCODE) { throw 'Locked DaoMaiUI MCP bridge build failed.' }
    "$(Get-FileHash $hostImage | ForEach-Object Hash)  host.exe" | Set-Content -LiteralPath (Join-Path $Output 'images.sha256')
    "$(Get-FileHash $bridgeImage | ForEach-Object Hash)  mcp.exe" | Add-Content -LiteralPath (Join-Path $Output 'images.sha256')
} finally {
    Pop-Location
    $env:TIGR_PATH = $previousTigrPath
}

$baseline = Invoke-HiddenRun baseline 0
$modes = if ($Variant -eq 'both') { @('control', 'ime') } else { @($Variant.ToLowerInvariant()) }
$results = foreach ($mode in $modes) {
    $run = Invoke-HiddenRun $mode $Seconds
    if ($run.live -ne $baseline.live) { throw "Live allocations grew for $mode compared with the same-image MCP baseline." }
    $run
}
@($baseline) + @($results) | Format-Table variant, elapsed_ms, closed, ime_calls, alloc, free, live
