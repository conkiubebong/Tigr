# compiler/tests/check_leakmatrix.ps1
#
# Leak, memory-safety and wrong-value regression matrix (leakmatrix\cases\*.tg).
# Every case is built natively, debug and --release, with --mem-stats. Comment lines of a
# case say what it must do:
#
#   # N: <n>                   scaled case: run at n and 10n; `live` at exit must not grow
#   # EXPECT: <expression>     its output, a PowerShell expression in $n
#   # EACH: <expression>       its output is the sum over i < n of the expression in $k = i % 10
#   # expect-live-zero         require zero live blocks at each measured size
#   # ARGV                     n is the program argument (otherwise __N__ is replaced by n)
#   # linux-feature: <name>     enable one fixture feature on Linux native builds
#   # expect-out: <line>       fixed case: one line of output, in order; exit status 0
#   # expect-clean-error: <s>  the build is rejected, or the run stops with a message, naming <s>
#
# A case ends as PASS, LEAK, WRONG, CRASH, BUILD or HANG (time or memory limit).
# leakmatrix\known_failures.txt lists the cases that do not pass, as "<case> <status>".
# The check fails on a failure that is not listed, on a listed case that passes and on a
# listed case that fails in another way, so the list only changes together with behaviour.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File check_leakmatrix.ps1 -Compiler <daomai.exe>
#       [-Only case,case] [-Jobs n]
#
# Exit code: 0 when every case ends as recorded, else 1.
param(
    [Parameter(Mandatory = $true)][string]$Compiler,
    [string[]]$Only = @(),
    [int]$Jobs = 0
)
$ErrorActionPreference = 'Stop'
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
$compilerDir = Split-Path -Parent $Compiler
# Linux source builds can omit the executable path from sys.argv.
# Supply the compiler's adjacent runtime before searching the work directory's parents.
$runtimeRoot = if (Test-Path -LiteralPath (Join-Path $compilerDir "runtime/str.tg") -PathType Leaf) { $compilerDir } else { "" }
$suite = Join-Path $PSScriptRoot "leakmatrix"
$work = Join-Path ([IO.Path]::GetTempPath()) ("tigr-leak-" + [Guid]::NewGuid().ToString("N"))
if ($Jobs -le 0) { $Jobs = [Math]::Max(1, [Math]::Min(8, [Environment]::ProcessorCount)) }
$Only = @($Only | ForEach-Object { $_ -split ',' } | Where-Object { $_ })

$known = @{}
foreach ($line in Get-Content -LiteralPath (Join-Path $suite "known_failures.txt")) {
    if ($line -match '^\s*(#|$)') { continue }
    $fields = -split $line
    $known[$fields[0]] = $fields[1]
}

$runCase = {
    param([string]$Path, [string]$Compiler, [string]$Work, [string]$Modules, [string]$RuntimeRoot)
    $ErrorActionPreference = 'Stop'

    function Invoke-Limited([string]$exe, [string]$arguments, [int]$seconds) {
        $psi = New-Object Diagnostics.ProcessStartInfo
        $psi.FileName = $exe
        $psi.Arguments = $arguments
        $psi.WorkingDirectory = $Work
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
        $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
        $p = [Diagnostics.Process]::Start($psi)
        try {
            $out = $p.StandardOutput.ReadToEndAsync()
            $err = $p.StandardError.ReadToEndAsync()
            $watch = [Diagnostics.Stopwatch]::StartNew()
            while (-not $p.WaitForExit(50)) {
                $p.Refresh()
                if ($watch.Elapsed.TotalSeconds -gt $seconds -or $p.PrivateMemorySize64 -gt 1GB) {
                    try { $p.Kill() } catch { }
                    $p.WaitForExit()
                    return @{ Hung = $true; Code = -1; Out = ""; Err = "" }
                }
            }
            $p.WaitForExit()
            return @{ Hung = $false; Code = $p.ExitCode; Out = $out.Result; Err = $err.Result }
        } finally {
            try {
                if (!$p.HasExited) {
                    $p.Kill()
                    $p.WaitForExit()
                }
            } finally {
                $p.Dispose()
            }
        }
    }

    function ConvertTo-Line([string]$text) { return ($text.TrimEnd() -replace "`r", "") -replace "`n", "|" }

    $name = [IO.Path]::GetFileNameWithoutExtension($Path)
    $source = [IO.File]::ReadAllText($Path)
    $linuxFeature = if ($IsLinux -and $source -match '(?m)^# linux-feature: ([A-Za-z0-9_-]+)[ \t]*\r?$') { $Matches[1] } else { "" }
    $base = 0
    if ($source -match '(?m)^# N: (\d+)') { $base = [long]$Matches[1] }
    $expectLiveZero = $source -match '(?m)^# expect-live-zero[ \t]*\r?$'
    $argv = $source -match '(?m)^# ARGV\b'
    $each = if ($source -match '(?m)^# EACH: ([^\r\n]+)') { $Matches[1] } else { "" }
    $formula = if ($source -match '(?m)^# EXPECT: ([^\r\n]+)') { $Matches[1] } else { "" }
    $lines = @([regex]::Matches($source, '(?m)^# expect-out: ?([^\r\n]*)') | ForEach-Object { $_.Groups[1].Value })
    $cleanError = if ($source -match '(?m)^# expect-clean-error: ?([^\r\n]*)') { $Matches[1].Trim() } else { $null }
    $sizes = if ($base -gt 0) { @($base, (10 * $base)) } else { @(0) }

    foreach ($mode in "debug", "release") {
        $live = @()
        $exe = ""
        foreach ($n in $sizes) {
            if ($exe -eq "" -or -not $argv) {
                $stem = Join-Path $Work "$name.$mode.$n"
                [IO.File]::WriteAllText("$stem.tg", $source.Replace("__N__", "$n"))
                $exe = "$stem.exe"
                $arguments = "build `"$stem.tg`" --no-cache --mem-stats"
                if ($linuxFeature -ne "") { $arguments += " --features $linuxFeature" }
                if ($RuntimeRoot -ne "") { $arguments += " --path `"$RuntimeRoot`"" }
                $arguments += " --path `"$Modules`" -o `"$exe`""
                if ($mode -eq "release") { $arguments += " --release" }
                $built = Invoke-Limited $Compiler $arguments 300
                if ($built.Hung) { return @{ Name = $name; Status = "HANG"; Note = "$mode build did not finish" } }
                if ($built.Code -ne 0 -or -not (Test-Path $exe)) {
                    $text = ($built.Out + $built.Err).Trim()
                    if ($null -ne $cleanError -and $text -match [regex]::Escape($cleanError) -and $text -notmatch 'trap:') { break }
                    return @{ Name = $name; Status = "BUILD"; Note = "$mode exit $($built.Code): $text" }
                }
            }
            $run = Invoke-Limited $exe $(if ($argv) { "$n" } else { "" }) 120
            if ($run.Hung) { return @{ Name = $name; Status = "HANG"; Note = "$mode n=$n over the time or memory limit" } }
            $got = ConvertTo-Line $run.Out
            $message = "$mode n=$n exit $($run.Code): $($run.Err.Trim())"
            if ($null -ne $cleanError) {
                if (@(1, 70, 71) -notcontains $run.Code) {
                    $status = if ($run.Code -eq 0) { "WRONG" } else { "CRASH" }
                    return @{ Name = $name; Status = $status; Note = "$message output $got" }
                }
                if ($run.Err -notmatch [regex]::Escape($cleanError)) { return @{ Name = $name; Status = "WRONG"; Note = $message } }
                continue
            }
            if ($run.Code -ne 0) { return @{ Name = $name; Status = "CRASH"; Note = $message } }
            if ($base -gt 0) {
                if ($each -ne "") {
                    $sum = [long]0
                    for ($k = 0; $k -lt 10; $k++) { $sum += [long](Invoke-Expression $each) }
                    $want = "$($sum * ($n / 10))"
                } else {
                    $value = Invoke-Expression $formula
                    if ($value -is [string]) { $want = $value } else { $want = ([decimal]$value).ToString("0", [Globalization.CultureInfo]::InvariantCulture) }
                }
            } else {
                $want = $lines -join "|"
            }
            if ($got -cne $want) { return @{ Name = $name; Status = "WRONG"; Note = "$mode n=$n output '$got' want '$want'" } }
            if ($base -gt 0 -or $expectLiveZero) {
                if ($run.Err -notmatch '(?m)^mem: alloc=\d+ free=\d+ live=(\d+)(?=\s|$)') { return @{ Name = $name; Status = "CRASH"; Note = "$message (no mem line)" } }
                $blocks = [long]$Matches[1]
                if ($expectLiveZero -and $blocks -ne 0) {
                    return @{ Name = $name; Status = "LEAK"; Note = "$mode n=$n expected zero live blocks, got $blocks" }
                }
                $live += $blocks
            }
        }
        if ($live.Count -eq 2 -and $live[1] -gt $live[0]) {
            return @{ Name = $name; Status = "LEAK"; Note = "$mode live $($live[0]) -> $($live[1])" }
        }
    }
    return @{ Name = $name; Status = "PASS"; Note = "" }
}

$cases = @(Get-ChildItem (Join-Path $suite "cases") -Filter *.tg | Sort-Object Name)
if ($Only.Count -gt 0) { $cases = @($cases | Where-Object { $Only -contains $_.BaseName }) }
$clock = [Diagnostics.Stopwatch]::StartNew()
$pool = $null
$pending = [System.Collections.Generic.List[object]]::new()
$shells = [System.Collections.Generic.HashSet[PowerShell]]::new()
$directory = New-Item -ItemType Directory -Path $work -ErrorAction Stop
try {
    $pool = [RunspaceFactory]::CreateRunspacePool(1, $Jobs)
    $pool.Open()
    foreach ($case in $cases) {
        $shell = [PowerShell]::Create()
        [void]$shells.Add($shell)
        $shell.RunspacePool = $pool
        [void]$shell.AddScript($runCase).AddArgument($case.FullName).AddArgument($Compiler).AddArgument($work).AddArgument((Join-Path $suite "modules")).AddArgument($runtimeRoot)
        $pending.Add(@{ Name = $case.BaseName; Shell = $shell; Handle = $shell.BeginInvoke() })
    }

    $pass = 0
    $expected = 0
    $fail = 0
    foreach ($job in $pending) {
        try { $result = @($job.Shell.EndInvoke($job.Handle))[-1] }
        catch { $result = @{ Status = "ERROR"; Note = "$_" } }
        $job.Shell.Dispose()
        [void]$shells.Remove($job.Shell)
        $name = $job.Name
        $status = $result.Status
        $note = ($result.Note -replace '\s+', ' ')
        if ($note.Length -gt 300) { $note = $note.Substring(0, 300) }
        if ($known.ContainsKey($name)) {
            if ($status -ceq $known[$name]) { $expected++ }
            elseif ($status -eq "PASS") { $fail++; Write-Host "FIXED $name : passes now; remove it from leakmatrix\known_failures.txt" }
            else { $fail++; Write-Host "CHANGED $name : $($known[$name]) -> $status : $note" }
        } elseif ($status -eq "PASS") { $pass++ }
        else { $fail++; Write-Host "FAIL $name $status : $note" }
    }
} finally {
    try {
        foreach ($shell in $shells) {
            $shell.Dispose()
        }
        if ($null -ne $pool) { $pool.Dispose() }
    } finally {
        # Only remove the unique directory created by this invocation.
        if ($directory.FullName -ne [IO.Path]::GetFullPath($work)) { throw "Unexpected test directory: $directory" }
        Remove-Item -LiteralPath $directory.FullName -Recurse -Force -ErrorAction Stop
    }
}
if ($Only.Count -eq 0) {
    foreach ($name in $known.Keys) {
        if (-not (Test-Path (Join-Path $suite "cases\$name.tg"))) { $fail++; Write-Host "STALE $name : listed as known, but there is no such case" }
    }
}
Write-Host ("SUMMARY cases={0} pass={1} known={2} fail={3} seconds={4:F0}" -f $cases.Count, $pass, $expected, $fail, $clock.Elapsed.TotalSeconds)
if ($fail -gt 0 -or $cases.Count -eq 0) { exit 1 }
exit 0
