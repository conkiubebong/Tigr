# compiler/tests/corpus/run_corpus.ps1  (ONO-0435, test plan item T3, layer L5)
#
# Differential run of the corpus: the Rust-hosted `tigr run` (oracle) against the native self-hosted
# compiler `tigrc` (compile, run the executable). One verdict per program; see README.md.
#
#   # live mode (oracle process per program), about 1 minute with 12 workers
#   powershell -NoProfile -ExecutionPolicy Bypass -File run_corpus.ps1 -Tigrc <tigrc.exe> -Tigr <tigr.exe>
#   # golden mode: no oracle process, expected results from golden\*.jsonl
#   powershell -NoProfile -ExecutionPolicy Bypass -File run_corpus.ps1 -Tigrc <tigrc.exe> -Golden
#   # live mode that also rewrites golden\*.jsonl (needs a reason in the commit message)
#   ... -Tigr <tigr.exe> -WriteGolden
#   -Workers 12  -Timeout 20 (seconds per process)  -Corpus rs,lib,stress  -Filter <regex on id>  -Out <dir>
#   -UpdateSummary   also write SUMMARY.md next to this script (the committed one)
#
# Output: <Out>\results.jsonl (default repos\tigr\.scratch\corpus\results, git-ignored) and <Out>\SUMMARY.md.
# Built executables are deleted as the run goes. Exit code 0 when the run completed (verdicts are data).
param(
    [string]$Tigrc = "",
    [string]$Tigr = "",
    [switch]$Golden,
    [switch]$WriteGolden,
    [int]$Workers = 12,
    [double]$Timeout = 20,
    [string]$Corpus = "",
    [string]$Filter = "",
    [string]$Out = "",
    [switch]$UpdateSummary
)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$root = (Resolve-Path (Join-Path $here "..\..\..\..\..")).Path
$py = "F:\Android_Build\python_3.11\python.exe"
if (-not (Test-Path $py)) { $py = "python" }
if ($Tigrc -eq "") { $Tigrc = Join-Path $root "repos\tigr\.scratch\win-native\fixedpoint\tigrc2.exe" }
if ($Out -eq "") { $Out = Join-Path $root "repos\tigr\.scratch\corpus\results" }
if (-not $env:TMP -or $env:TMP -like 'C:*') { $env:TMP = 'F:\tigr-target\tmp'; $env:TEMP = 'F:\tigr-target\tmp' }
$a = @('-I', '-X', 'utf8', (Join-Path $here 'run_corpus.py'), 'run', '--tigrc', $Tigrc, '--workers', $Workers, '--timeout', $Timeout, '--out', $Out)
if ($Golden) { $a += '--golden' } else { if ($Tigr -eq "") { throw "live mode needs -Tigr <tigr.exe> (or use -Golden)" }; $a += @('--tigr', $Tigr) }
if ($WriteGolden) { $a += '--write-golden' }
if ($Corpus -ne "") { $a += @('--corpus', $Corpus) }
if ($Filter -ne "") { $a += @('--filter', $Filter) }
& $py @a
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
& $py -I -X utf8 (Join-Path $here 'run_corpus.py') summary (Join-Path $Out 'results.jsonl') (Join-Path $Out 'SUMMARY.md')
if ($UpdateSummary) { Copy-Item (Join-Path $Out 'SUMMARY.md') (Join-Path $here 'SUMMARY.md') -Force }