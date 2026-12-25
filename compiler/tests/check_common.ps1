# compiler/tests/check_common.ps1  (ONO-0434)
#
# Shared helpers of check_all.ps1, check_determinism.ps1, record_cost.ps1 and bootstrap_from_seed.ps1.
# Dot-source it:   . (Join-Path $PSScriptRoot "check_common.ps1")
# ASCII only (Windows PowerShell 5.1 reads a BOM-less script as ANSI); build non-ASCII text from [char] codes.

# --- ONO-0439 / ONO-0454: a test program that crashes must not reach Windows Error Reporting. The
# error mode belongs to the process and is inherited by every process it starts, so setting it here
# (the scripts dot-source this file; the runspaces of Invoke-ProgramPool share the process and
# dot-source it again, which is harmless) covers what the pool's workers start too. ---
if (-not ('Ono0439.ErrMode' -as [type])) { Add-Type -Namespace Ono0439 -Name ErrMode -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetErrorMode(uint mode);' }
[void][Ono0439.ErrMode]::SetErrorMode(0x8003)  # FAILCRITICALERRORS | NOGPFAULTERRORBOX | NOOPENFILEERRORBOX
# --- end ONO-0439 ---

function Initialize-Tmp {
    if (Test-Path "F:\tigr-target\tmp") { $env:TMP = "F:\tigr-target\tmp"; $env:TEMP = "F:\tigr-target\tmp" }
}

function Get-RepoPaths([string]$testsDir) {
    # tests -> self_hosting -> repos\tigr -> repos -> control (or the control repo's worktree).
    $selfHosting = Split-Path $testsDir -Parent
    $repo = Split-Path $selfHosting -Parent
    $control = Split-Path (Split-Path $repo -Parent) -Parent
    return @{ Tests = $testsDir; SelfHosting = $selfHosting; Repo = $repo; Control = $control
              NewRepos = (Join-Path $control ".scratch\new-repos")
              Fixed = (Join-Path $repo ".scratch\win-native\fixedpoint") }
}

function Find-Oracle([hashtable]$paths) {
    # The Rust-hosted oracle: <control>\.scratch\bin-sh2\tigr.exe; from a worktree under
    # <main control>\.scratch\wt-*, the main control repo's copy.
    $candidates = @((Join-Path $paths.Control ".scratch\bin-sh2\tigr.exe"))
    $parent = Split-Path $paths.Control -Parent
    if ((Split-Path $parent -Leaf) -eq ".scratch") {
        $candidates += (Join-Path (Split-Path $parent -Parent) ".scratch\bin-sh2\tigr.exe")
    }
    foreach ($c in $candidates) { if (Test-Path $c) { return $c } }
    return $candidates[0]
}

function Find-OwnOracle([hashtable]$paths) {
    # Since ONO-0432 (2026-12-02) ownership/ follows the current reference, the same binary as -Tigr.
    $candidates = @((Join-Path $paths.Control ".scratch\bin-sh2\tigr.exe"))
    $parent = Split-Path $paths.Control -Parent
    if ((Split-Path $parent -Leaf) -eq ".scratch") {
        $candidates += (Join-Path (Split-Path $parent -Parent) ".scratch\bin-sh2\tigr.exe")
    }
    foreach ($c in $candidates) { if (Test-Path $c) { return $c } }
    return $candidates[0]
}

function Find-Git {
    $found = Get-Command git -ErrorAction SilentlyContinue
    if ($found) { return $found.Source }
    return "F:\Android_Build\PortableGit\bin\git.exe"
}

function Get-GitState([string]$git, [string]$dir) {
    $commit = "unknown"; $dirty = $false
    if (Test-Path $git) {
        $c = & $git -C $dir rev-parse --short HEAD 2>$null
        if ($LASTEXITCODE -eq 0 -and $c) { $commit = "$c".Trim() }
        $s = & $git -C $dir status --porcelain --untracked-files=no -- . 2>$null
        if ($s) { $dirty = $true }
    }
    return @{ Commit = $commit; Dirty = $dirty }
}

function Get-ModulePaths([hashtable]$paths) {
    $roots = @($paths.SelfHosting, (Join-Path $paths.SelfHosting "pipeline"), (Join-Path $paths.SelfHosting "native"),
               (Join-Path $paths.SelfHosting "interp"), (Join-Path $paths.SelfHosting "wasm"),
               (Join-Path $paths.Repo "cli"))
    foreach ($name in @("tigr-pe", "tigr-bytesutil", "tigr-sha256", "tigr-checksums")) {
        $dependency = Join-Path $paths.Repo ("compiler/modules/" + $name.Replace('-', '_'))
        if (-not (Test-Path -LiteralPath $dependency -PathType Container)) {
            $dependency = Join-Path $paths.NewRepos $name
        }
        $roots += $dependency
    }
    return $roots
}

function Quote-Arg([string]$s) { return '"' + $s + '"' }

function Get-InterpreterFlag([string]$exe) {
    # `--interpret` when `$exe run` compiles natively by default and takes the flag; nothing for an
    # older DaoMai or the Rust-hosted tigr.exe, whose `run` always interprets.
    $ErrorActionPreference = 'Continue'
    $help = try { (& $exe run --help 2>$null | Out-String) } catch { "" }
    if ($help -match '--interpret') { return '--interpret' }
}

function Get-Sha256([string]$file) { return (Get-FileHash $file -Algorithm SHA256).Hash.ToLower() }

function Get-FirstDifference([string]$a, [string]$b) {
    $x = [IO.File]::ReadAllBytes($a); $y = [IO.File]::ReadAllBytes($b)
    $at = 0
    while ($at -lt $x.Length -and $at -lt $y.Length -and $x[$at] -eq $y[$at]) { $at++ }
    return "$($x.Length) bytes against $($y.Length), first difference at offset $at (0x$($at.ToString('x')))"
}

function Invoke-Proc {
    # Runs a program with a time limit; returns Code, Seconds, PeakWorkingSet, Text (stdout + stderr).
    # -Environment: extra environment variables (e.g. TMP). Code -999 = killed at the time limit.
    param([string]$Exe, [string[]]$Arguments = @(), [string]$WorkingDirectory = "", [int]$TimeoutSeconds = 600, [hashtable]$Environment = @{})
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Exe
    $psi.Arguments = ($Arguments -join " ")
    if ($WorkingDirectory -ne "") { $psi.WorkingDirectory = $WorkingDirectory }
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    foreach ($k in $Environment.Keys) { $psi.EnvironmentVariables[$k] = [string]$Environment[$k] }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $p = [Diagnostics.Process]::Start($psi)
    $outTask = $p.StandardOutput.ReadToEndAsync()
    $errTask = $p.StandardError.ReadToEndAsync()
    $peak = 0L
    $deadline = $TimeoutSeconds * 1000
    while (-not $p.WaitForExit(15)) {
        try { $p.Refresh(); if ($p.PeakWorkingSet64 -gt $peak) { $peak = $p.PeakWorkingSet64 } } catch { }
        if ($sw.ElapsedMilliseconds -gt $deadline) { try { $p.Kill() } catch { }; $p.WaitForExit(); $sw.Stop(); return @{ Code = -999; Seconds = $sw.Elapsed.TotalSeconds; PeakWorkingSet = $peak; Text = "killed after $TimeoutSeconds s" } }
    }
    $p.WaitForExit()
    $sw.Stop()
    $code = $p.ExitCode
    $text = ($outTask.Result + $errTask.Result).Trim()
    return @{ Code = $code; Seconds = $sw.Elapsed.TotalSeconds; PeakWorkingSet = $peak; Text = $text }
}

function Get-CompilerSources([hashtable]$paths) {
    # Folder-relative list used to copy the compiler's sources elsewhere: (source dir, relative dir) pairs.
    return @(
        @{ From = $paths.SelfHosting; To = "compiler"; Files = @("main.tg") },
        @{ From = (Join-Path $paths.SelfHosting "pipeline"); To = "compiler\pipeline"; Files = $null },
        @{ From = (Join-Path $paths.SelfHosting "native"); To = "compiler\native"; Files = $null },
        @{ From = (Join-Path $paths.SelfHosting "interp"); To = "compiler\interp"; Files = $null },
        @{ From = (Join-Path $paths.Repo "cli"); To = "cli"; Files = $null },
        @{ From = (Join-Path $paths.NewRepos "tigr-pe"); To = "new-repos\tigr-pe"; Files = $null },
        @{ From = (Join-Path $paths.NewRepos "tigr-bytesutil"); To = "new-repos\tigr-bytesutil"; Files = $null }
    )
}

function Copy-CompilerSources([hashtable]$paths, [string]$dest, [string[]]$programs) {
    # Copies the *.tg files the compiler needs into <dest>\{self_hosting,new-repos,tests}; returns a
    # hashtable with the same members as Get-RepoPaths for the copy plus Source and Programs.
    foreach ($e in (Get-CompilerSources $paths)) {
        $to = Join-Path $dest $e.To
        New-Item -ItemType Directory -Force $to | Out-Null
        if ($null -ne $e.Files) { foreach ($f in $e.Files) { Copy-Item -LiteralPath (Join-Path $e.From $f) -Destination $to -Force } }
        else { Get-ChildItem -LiteralPath $e.From -Filter "*.tg" -File | ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $to -Force } }
    }
    $tests = Join-Path $dest "tests"
    New-Item -ItemType Directory -Force $tests | Out-Null
    foreach ($n in $programs) { Copy-Item -LiteralPath (Join-Path $paths.Tests "$n.tg") -Destination $tests -Force }
    $sh = Join-Path $dest "compiler"
    $nr = Join-Path $dest "new-repos"
    return @{ Tests = $tests; SelfHosting = $sh; NewRepos = $nr; Source = (Join-Path $sh "main.tg") }
}

# ---- ONO-0443: a bounded pool for the per-program layers (check_native_win, check_interp, check_ssa, check_memrun) ----

function Get-DefaultWorkers {
    # About half the logical processors, at least 1.
    $n = [Environment]::ProcessorCount
    return [Math]::Max(1, [int][Math]::Floor($n / 2))
}

function Remove-Stale([string]$path) {
    # An executable of an earlier run that a dead process still maps cannot be deleted, but it
    # can be renamed: move it aside (the file is scratch either way). A file that cannot even be
    # moved is left alone; the program that needs it then fails with a reason.
    if (-not (Test-Path -LiteralPath $path)) { return }
    try { Remove-Item -LiteralPath $path -Force -ErrorAction Stop }
    catch {
        try { Move-Item -LiteralPath $path ($path + ".locked-" + [guid]::NewGuid().ToString("N").Substring(0, 6)) -Force -ErrorAction Stop } catch { }
    }
}

function Invoke-Captured {
    # Runs a program with stdout/stderr redirected to <stem>.out / <stem>.err and a time limit; returns
    # Code (-999 = killed at the limit), Hex and Text of stdout, Err (stderr text) and Seconds. A process
    # still alive at the limit is killed by its process ID. While it runs its ID is in $global:CheckPidSink
    # (when set), so that the pool can kill it if the whole program has to be given up.
    param([string]$Exe, [string[]]$Arguments = @(), [string]$Stem, [string]$Cwd, [int]$Timeout = 60)
    # Start-Process sometimes hands back no exit code for a process that ended at once: run again.
    for ($try = 0; $try -lt 3; $try++) {
        $r = Invoke-CapturedOnce $Exe $Arguments $Stem $Cwd $Timeout
        if ($null -ne $r.Code) { return $r }
    }
    return $r
}

function Read-BytesRetry([string]$path) {
    # The redirect file can stay locked for a moment after the process ended (a child that inherited the handle).
    for ($i = 0; $i -lt 100; $i++) {
        try {
            # share mode ReadWrite: a handle that another process (or Start-Process itself) still holds open must not stop the read
            $fs = New-Object IO.FileStream($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
            try { $ms = New-Object IO.MemoryStream; $fs.CopyTo($ms); return ,$ms.ToArray() } finally { $fs.Dispose() }
        } catch { if ($i -eq 99) { throw }; Start-Sleep -Milliseconds 100 }
    }
}

function Invoke-CapturedOnce([string]$exe, [string[]]$arguments, [string]$stem, [string]$cwd, [int]$timeout) {
    $so = "$stem.out"; $se = "$stem.err"
    Remove-Stale $so
    if ($arguments.Count -gt 0) {
        $p = Start-Process -FilePath $exe -ArgumentList $arguments -WorkingDirectory $cwd -NoNewWindow -PassThru -RedirectStandardOutput $so -RedirectStandardError $se
    } else {
        $p = Start-Process -FilePath $exe -WorkingDirectory $cwd -NoNewWindow -PassThru -RedirectStandardOutput $so -RedirectStandardError $se
    }
    $null = $p.Handle   # keeps the exit code readable after the process has ended
    $procId = $p.Id
    if ($null -ne $global:CheckPidSink) { $global:CheckPidSink[$procId] = $global:CheckProg }
    $code = -999
    $sw = [Diagnostics.Stopwatch]::StartNew()
    if ($p.WaitForExit($timeout * 1000)) { $p.WaitForExit(); $code = $p.ExitCode } else { try { $p.Kill() } catch { }; $p.WaitForExit() }
    $seconds = $sw.Elapsed.TotalSeconds
    if ($null -ne $global:CheckPidSink) { $global:CheckPidSink.Remove($procId) }
    $bytes = Read-BytesRetry $so
    $errText = [Text.Encoding]::UTF8.GetString((Read-BytesRetry $se))
    return @{ Code = $code; Hex = [BitConverter]::ToString($bytes); Text = [Text.Encoding]::UTF8.GetString($bytes); Err = $errText; Seconds = $seconds }
}

function Short([string]$s) {
    $t = $s -replace "`r?`n", "\n"
    if ($t.Length -gt 300) { return $t.Substring(0, 300) + " ..." }
    return $t
}

function Get-ProgramNames([string]$testsDir, [string[]]$only) {
    # The program list of the layers: the seven self-hosting tests in widening order, then win_test_*.
    $names = @("test_basic", "test_control_flow", "test_nested", "test_strings", "test_lists", "test_classes", "test_dicts")
    $names += @(Get-ChildItem $testsDir -Filter "win_test_*.tg" | Sort-Object Name | ForEach-Object { $_.BaseName })
    if ($only.Count -gt 0) { $names = @($names | Where-Object { $only -contains $_ }) }
    return $names
}

$script:PoolWrapper = @'
param([string]$WorkerText, [string]$Common, $Ctx, [string]$Name)
$ErrorActionPreference = 'Stop'
$global:CheckPidSink = $Ctx.Pids
$global:CheckProg = $Name
$Ctx.Started[$Name] = [Diagnostics.Stopwatch]::StartNew()
try {
    . $Common
    $out = @(& ([scriptblock]::Create($WorkerText)) $Ctx $Name)
    $res = @($out | Where-Object { $_ -is [hashtable] }) | Select-Object -Last 1
    if ($null -eq $res) { $res = @{ Status = "FAIL"; Line = "FAIL      $Name  (worker returned no result)" } }
    $res
} catch {
    @{ Status = "FAIL"; Line = "FAIL      $Name  (worker error: $($_.Exception.Message -replace "`r?`n", ' '))" }
}
'@

function Invoke-ProgramPool {
    # Runs $WorkerText (the text of a scriptblock `param($ctx, $n)` that returns a hashtable with Status and
    # Line, and whatever else the caller counts) once per name, at most $Workers at a time, and returns the
    # results in the order of $Names. Lines are printed in that order as soon as all earlier ones are done,
    # so the log is the same for any -Workers. $Workers = 1 runs in this runspace, one program after the other.
    # A program that takes longer than $ProgramLimitSeconds, or whose worker dies, is a FAIL with a reason;
    # the child processes it started are killed by process ID.
    param([string[]]$Names, [string]$WorkerText, [hashtable]$Context, [int]$Workers = 1, [int]$ProgramLimitSeconds = 1800, [string]$Common)
    $Context.Pids = [hashtable]::Synchronized(@{})
    $Context.Started = [hashtable]::Synchronized(@{})
    $results = @{}
    if ($Workers -le 1) {
        $wrapper = [scriptblock]::Create($script:PoolWrapper)
        foreach ($n in $Names) {
            $r = & $wrapper $WorkerText $Common $Context $n
            $results[$n] = $r
            if ($r.Line) { Write-Host $r.Line }
        }
        $global:CheckPidSink = $null
        return @($Names | ForEach-Object { $results[$_] })
    }
    $pool = [runspacefactory]::CreateRunspacePool(1, $Workers)
    $pool.Open()
    $jobs = @{}
    foreach ($n in $Names) {
        $ps = [powershell]::Create()
        $ps.RunspacePool = $pool
        $null = $ps.AddScript($script:PoolWrapper).AddArgument($WorkerText).AddArgument($Common).AddArgument($Context).AddArgument($n)
        $jobs[$n] = @{ Ps = $ps; Handle = $ps.BeginInvoke() }
    }
    $printed = 0
    while ($printed -lt $Names.Count) {
        foreach ($n in $Names) {
            if ($results.ContainsKey($n)) { continue }
            $j = $jobs[$n]
            if ($j.Handle.IsCompleted) {
                $r = $null
                try { $r = @($j.Ps.EndInvoke($j.Handle) | Where-Object { $_ -is [hashtable] }) | Select-Object -Last 1 } catch { }
                if ($null -eq $r) { $r = @{ Status = "FAIL"; Line = "FAIL      $n  (worker died: $($j.Ps.Streams.Error | Select-Object -First 1))" } }
                $results[$n] = $r
            } elseif ($Context.Started.ContainsKey($n) -and $Context.Started[$n].Elapsed.TotalSeconds -gt $ProgramLimitSeconds) {
                # The program's own time limits did not end it: kill what it started, give it up.
                foreach ($k in @($Context.Pids.Keys)) { if ($Context.Pids[$k] -eq $n) { try { Stop-Process -Id $k -Force -ErrorAction Stop } catch { } } }
                $results[$n] = @{ Status = "FAIL"; Line = "FAIL      $n  (gave up after $ProgramLimitSeconds s; its processes were killed)" }
                try { $null = $j.Ps.BeginStop($null, $null) } catch { }
            }
        }
        while ($printed -lt $Names.Count -and $results.ContainsKey($Names[$printed])) {
            $r = $results[$Names[$printed]]
            if ($r.Line) { Write-Host $r.Line }
            $printed++
        }
        if ($printed -lt $Names.Count) { Start-Sleep -Milliseconds 100 }
    }
    foreach ($n in $Names) { if ($jobs[$n].Handle.IsCompleted) { try { $jobs[$n].Ps.Dispose() } catch { } } }
    try { $pool.Close() } catch { }
    return @($Names | ForEach-Object { $results[$_] })
}
