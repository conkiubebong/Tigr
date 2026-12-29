# compiler/tests/check_all.ps1  (ONO-0434, plan section 5)
#
# One entry point for a gate of the self-hosting test plan (planning/qa/selfhost-test-plan.md):
#
#   -Gate merge   L0 fixed point, L1 native programs, L2 interpreter, L4 ownership verdicts,
#                 plus every layer script that exists and is listed under "merge" below
#   -Gate round   merge + L3 strictness, L2 SSA, L2 in-memory run, L4m --mem-stats, L5 corpus (when
#                 their scripts exist), L9 determinism, L10 cost record (recorded only, never fails)
#   -Gate full    round + L2 WebAssembly + the ownership checker's self-check
#
# The native compiler (stage 2 of check_selfhost_fixedpoint.ps1) is built once, by L0, and every later
# layer receives it through -Compiler. A layer whose script is not in this tree yet is reported ABSENT
# (not passed; it does not fail the gate but is never counted as a pass) and is picked up as soon as the
# file appears: check_strict.ps1, check_ssa.ps1, check_memrun.ps1, check_corpus.ps1. Convention for
# such scripts: parameters -Tigr and -Compiler (only those they declare are passed), a `SUMMARY k=v ...`
# line, exit code 0 = pass.
#
# Output: one line per layer (id, name, OK|FAIL|ABSENT|BLOCKED, detail, seconds), then `GATE <name>: PASS|FAIL`.
# Exit code 0 on PASS, 1 on FAIL. Full output of every layer: <repo>\.scratch\check_all\<gate>\<layer>.log.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File check_all.ps1 -Gate merge|round|full
#       [-Tigr <oracle tigr.exe>] [-OwnTigr <tigr.exe with the ownership reference>] [-Json <path>] [-ReuseStage1]
#
# -Tigr default: <control>\.scratch\bin-sh2\tigr.exe (found from a worktree too).
# -OwnTigr default: the same binary as -Tigr (since ONO-0432).   -Json default: <repo>\.scratch\check_all\<gate>.json.
# -ReuseStage1: pass through to the fixed-point script (skips the 10-20 s interpreted stage 1 when fresh).

param(
    [Parameter(Mandatory = $true)][ValidateSet("merge", "round", "full")][string]$Gate,
    [string]$Tigr = "",
    [string]$OwnTigr = "",
    [string]$Json = "",
    [switch]$ReuseStage1,
    [int]$LayerTimeoutSeconds = 3600
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot "check_common.ps1")
Initialize-Tmp
$paths = Get-RepoPaths $PSScriptRoot
if ($Tigr -eq "") { $Tigr = Find-Oracle $paths }
if ($OwnTigr -eq "") { $OwnTigr = Find-OwnOracle $paths }
if (-not (Test-Path $Tigr)) { Write-Host "check_all: oracle tigr.exe not found: $Tigr (give -Tigr)"; exit 99 }
$Tigr = (Resolve-Path $Tigr).Path
$ownFound = Test-Path $OwnTigr
if ($ownFound) { $OwnTigr = (Resolve-Path $OwnTigr).Path }
$git = Find-Git
$state = Get-GitState $git $paths.Repo
$logDir = Join-Path $paths.Repo (".scratch\check_all\" + $Gate)
if (Test-Path $logDir) { Remove-Item $logDir -Recurse -Force }
New-Item -ItemType Directory -Force $logDir | Out-Null
if ($Json -eq "") { $Json = Join-Path $paths.Repo (".scratch\check_all\" + $Gate + ".json") }
$compiler = Join-Path $paths.Fixed "tigrc2.exe"

# ---- the layers of each gate ------------------------------------------------------------------------
# Kind: how to build the arguments and read the result.  Needs: layers that must have passed first.
$layers = @()
$layers += @{ Id = "L0"; Name = "fixedpoint"; Script = "check_selfhost_fixedpoint.ps1"; Needs = @(); Gates = "merge round full"
              Args = @("-Tigr", $Tigr, "-NoPrograms") + $(if ($ReuseStage1) { @("-ReuseStage1") } else { @() }) }
$layers += @{ Id = "L1"; Name = "native"; Script = "check_native_win.ps1"; Needs = @("L0"); Gates = "merge round full"
              Args = @("-Tigr", $Tigr, "-Compiler", $compiler) }
$layers += @{ Id = "L2i"; Name = "interp"; Script = "check_interp.ps1"; Needs = @("L0"); Gates = "merge round full"
              Args = @("-Compiler", $compiler, "-Scratch", (Join-Path $logDir "interp")) }
# ONO-0457: L4 also checks the classifier and that the compiler's own sources are strict-clean (ADR-0023
# decision 8) with the native compiler of L0.
$layers += @{ Id = "L4"; Name = "ownership"; Script = "check_ownership.ps1"; Needs = @("L0"); Gates = "merge round full"
              Args = @("-Tigr", $OwnTigr, "-Compiler", $compiler); RequiresOwn = $true }
$layers += @{ Id = "L3"; Name = "strict"; Script = "check_strict.ps1"; Needs = @("L0"); Gates = "round full"; Generic = $true }
$layers += @{ Id = "L2s"; Name = "ssa"; Script = "check_ssa.ps1"; Needs = @("L0"); Gates = "round full"; Generic = $true }
$layers += @{ Id = "L2p"; Name = "ssa-packed-release"; Script = "check_ssa_packed_release.ps1"; Needs = @("L0"); Gates = "merge round full"
              Args = @("-Compiler", $compiler) }
$layers += @{ Id = "L2m"; Name = "memrun"; Script = "check_memrun.ps1"; Needs = @("L0"); Gates = "round full"; Generic = $true }
# ONO-0480: `--mem-stats` (ONO-0467, MEMORY.md step M0): the plan's L4 "allocations and frees counted".
$layers += @{ Id = "L4m"; Name = "memstats"; Script = "check_memstats.ps1"; Needs = @("L0"); Gates = "round full"; Generic = $true }
$layers += @{ Id = "L4t"; Name = "ownership-trace"; Script = "check_win_ownership_trace.ps1"; Needs = @("L0"); Gates = "merge round full"
              Args = @("-Compiler", $compiler) }
# ONO-0495 (MEMORY.md step M2): retain / release / destroy, hand-written MIR programs.
$layers += @{ Id = "L4g"; Name = "mem"; Script = "check_mem.ps1"; Needs = @(); Gates = "round full"
              Args = @("-Tigr", $Tigr) }
$layers += @{ Id = "L4f"; Name = "exit-cleanup"; Script = "check_exit_cleanup.ps1"; Needs = @("L0"); Gates = "round full"
              Args = @("-Compiler", $compiler) }
$layers += @{ Id = "L4h"; Name = "leak-hypotheses"; Script = "check_leak_hypotheses.ps1"; Needs = @("L0"); Gates = "round full"
              Args = @("-Compiler", $compiler) }
$layers += @{ Id = "L4f"; Name = "float-exit"; Script = "check_float_exit.ps1"; Needs = @("L0"); Gates = "round full"
              Args = @("-Compiler", $compiler) }
$layers += @{ Id = "L4d"; Name = "definite-assignment"; Script = "check_definite_assignment.ps1"; Needs = @("L0"); Gates = "merge round full"
              Args = @("-Compiler", $compiler) }
$layers += @{ Id = "L4l"; Name = "leak-matrix"; Script = "check_leakmatrix.ps1"; Needs = @("L0"); Gates = "merge round full"
              Args = @("-Compiler", $compiler) }
$layers += @{ Id = "L6"; Name = "limits"; Script = "check_limits.ps1"; Needs = @("L0"); Gates = "merge round full"
              Args = @("-Compiler", $compiler) }
$layers += @{ Id = "L4h"; Name = "runtime-precedence"; Script = "check_runtime_precedence.ps1"; Needs = @("L0"); Gates = "merge round full"
              Args = @("-Compiler", $compiler) }
$layers += @{ Id = "L5"; Name = "corpus"; Script = "check_corpus.ps1"; Needs = @("L0"); Gates = "round full"; Generic = $true }
$layers += @{ Id = "L9"; Name = "determinism"; Script = "check_determinism.ps1"; Needs = @("L0"); Gates = "round full"
              Args = @("-Compiler", $compiler) }
$layers += @{ Id = "L8"; Name = "fuzz"; Script = "check_fuzz.ps1"; Needs = @("L0"); Gates = "round full"; Generic = $true }
$layers += @{ Id = "L10"; Name = "cost"; Script = "record_cost.ps1"; Needs = @("L0"); Gates = "round full"; RecordOnly = $true
              Args = @("-Compiler", $compiler) }
$layers += @{ Id = "L2w"; Name = "wasm"; Script = "check_wasm.ps1"; Needs = @("L0"); Gates = "full"
              Args = @("-Daomai", $compiler) }
$layers += @{ Id = "L4s"; Name = "own-self"; Script = "check_ownership.ps1"; Needs = @(); Gates = "full"
              Args = @("-Tigr", $OwnTigr, "-SelfCheck"); RequiresOwn = $true }

function Read-Counts([string[]]$lines) {
    # key=value tokens of the last SUMMARY line (and the last IMAGES line), as an ordered hashtable
    $counts = [ordered]@{}
    foreach ($prefix in @("SUMMARY", "IMAGES")) {
        $line = @($lines | Where-Object { $_ -match ("^" + $prefix + ":? ") }) | Select-Object -Last 1
        if ($line) { foreach ($m in [regex]::Matches($line, "([A-Za-z0-9_-]+)=(-?[0-9.]+)")) { $key = $m.Groups[1].Value; if ($prefix -eq "IMAGES") { $key = "images_" + $key }; $counts[$key] = [double]$m.Groups[2].Value } }
    }
    return $counts
}

$results = @()
$statusOf = @{}
$gateFail = $false
$gateSw = [Diagnostics.Stopwatch]::StartNew()
$compilerInfo = $null

foreach ($layer in $layers) {
    if (($layer.Gates -split " ") -notcontains $Gate) { continue }
    $res = [ordered]@{ layer = $layer.Id; name = $layer.Name; script = $layer.Script; status = ""; detail = ""; seconds = 0.0; counts = [ordered]@{}; log = "" }
    $scriptPath = Join-Path $PSScriptRoot $layer.Script
    $blockedBy = @($layer.Needs | Where-Object { $statusOf[$_] -ne "OK" })
    if (-not (Test-Path $scriptPath)) {
        $res.status = "ABSENT"; $res.detail = "$($layer.Script) is not in this tree"
    } elseif ($blockedBy.Count -gt 0) {
        $res.status = "BLOCKED"; $res.detail = "needs " + ($blockedBy -join ", ")
        $gateFail = $true
    } elseif ($layer.RequiresOwn -and -not $ownFound) {
        $res.status = "FAIL"; $res.detail = "ownership reference tigr.exe not found: $OwnTigr (give -OwnTigr)"
        $gateFail = $true
    } else {
        $argsList = @()
        if ($layer.Generic) {
            # a script the plan names but this tree lacks: pass only what it declares
            $declared = (Get-Command $scriptPath).Parameters.Keys
            if ($declared -contains "Tigr") { $argsList += @("-Tigr", $Tigr) }
            if ($declared -contains "Compiler") { $argsList += @("-Compiler", $compiler) }
        } else { $argsList = $layer.Args }
        $log = Join-Path $logDir ($layer.Id + "-" + $layer.Name + ".log")
        $res.log = $log
        $argText = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", (Quote-Arg $scriptPath)) + @($argsList | ForEach-Object { if ($_ -match '[^\x21-\x7e]') { Quote-Arg $_ } else { $_ } })
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $p = Start-Process -FilePath "powershell.exe" -ArgumentList $argText -WorkingDirectory $paths.Repo -NoNewWindow -PassThru -RedirectStandardOutput $log -RedirectStandardError ($log + ".err")
        $null = $p.Handle
        $code = -999
        if ($p.WaitForExit($LayerTimeoutSeconds * 1000)) { $p.WaitForExit(); $code = $p.ExitCode } else { try { & taskkill /F /T /PID $p.Id | Out-Null } catch { }; $p.WaitForExit() }
        $res.seconds = [Math]::Round($sw.Elapsed.TotalSeconds, 1)
        $lines = @(Get-Content $log -Encoding UTF8) + @(Get-Content ($log + ".err") -Encoding UTF8 -ErrorAction SilentlyContinue)
        $res.counts = Read-Counts $lines
        $ok = ($code -eq 0)
        $last = ($lines | Where-Object { $_.Trim() -ne "" } | Select-Object -Last 1)
        switch ($layer.Id) {
            "L0" {
                $fp = @($lines | Where-Object { $_ -match "^FIXEDPOINT-(OK|FAIL) " }) | Select-Object -Last 1
                if ($ok -and (Test-Path $compiler) -and $fp -match "^FIXEDPOINT-OK") {
                    $size = (Get-Item $compiler).Length
                    $sha = Get-Sha256 $compiler
                    $compilerInfo = [ordered]@{ path = $compiler; bytes = $size; sha256 = $sha }
                    $res.counts["bytes"] = $size
                    $res.detail = "$size bytes"
                    if ($fp -match "stage 1 ([0-9.]+) s") { $res.counts["stage1_seconds"] = [double]$Matches[1] }
                    if ($fp -match "stage 2 ([0-9.]+) s") { $res.counts["stage2_seconds"] = [double]$Matches[1] }
                } else { $ok = $false; $res.detail = if ($fp) { $fp -replace "^FIXEDPOINT-FAIL ", "" } else { "no result line (exit=$code)" } }
            }
            "L1" {
                $c = $res.counts
                if ($c.Contains("programs")) { $res.detail = "programs=$($c['programs']) pass=$($c['pass']) diff-ref=$($c['diff-ref']) fail=$($c['fail']) images-identical=$($c['images_identical'])" }
                if (-not $c.Contains("fail") -or $c["fail"] -ne 0 -or -not $c.Contains("images_different") -or $c["images_different"] -ne 0) { $ok = $false }
                if ($res.detail -eq "") { $res.detail = "no SUMMARY (exit=$code)" }
            }
            "L2i" {
                $c = $res.counts
                if ($c.Contains("programs")) { $res.detail = "programs=$($c['programs']) pass=$($c['pass']) fail=$($c['fail'])" }
                if (-not $c.Contains("fail") -or $c["fail"] -ne 0) { $ok = $false }
                if ($res.detail -eq "") { $res.detail = "no SUMMARY (exit=$code)" }
            }
            "L10" {
                $c = $res.counts
                if ($c.Contains("seconds")) { $res.detail = ("median {0:N2} s, {1} bytes, peak {2:N0} MB, flags={3}" -f $c["seconds"], $c["bytes"], ($c["peak_bytes"] / 1MB), $c["flags"]) }
                else { $res.detail = "no SUMMARY (exit=$code)" }
                $ok = $true   # recorded only: never fails the gate
                if ($code -ne 0) { $res.detail += " (record failed, exit=$code, ignored)" }
            }
            default {
                $c = $res.counts
                $res.detail = (($c.Keys | ForEach-Object { "$_=$($c[$_])" }) -join " ")
                if ($c.Contains("fail") -and $c["fail"] -ne 0) { $ok = $false }
                if ($res.detail -eq "") { $res.detail = "exit=$code; $last" }
                elseif (-not $ok) { $res.detail += " (exit=$code)" }
            }
        }
        if ($code -eq -999) { $ok = $false; $res.detail = "timed out after $LayerTimeoutSeconds s" }
        if ($ok) { $res.status = "OK" } else { $res.status = "FAIL"; $gateFail = $true }
    }
    $statusOf[$layer.Id] = $res.status
    $results += [pscustomobject]$res
    Write-Host ("{0,-4} {1,-12} {2,-7} {3}  {4:N1} s" -f $layer.Id, $layer.Name, $res.status, $res.detail, $res.seconds)
}

$verdict = if ($gateFail) { "FAIL" } else { "PASS" }
Write-Host ("GATE {0}: {1}   ({2:N0} s, commit {3}{4}, oracle sha256 {5})" -f $Gate, $verdict, $gateSw.Elapsed.TotalSeconds, $state.Commit, $(if ($state.Dirty) { " dirty" } else { "" }), (Get-Sha256 $Tigr).Substring(0, 12))

$doc = [ordered]@{
    gate = $Gate
    result = $verdict
    date = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    commit = $state.Commit
    dirty = $state.Dirty
    seconds = [Math]::Round($gateSw.Elapsed.TotalSeconds, 1)
    oracle = [ordered]@{ path = $Tigr; sha256 = (Get-Sha256 $Tigr) }
    ownership_reference = $(if ($ownFound) { [ordered]@{ path = $OwnTigr; sha256 = (Get-Sha256 $OwnTigr) } } else { $null })
    compiler = $compilerInfo
    layers = $results
}
New-Item -ItemType Directory -Force (Split-Path $Json -Parent) | Out-Null
[IO.File]::WriteAllText($Json, ($doc | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding($false)))
Write-Host "result: $Json"
if ($gateFail) { exit 1 }
exit 0
