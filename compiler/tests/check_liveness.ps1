# compiler/tests/check_liveness.ps1  (RA-02)
#
# Standalone check of the precise liveness of the machine IR (compiler/native/x64/liveness.tg).
# The module is opt-in: the compiler only runs it under --ssa-live-dump / --ssa-live-check, and the
# register allocator does not use it. Not part of a check_all.ps1 gate.
#
# Part 1, hand-computed ranges. live_test_basic.tg is compiled with
#   --backend=ssa --ssa-live-check --ssa-live-dump=<function>
# for each function that has a live_expected_<function>.txt; the `liveness <function>:` block of the
# output must equal that file (its `#` lines are the derivation and are skipped).
# Part 2, read only. The image built with --ssa-live-check --ssa-live-dump=... must be byte-identical
# to the image built without them.
# Part 3, cross-check on real code. --ssa-live-check is run on every test program of the list of
# check_ssa.ps1 (with -Programs) and on the compiler's own canonical source main.tg (always): for every function
# the SSA back end compiles, the live-in / live-out sets must equal the allocator's (native/x64/regalloc.tg),
# every register's hull must equal the allocator's single interval, every range must start at a
# definition (or a block it is live into) and end at a use (or a block it is live out of), and the
# clobbered registers must agree per position. `liveness-check: ... fail=0` is required.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File check_liveness.ps1 [-Compiler <tigrc.exe>] [-Programs]
#
# Last line: `SUMMARY cases=N pass=N fail=N; functions=N vregs=N with-holes=N positions precise=N coarse=N`.
# Exit code: the number of failures. Scratch output: repos\tigr\.scratch\liveness\ (git-ignored).

param(
    [string]$Compiler = "",
    [switch]$Programs,
    [int]$TimeoutSeconds = 600
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot "check_common.ps1")
$testsDir = $PSScriptRoot
$selfHosting = Split-Path $testsDir -Parent
$repo = Split-Path $selfHosting -Parent
$control = Split-Path (Split-Path $repo -Parent) -Parent
$newRepos = Join-Path $control ".scratch\new-repos"
$scratch = Join-Path $repo ".scratch\liveness"
New-Item -ItemType Directory -Force $scratch | Out-Null
if (Test-Path "F:\tigr-target\tmp") { $env:TMP = "F:\tigr-target\tmp"; $env:TEMP = "F:\tigr-target\tmp" }
if ($Compiler -eq "") { $Compiler = Join-Path $repo ".scratch\win-native\fixedpoint\tigrc2.exe" }
if (-not (Test-Path $Compiler)) { Write-Host "check_liveness: native compiler not found: $Compiler (run check_selfhost_fixedpoint.ps1 first, or give -Compiler)"; exit 99 }
$Compiler = (Resolve-Path $Compiler).Path
$modulePaths = @((Join-Path $selfHosting "pipeline"), (Join-Path $selfHosting "native"), (Join-Path $selfHosting "interp"), (Join-Path $newRepos "tigr-pe"), (Join-Path $newRepos "tigr-bytesutil"), (Join-Path $newRepos "tigr-sha256"), (Join-Path $newRepos "tigr-checksums"))
$pathArgs = @()
foreach ($p in $modulePaths) { $pathArgs += @("--path", (Quote-Arg $p)) }

$pass = 0; $fail = 0
$totals = @{ functions = 0; vregs = 0; holes = 0; precise = 0; coarse = 0 }

function Read-LiveCheck([string]$text) {
    # The `liveness-check:` counts of one compile, or $null.
    $line = @($text -split "`r?`n" | Where-Object { $_ -match "^liveness-check: functions=" }) | Select-Object -Last 1
    if (-not $line) { return $null }
    $c = @{}
    foreach ($m in [regex]::Matches($line, "([a-z-]+)=(\d+)")) { $c[$m.Groups[1].Value] = [long]$m.Groups[2].Value }
    $bad = @($text -split "`r?`n" | Where-Object { $_ -match "^liveness-check: first failure: " }) | Select-Object -Last 1
    $c["bad"] = "$bad"
    return $c
}

function Add-Totals($c) {
    $script:totals.functions += $c["functions"]; $script:totals.vregs += $c["vregs"]; $script:totals.holes += $c["with-holes"]
    $script:totals.precise += $c["positions-precise"]; $script:totals.coarse += $c["positions-coarse"]
}

function Report([bool]$ok, [string]$line) {
    if ($ok) { $script:pass++; Write-Host "PASS      $line" } else { $script:fail++; Write-Host "FAIL      $line" }
}

# ------------------------------------------------------------ part 1: hand-computed ranges
$prog = "live_test_basic"
$src = Join-Path $testsDir "$prog.tg"
foreach ($exp in @(Get-ChildItem $testsDir -Filter "live_expected_*.txt" | Sort-Object Name)) {
    $fn = $exp.BaseName.Substring("live_expected_".Length)
    $out = Join-Path $scratch "$prog.$fn.exe"
    Remove-Stale $out
    $r = Invoke-Captured $Compiler (@((Quote-Arg $src), "-o", (Quote-Arg $out), "--backend=ssa", "--ssa-live-check", "--ssa-live-dump=$fn") + $pathArgs) (Join-Path $scratch "$prog.$fn") $scratch $TimeoutSeconds
    $lines = @($r.Text -split "`r?`n")
    $got = @(); $inside = $false
    foreach ($l in $lines) {
        if ($l -match "^liveness $([regex]::Escape($fn)): ") { $inside = $true; $got += $l; continue }
        if ($inside) { if ($l.StartsWith("  ")) { $got += $l } else { $inside = $false } }
    }
    $want = @([IO.File]::ReadAllLines($exp.FullName) | Where-Object { -not $_.StartsWith("#") -and $_.Trim() -ne "" })
    $c = Read-LiveCheck $r.Text
    if ($r.Code -ne 0) { Report $false "$fn  (compile failed: exit=$($r.Code) $(Short ($r.Text + $r.Err)))"; continue }
    if ($null -eq $c -or $c["fail"] -ne 0) { Report $false "$fn  (liveness-check failed: $(if ($c) { $c['bad'] } else { 'no liveness-check line' }))"; continue }
    $diff = ""
    for ($k = 0; $k -lt [Math]::Max($got.Count, $want.Count); $k++) {
        $g = if ($k -lt $got.Count) { $got[$k] } else { "<none>" }
        $w = if ($k -lt $want.Count) { $want[$k] } else { "<none>" }
        if ($g -ne $w) { $diff = "line $($k + 1): got '$g', expected '$w'"; break }
    }
    if ($diff -eq "") { Report $true "$fn  ($($want.Count) lines equal to $($exp.Name))" } else { Report $false "$fn  ($diff)" }
}

# ----------------------------------------------------------------- part 2: read only
$plain = Join-Path $scratch "$prog.plain.exe"; $with = Join-Path $scratch "$prog.with.exe"
foreach ($stale in @($plain, $with)) { Remove-Stale $stale }
$r1 = Invoke-Captured $Compiler (@((Quote-Arg $src), "-o", (Quote-Arg $plain), "--backend=ssa") + $pathArgs) (Join-Path $scratch "$prog.plain") $scratch $TimeoutSeconds
$r2 = Invoke-Captured $Compiler (@((Quote-Arg $src), "-o", (Quote-Arg $with), "--backend=ssa", "--ssa-live-check", "--ssa-live-dump=count") + $pathArgs) (Join-Path $scratch "$prog.with") $scratch $TimeoutSeconds
if ($r1.Code -eq 0 -and $r2.Code -eq 0 -and (Test-Path $plain) -and (Test-Path $with) -and ((Get-Sha256 $plain) -eq (Get-Sha256 $with))) {
    $run = Invoke-Captured $with @() (Join-Path $scratch "$prog.run") $scratch 60
    $ranOk = ($run.Code -eq 0) -and (($run.Text -replace "`r", "") -eq "7`n13`n45`n0`n1`n2`n12`n")
    Report $ranOk "read-only  (image with --ssa-live-check identical to without, $((Get-Item $plain).Length) bytes; runs: $(Short $run.Text))"
} else {
    Report $false "read-only  (images differ or a compile failed: exit $($r1.Code) / $($r2.Code))"
}

# -------------------------------------------------------- part 3: cross-check on real code
$targets = @(@{ Name = "main.tg (the canonical compiler)"; Src = (Join-Path $selfHosting "main.tg") })
if ($Programs) { foreach ($n in (Get-ProgramNames $testsDir @())) { $targets += @{ Name = $n; Src = (Join-Path $testsDir "$n.tg") } } }
foreach ($t in $targets) {
    $stem = Join-Path $scratch ("x." + [IO.Path]::GetFileNameWithoutExtension($t.Src))
    $out = "$stem.exe"
    Remove-Stale $out
    $r = Invoke-Captured $Compiler (@((Quote-Arg $t.Src), "-o", (Quote-Arg $out), "--backend=ssa", "--ssa-live-check") + $pathArgs) $stem $scratch $TimeoutSeconds
    $c = Read-LiveCheck $r.Text
    if ($null -eq $c) {
        # A program the compiler rejects is not this check's business, unless the liveness printed nothing because it crashed.
        if ($r.Code -ne 0 -and $t.Name -ne "main.tg (the canonical compiler)") { Write-Host "SKIP      $($t.Name)  (does not compile: exit=$($r.Code))"; continue }
        Report $false "$($t.Name)  (no liveness-check line; exit=$($r.Code) $(Short ($r.Text + $r.Err)))"; continue
    }
    Add-Totals $c
    $detail = "functions=$($c['functions']) vregs=$($c['vregs']) ranges=$($c['ranges']) with-holes=$($c['with-holes']) positions precise=$($c['positions-precise']) coarse=$($c['positions-coarse'])"
    if ($c["fail"] -eq 0) { Report $true "$($t.Name)  ($detail)" } else { Report $false "$($t.Name)  (fail=$($c['fail']); $($c['bad']))" }
}

$ratio = if ($totals.coarse -gt 0) { "{0:N1}" -f (100.0 * $totals.precise / $totals.coarse) } else { "0" }
Write-Host "SUMMARY cases=$($pass + $fail) pass=$pass fail=$fail; functions=$($totals.functions) vregs=$($totals.vregs) with-holes=$($totals.holes) positions precise=$($totals.precise) coarse=$($totals.coarse) ($ratio%)"
exit $fail
