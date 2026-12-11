# compiler/tests/check_wasm.ps1  (ONO-0408)
#
# Acceptance check of the WebAssembly back end written in Tigr (compiler/wasm/*.tg).
#
# For every test program (the programs check_native_win.ps1 covers, plus wasm_test_*.tg):
#   wasm    = .wasm produced by `tigr run wasm_driver.tg` (front end in Tigr -> wasm_codegen.tg),
#             run by Node.js with compiler/wasm/host/run_node.mjs
#   oracle  = `tigr run <file>`; where the evaluator cannot run a program, win_expected_<name>.txt
#             (stdout) and win_expected_<name>.exit (exit code, default 0), the same files and
#             conventions as check_native_win.ps1; wasm_expected_<name>.txt / .exit, when present, take
#             precedence (test_lists.tg: the evaluator now rejects its unannotated `result = []`)
# Verdict: PASS when stdout bytes and exit code equal the oracle's (and, for a program whose name
# contains "trap", the exit code is 70); FAIL otherwise (including a compile error or a module that
# does not instantiate).
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File check_wasm.ps1 [-Tigr <tigr.exe>] [-Node <node.exe>] [-Only a,b] [-SelfHost]
#
# -SelfHost adds the stretch measurement: the front end (pipeline_v2.tg) compiled to wasm with its
# own source embedded as a string (tests\win_selfhost_main.tg as the entry point), run under Node;
# its stdout must equal, byte for byte, the MIR the interpreted front end produces for
# pipeline_v2.tg. Verdict SELFHOST-OK / SELFHOST-FAIL. About 15 minutes (the interpreter lexing the
# 120 KB embedded literal).
#
# Exit code: the number of FAIL verdicts. Scratch output: repos\tigr\.scratch\wasm\ (git-ignored).

param(
    [string]$Tigr = "",
    [string]$Node = "F:\Android_Build\node22\node.exe",
    [string[]]$Only = @(),
    [switch]$SelfHost
)

$ErrorActionPreference = 'Stop'
# --- ONO-0439: a test program that crashes must not reach Windows Error Reporting (inherited
# by every process this script starts; without it each crash leaves a WER report) ---
if (-not ('Ono0439.ErrMode' -as [type])) { Add-Type -Namespace Ono0439 -Name ErrMode -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetErrorMode(uint mode);' }
[void][Ono0439.ErrMode]::SetErrorMode(0x8003)  # FAILCRITICALERRORS | NOGPFAULTERRORBOX | NOOPENFILEERRORBOX
# --- end ONO-0439 ---
$Only = @($Only | ForEach-Object { $_ -split "," } | Where-Object { $_ -ne "" })
$testsDir = $PSScriptRoot
$selfHosting = Split-Path $testsDir -Parent
$repo = Split-Path $selfHosting -Parent
$control = Split-Path (Split-Path $repo -Parent) -Parent
if ($Tigr -eq "") { $Tigr = Join-Path $control ".scratch\bin-wasm\tigr.exe" }
if (-not (Test-Path $Tigr)) { Write-Host "check_wasm: tigr.exe not found: $Tigr"; exit 99 }
if (-not (Test-Path $Node)) { Write-Host "check_wasm: node.exe not found: $Node"; exit 99 }
$runner = Join-Path $selfHosting "wasm\host\run_node.mjs"
$scratch = Join-Path $repo ".scratch\wasm"
$outDir = Join-Path $scratch "out"
New-Item -ItemType Directory -Force $outDir | Out-Null
if (Test-Path "F:\tigr-target\tmp") { $env:TMP = "F:\tigr-target\tmp"; $env:TEMP = "F:\tigr-target\tmp" }
$env:TIGR_PATH = @($scratch, (Join-Path $selfHosting "wasm")) -join ";"

$names = @("test_basic", "test_control_flow", "test_nested", "test_strings", "test_lists", "test_classes", "test_dicts")
$names += @(Get-ChildItem $testsDir -Filter "win_test_*.tg" | Sort-Object Name | ForEach-Object { $_.BaseName })
$names += @(Get-ChildItem $testsDir -Filter "wasm_test_*.tg" | Sort-Object Name | ForEach-Object { $_.BaseName })
# Programs that need a host file system, a command line or module search paths: the wasm host
# interface has only `write` and `exit` so far (README_WASM.md), so they are not part of this check.
$hostOnly = @("win_test_argv", "win_test_files", "win_test_modules", "win_test_trap_file")
$hostOnly += @("win_test_x64_encode")  # ONO-0460: imports native\win_x64.tg (the Windows encoder) through a module search path
$skipped = @($names | Where-Object { $hostOnly -contains $_ })
$names = @($names | Where-Object { $hostOnly -notcontains $_ })
foreach ($s in $skipped) { Write-Host "SKIP  $s  (needs argv/files/modules, not in the wasm host interface yet)" }
# --- ONO-0422: programs that call C (@extern, @callback, mem) are for the Windows back end only ---
$ffiOnly = @($names | Where-Object { $_ -like "win_test_ffi_*" })
$names = @($names | Where-Object { $ffiOnly -notcontains $_ })
foreach ($s in $ffiOnly) { Write-Host "SKIP  $s  (calls C: the wasm back end has no foreign function interface)" }
# --- end ONO-0422 ---
if ($Only.Count -gt 0) { $names = @($names | Where-Object { $Only -contains $_ }) }

function Invoke-Captured([string]$exe, [string[]]$arguments, [string]$stem, [string]$cwd) {
    $so = "$stem.out"; $se = "$stem.err"
    if (Test-Path $so) { Remove-Item $so -Force }
    $p = Start-Process -FilePath $exe -ArgumentList $arguments -WorkingDirectory $cwd -NoNewWindow -Wait -PassThru -RedirectStandardOutput $so -RedirectStandardError $se
    $bytes = [IO.File]::ReadAllBytes($so)
    return @{ Code = $p.ExitCode; Bytes = $bytes; Text = [Text.Encoding]::UTF8.GetString($bytes); Err = [IO.File]::ReadAllText($se) }
}

function Quote-Arg([string]$s) { return '"' + $s + '"' }
function Show([string]$s) { return ($s -replace "`r?`n", "\n") }

Push-Location $scratch
try {
    # 1. Importable copy of the front end (pipeline_v2.tg without its trailing main() call).
    [IO.File]::WriteAllText((Join-Path $scratch "win_frontend.src"), "..\..\compiler\pipeline\pipeline_v2.tg`n")
    $prep = & $Tigr run (Join-Path $testsDir "win_prepare_frontend.tg") | Out-String
    if ($prep -notmatch "win-prepare: OK") { Write-Host $prep; Write-Host "check_wasm: could not prepare the front end"; exit 98 }

    # 2. One interpreter run compiles every program to wasm.
    $job = ""
    foreach ($n in $names) {
        $wasm = Join-Path $outDir "$n.wasm"
        if (Test-Path $wasm) { Remove-Item $wasm -Force }
        $job += "..\..\compiler\tests\$n.tg|out\$n.wasm`n"
    }
    [IO.File]::WriteAllText((Join-Path $scratch "wasm.job"), $job)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $driverLog = & $Tigr run --path $scratch --path (Join-Path $selfHosting "wasm") (Join-Path $testsDir "wasm_driver.tg") | Out-String
    Write-Host $driverLog.TrimEnd()
    Write-Host ("wasm back end: {0} program(s) compiled under tigr run in {1:N2} s" -f $names.Count, $sw.Elapsed.TotalSeconds)
    Write-Host ""

    # 3. Run each module under Node and compare with the oracle.
    $pass = 0; $fail = 0
    foreach ($n in $names) {
        $src = Join-Path $testsDir "$n.tg"
        $wasm = Join-Path $outDir "$n.wasm"
        if (-not (Test-Path $wasm)) {
            $fail++
            Write-Host "FAIL  $n  (compile error, see the wasm log above)"
            continue
        }
        $run = Invoke-Captured $Node @((Quote-Arg $runner), (Quote-Arg $wasm)) (Join-Path $outDir "$n.wasmrun") $scratch
        $oracle = "tigr run"
        $prefix = "wasm_expected_"
        if (-not (Test-Path (Join-Path $testsDir "wasm_expected_$n.txt"))) { $prefix = "win_expected_" }
        $expectedFile = Join-Path $testsDir "$prefix$n.txt"
        if (Test-Path $expectedFile) {
            $oracle = "$prefix$n.txt"
            $expText = [IO.File]::ReadAllText($expectedFile) -replace "`r`n", "`n"
            $expCode = 0
            $exitFile = Join-Path $testsDir "$prefix$n.exit"
            if (Test-Path $exitFile) { $expCode = [int]([IO.File]::ReadAllText($exitFile).Trim()) }
        } else {
            $interp = Invoke-Captured $Tigr @("run", (Quote-Arg $src)) (Join-Path $outDir "$n.interp") $scratch
            $expText = $interp.Text -replace "`r`n", "`n"
            $expCode = $interp.Code
        }
        $ok = ($run.Code -eq $expCode) -and ($run.Text -ceq $expText)
        if ($n -like "*trap*" -and $run.Code -ne 70) { $ok = $false }
        $size = (Get-Item $wasm).Length
        if ($ok) {
            $pass++
            $note = ""
            if ($run.Code -ne 0) { $note = "  stderr=" + (Show $run.Err.Trim()) }
            Write-Host ("PASS  {0}  == {1}  exit={2} stdout={3} bytes  wasm={4} bytes{5}" -f $n, $oracle, $run.Code, $run.Bytes.Length, $size, $note)
        } else {
            $fail++
            Write-Host "FAIL  $n  wasm exit=$($run.Code) stdout=$(Show $run.Text) stderr=$(Show $run.Err); $oracle exit=$expCode stdout=$(Show $expText)"
        }
    }
    Write-Host ""
    Write-Host "SUMMARY programs=$($names.Count) pass=$pass fail=$fail"

    if ($SelfHost) {
        # 4. The front end compiled to wasm, run under Node on its own source (embedded).
        $selfDir = Join-Path $scratch "self"
        New-Item -ItemType Directory -Force $selfDir | Out-Null
        $utf8 = New-Object System.Text.UTF8Encoding($false)
        $pipelinePath = Join-Path $selfHosting "pipeline\pipeline_v2.tg"
        $pipeline = [IO.File]::ReadAllText($pipelinePath)
        $cut = $pipeline.IndexOf("`ndef main() -> None:")
        if ($cut -lt 0) { Write-Host "check_wasm: pipeline_v2.tg has no 'def main() -> None:'"; exit 97 }
        $frontEnd = $pipeline.Substring(0, $cut) + "`n"
        $text = [IO.File]::ReadAllText($pipelinePath)
        $embedded = '"' + $text.Replace("\", "\\").Replace('"', '\"').Replace("`r", "\r").Replace("`n", "\n").Replace("`t", "\t") + '"'
        $program = $frontEnd + "`nSELFHOST_SOURCE: str = " + $embedded + "`n`n" + [IO.File]::ReadAllText((Join-Path $testsDir "win_selfhost_main.tg"))
        [IO.File]::WriteAllText((Join-Path $selfDir "wasm_selfhost_frontend.tg"), $program, $utf8)
        foreach ($stale in @("frontend.wasm", "expected_self.mir")) {
            $stalePath = Join-Path $selfDir $stale
            if (Test-Path $stalePath) { Remove-Item $stalePath -Force }
        }
        $job = "self\wasm_selfhost_frontend.tg|self\frontend.wasm`n"
        $job += "..\..\compiler\pipeline\pipeline_v2.tg|self\expected_self.mir`n"
        [IO.File]::WriteAllText((Join-Path $scratch "wasm.job"), $job)
        Write-Host ""
        Write-Host "self-host measurement: compiling the front end to wasm under the interpreter ..."
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $selfLog = (& $Tigr run --path $scratch --path (Join-Path $selfHosting "wasm") (Join-Path $testsDir "wasm_driver.tg") | Out-String).TrimEnd()
        Write-Host $selfLog
        Write-Host ("self-host measurement: driver finished in {0:N0} s" -f $sw.Elapsed.TotalSeconds)
        $wasm = Join-Path $selfDir "frontend.wasm"
        $expectedMir = Join-Path $selfDir "expected_self.mir"
        if (-not (Test-Path $wasm) -or -not (Test-Path $expectedMir)) {
            $fail++
            Write-Host "SELFHOST-FAIL frontend: the front end was not compiled to wasm (see the log above)"
        } else {
            $sw = [Diagnostics.Stopwatch]::StartNew()
            $run = Invoke-Captured $Node @((Quote-Arg $runner), (Quote-Arg $wasm)) (Join-Path $selfDir "frontend") $selfDir
            $seconds = $sw.Elapsed.TotalSeconds
            $expectedBytes = [IO.File]::ReadAllBytes($expectedMir)
            $count = @([Text.Encoding]::UTF8.GetString($expectedBytes) -split "`n").Count - 1
            if ($run.Code -eq 0 -and [BitConverter]::ToString($run.Bytes) -eq [BitConverter]::ToString($expectedBytes)) {
                $sha = (Get-FileHash $expectedMir -Algorithm SHA256).Hash.Substring(0, 16)
                Write-Host ("SELFHOST-OK   frontend: the front end as wasm ({0} bytes) under Node compiled pipeline_v2.tg to the same MIR as the interpreted front end: {1} instructions, {2} bytes, sha256 {3}..., run time {4:N1} s" -f (Get-Item $wasm).Length, $count, $expectedBytes.Length, $sha, $seconds)
            } else {
                $fail++
                $got = @($run.Text -split "`n")
                $want = @([Text.Encoding]::UTF8.GetString($expectedBytes) -split "`n")
                $at = 0
                while ($at -lt $got.Count -and $at -lt $want.Count -and $got[$at] -ceq $want[$at]) { $at++ }
                $gotLine = ""; if ($at -lt $got.Count) { $gotLine = $got[$at] }
                $wantLine = ""; if ($at -lt $want.Count) { $wantLine = $want[$at] }
                Write-Host "SELFHOST-FAIL frontend: exit=$($run.Code), stderr=$(Show $run.Err), $($got.Count - 1) line(s) printed, $count expected; first difference at line $($at + 1): got '$gotLine', expected '$wantLine'"
            }
        }
    }
    exit $fail
} finally {
    Pop-Location
}
