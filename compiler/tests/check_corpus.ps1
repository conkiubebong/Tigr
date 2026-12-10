# compiler/tests/check_corpus.ps1  (test plan layer L5; gate wrapper around corpus\run_corpus.ps1)
#
# Runs the corpus in golden mode (no Rust-hosted oracle process) with the given native compiler and
# compares the verdict of every program with the committed baseline corpus\baseline_verdicts.json.
#
# Pass rule (the corpus is not expected to be all SAME yet; the gate is "never worse"):
#   - no program that is SAME or SAME-PY in the baseline may have another verdict now;
#   - the number of WRONG-OUTPUT, CRASH, TIGRC-ACCEPTS-ORACLE-REJECTS and WRONG-PY programs may not grow.
# SAME-PY / WRONG-PY (ONO-0462): where the Rust oracle gives no usable answer (it rejects the program, or tigrc
# differs from it) and corpus\golden\python.jsonl holds a recorded CPython 3.11 result, tigrc is compared with
# CPython (stdout and exit status). No Python process runs at gate time.
# Programs listed in corpus\flaky.txt (one id per line) are ignored by the first rule.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File check_corpus.ps1 -Compiler <tigrc.exe>
#       [-Workers 12] [-UpdateBaseline]
#
# -UpdateBaseline rewrites the baseline from this run (do it only after a run that passes or whose
# differences were reviewed; say why in the commit message).
# Output: REGRESSION lines, then `SUMMARY programs=N same=N rejects=N wrong=N crash=N accepts-bad=N
# regressions=N improved=N same-py=N wrong-py=N`. Exit code 0 = pass.
param(
    [Parameter(Mandatory = $true)][string]$Compiler,
    [int]$Workers = 12,
    [switch]$UpdateBaseline
)
$ErrorActionPreference = 'Stop'
# --- ONO-0439: a test program that crashes must not reach Windows Error Reporting (inherited
# by every process this script starts; without it each crash leaves a WER report) ---
if (-not ('Ono0439.ErrMode' -as [type])) { Add-Type -Namespace Ono0439 -Name ErrMode -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetErrorMode(uint mode);' }
[void][Ono0439.ErrMode]::SetErrorMode(0x8003)  # FAILCRITICALERRORS | NOGPFAULTERRORBOX | NOOPENFILEERRORBOX
# --- end ONO-0439 ---
$here = $PSScriptRoot
$corpus = Join-Path $here 'corpus'
$repo = (Resolve-Path (Join-Path $here '..\..')).Path
$out = Join-Path $repo '.scratch\corpus\check'
$baselinePath = Join-Path $corpus 'baseline_verdicts.json'
$flakyPath = Join-Path $corpus 'flaky.txt'

& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $corpus 'run_corpus.ps1') -Tigrc $Compiler -Golden -Workers $Workers -Out $out | Out-Null
if ($LASTEXITCODE -ne 0) { Write-Output "SUMMARY error=run_corpus-exit-$LASTEXITCODE"; exit 1 }

$now = @{}
foreach ($line in [IO.File]::ReadAllLines((Join-Path $out 'results.jsonl'))) {
    if ($line.Trim() -eq '') { continue }
    $r = $line | ConvertFrom-Json
    if ($r.id -and $r.verdict) { $now[$r.id] = $r.verdict }
}

function Count-Verdict($map, $v) { return @($map.Values | Where-Object { $_ -eq $v }).Count }

if ($UpdateBaseline -or -not (Test-Path $baselinePath)) {
    $ordered = [ordered]@{}
    foreach ($k in ($now.Keys | Sort-Object)) { $ordered[$k] = $now[$k] }
    [IO.File]::WriteAllText($baselinePath, ($ordered | ConvertTo-Json -Compress).Replace('","', "`",`n`""), (New-Object Text.UTF8Encoding $false))
    Write-Output "baseline written: $($now.Count) programs"
}

$base = @{}
$bj = [IO.File]::ReadAllText($baselinePath) | ConvertFrom-Json
foreach ($p in $bj.PSObject.Properties) { $base[$p.Name] = $p.Value }
$flaky = @{}
if (Test-Path $flakyPath) { foreach ($l in [IO.File]::ReadAllLines($flakyPath)) { if ($l.Trim() -ne '' -and -not $l.StartsWith('#')) { $flaky[$l.Trim()] = 1 } } }

$regressions = 0; $improved = 0
foreach ($id in ($base.Keys | Sort-Object)) {
    $b = $base[$id]; $n = $now[$id]
    if (($b -eq 'SAME' -or $b -eq 'SAME-PY') -and $n -ne $b -and -not $flaky.ContainsKey($id)) {
        Write-Output "REGRESSION $id  $b -> $n"
        $regressions++
    } elseif ($b -ne 'SAME' -and $n -eq 'SAME') { $improved++ }
}
$bad = $false
foreach ($v in 'WRONG-OUTPUT', 'CRASH', 'TIGRC-ACCEPTS-ORACLE-REJECTS', 'WRONG-PY') {
    $cb = Count-Verdict $base $v; $cn = Count-Verdict $now $v
    if ($cn -gt $cb) { Write-Output "GREW $v  $cb -> $cn"; $bad = $true }
}
Write-Output ("SUMMARY programs={0} same={1} rejects={2} wrong={3} crash={4} accepts-bad={5} regressions={6} improved={7} same-py={8} wrong-py={9}" -f `
    $now.Count, (Count-Verdict $now 'SAME'), (Count-Verdict $now 'TIGRC-REJECTS'), (Count-Verdict $now 'WRONG-OUTPUT'),
    (Count-Verdict $now 'CRASH'), (Count-Verdict $now 'TIGRC-ACCEPTS-ORACLE-REJECTS'), $regressions, $improved, (Count-Verdict $now 'SAME-PY'), (Count-Verdict $now 'WRONG-PY'))
if ($regressions -gt 0 -or $bad) { exit 1 }
exit 0
