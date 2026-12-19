# compiler/tests/check_determinism.ps1  (ONO-0434, plan layer L9)
#
# The native compiler must write the same bytes for the same sources, whatever the circumstances.
# It compiles the canonical compiler entrypoint (main.tg) and five test programs under six variants:
#   base    the sources in place, working directory = scratch, TMP = scratch/base-tmp
#   again   the same, a second time in a row
#   cwd     another working directory
#   tmp     another TMP / TEMP (another folder under scratch)
#   copy1   a copy of the sources under a path with a space and non-ASCII characters
#   copy2   a copy under a second, different such path (inside this worktree's repos\tigr\.scratch\)
# (The control repo's own path has a space and an em dash already, so `base` covers that too.)
# Every output must equal the `base` output byte for byte; a difference is reported with the first
# differing offset.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File check_determinism.ps1 [-Compiler <tigrc.exe>]
#
# -Compiler default: the stage-2 compiler of check_selfhost_fixedpoint.ps1.
# Last lines: `DETERMINISM-OK|DETERMINISM-FAIL ...` and `SUMMARY outputs=<n> identical=<n> different=<n>`.
# Exit code: the number of differing or failed outputs. Scratch: repos\tigr\.scratch\determinism\.

# ONO-0441: -CompilerArgs <option>[,<option>] is added to every compile (e.g. --backend=ssa: the same
# check for the SSA back end); -ScratchName keeps such a run apart from the gate's own (default: determinism).
param([string]$Compiler = "", [int]$TimeoutSeconds = 300, [string[]]$CompilerArgs = @(), [string]$ScratchName = "determinism")
$CompilerArgs = @($CompilerArgs | ForEach-Object { $_ -split "," } | Where-Object { $_ -ne "" })
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot "check_common.ps1")
$paths = Get-RepoPaths $PSScriptRoot
if ($Compiler -eq "") { $Compiler = Join-Path $paths.Fixed "tigrc2.exe" }
if (-not (Test-Path $Compiler)) { Write-Host "DETERMINISM-FAIL compiler not found: $Compiler"; exit 99 }
$Compiler = (Resolve-Path $Compiler).Path

$scratch = Join-Path $paths.Repo (".scratch\" + $ScratchName)
if (Test-Path $scratch) { Remove-Item $scratch -Recurse -Force }
New-Item -ItemType Directory -Force $scratch | Out-Null

$programs = @("test_basic", "test_classes", "test_dicts", "win_test_match_calc", "win_test_str_textproc")
$e = [string][char]0xE9; $n = [string][char]0xF1; $yu = [string][char]0x44E; $zh = ([string][char]0x4E2D) + ([string][char]0x6587)
$copy1 = Join-Path $scratch ("sources with space $e")
$copy2 = Join-Path $scratch ("$yu-$n dir $zh")
$baseTmp = Join-Path $scratch "base-tmp"
$altTmp = Join-Path $scratch "alt-tmp"
$otherCwd = Join-Path $scratch "other-cwd"
New-Item -ItemType Directory -Force $baseTmp, $altTmp, $otherCwd | Out-Null
$baseEnv = @{ TMP = $baseTmp; TEMP = $baseTmp }
$c1 = Copy-CompilerSources $paths $copy1 $programs
$c2 = Copy-CompilerSources $paths $copy2 $programs

function Get-CompileJob([hashtable]$p, [string]$what) {
    # source file and --path arguments of one input in one source tree
    $jobArgs = @()
    if ($what -eq "tigrc") {
        $source = Join-Path $p.SelfHosting "main.tg"
        foreach ($m in (Get-ModulePaths $p)) { $jobArgs += @("--path", (Quote-Arg $m)) }
    } else {
        $source = Join-Path $p.Tests "$what.tg"
        $jobArgs += @("--path", (Quote-Arg (Join-Path $p.NewRepos "tigr-bytesutil")))
    }
    return @{ Source = $source; Args = $jobArgs }
}

$variants = @(
    @{ Name = "base";  Paths = $paths; Cwd = $scratch;   Env = $baseEnv },
    @{ Name = "again"; Paths = $paths; Cwd = $scratch;   Env = $baseEnv },
    @{ Name = "cwd";   Paths = $paths; Cwd = $otherCwd;  Env = $baseEnv },
    @{ Name = "tmp";   Paths = $paths; Cwd = $scratch;   Env = @{ TMP = $altTmp; TEMP = $altTmp } },
    @{ Name = "copy1"; Paths = $c1;    Cwd = $scratch;   Env = $baseEnv },
    @{ Name = "copy2"; Paths = $c2;    Cwd = $scratch;   Env = $baseEnv }
)

$total = 0; $same = 0; $bad = @()
foreach ($what in (@("tigrc") + $programs)) {
    $reference = $null
    foreach ($v in $variants) {
        $total++
        $outDir = Join-Path $scratch $v.Name
        New-Item -ItemType Directory -Force $outDir | Out-Null
        $out = Join-Path $outDir "$what.exe"
        $job = Get-CompileJob $v.Paths $what
        $r = Invoke-Proc -Exe $Compiler -Arguments (@((Quote-Arg $job.Source), "-o", (Quote-Arg $out)) + $job.Args + $CompilerArgs) -WorkingDirectory $v.Cwd -TimeoutSeconds $TimeoutSeconds -Environment $v.Env
        if ($r.Code -ne 0 -or -not (Test-Path $out)) {
            $bad += "$what/$($v.Name): the compiler failed, exit=$($r.Code): " + ($r.Text -replace "`r?`n", " | ")
            continue
        }
        if ($v.Name -eq "base") { $reference = $out; $same++; continue }
        if ($null -eq $reference) { $bad += "$what/$($v.Name): no base output to compare with"; continue }
        if ((Get-Sha256 $out) -eq (Get-Sha256 $reference)) { $same++ }
        else { $bad += "$what/$($v.Name): differs from base: " + (Get-FirstDifference $reference $out) }
    }
}

foreach ($b in $bad) { Write-Host "DIFF      $b" }
$line = "{0} inputs x {1} variants = {2} outputs, {3} identical to the base output" -f (1 + $programs.Count), $variants.Count, $total, $same
if ($bad.Count -eq 0) { Write-Host "DETERMINISM-OK $line (compiler $((Get-Item $Compiler).Length) bytes)" }
else { Write-Host "DETERMINISM-FAIL $line; $($bad.Count) problem(s)" }
Write-Host "SUMMARY outputs=$total identical=$same different=$($bad.Count)"
exit $bad.Count
