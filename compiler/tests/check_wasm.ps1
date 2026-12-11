# compiler/tests/check_wasm.ps1
#
# Acceptance check of the WebAssembly back end (compiler/wasm/*.tg, compiler/rt/wasm_rt.tg).
#
# For every test program: `daomai build --target wasm32` makes a module, Node.js runs it
# with compiler/wasm/host/run_node.mjs, and its stdout bytes and exit status are compared
# with those of the Windows x64 executable that the same compiler builds from the same
# source (the oracle). A program whose name contains "trap" must also end with status 70
# when the oracle does.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File compiler\tests\check_wasm.ps1
#       [-Daomai <daomai.exe>] [-Node <node.exe>] [-Only a,b] [-Out <folder>] [-Skips]
#
# Programs that need a host the page does not have (a file system, a command line, C
# libraries, sockets, other processes) are listed in $unsupported with the reason and
# are expected to fail with a compile error that names the construct; the check
# verifies that the error is a message of the back end, not a crash.
# Exit code: the number of FAIL verdicts.

param(
    [string]$Daomai = "",
    [string]$Node = "F:\Android_Build\node22\node.exe",
    [string[]]$Only = @(),
    [string]$Out = "",
    [switch]$Skips
)

$ErrorActionPreference = 'Stop'
if (-not ('Wasm.ErrMode' -as [type])) { Add-Type -Namespace Wasm -Name ErrMode -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetErrorMode(uint mode);' }
[void][Wasm.ErrMode]::SetErrorMode(0x8003)  # no crash dialogs for a test program that crashes
$Only = @($Only | ForEach-Object { $_ -split "," } | Where-Object { $_ -ne "" })
$testsDir = $PSScriptRoot
$compilerDir = Split-Path $testsDir -Parent
$repo = Split-Path $compilerDir -Parent
if ($Daomai -eq "") { $Daomai = Join-Path $repo ".scratch\daomai.exe" }
if ($Out -eq "") { $Out = Join-Path $repo ".scratch\wasm" }
if (-not (Test-Path $Daomai)) { Write-Host "check_wasm: daomai not found: $Daomai"; exit 99 }
if (-not (Test-Path $Node)) { Write-Host "check_wasm: node not found: $Node"; exit 99 }
$runner = Join-Path $compilerDir "wasm\host\run_node.mjs"
New-Item -ItemType Directory -Force $Out | Out-Null
$paths = @("--path", $testsDir, "--path", $compilerDir, "--path", (Join-Path $testsDir "win_mod"), "--path", (Join-Path $compilerDir "rt"))

# What a page cannot do, by test name (prefix match) and the construct the error must name.
$unsupported = @{
    "win_test_argv" = "sys_argv"
    "win_test_files" = "fs\."
    "win_test_trap_file" = "fs\."
    "win_test_x64_encode" = "import"
    "win_test_ffi_" = "extern|imported from"
}

function Invoke-Captured([string]$exe, [string[]]$arguments, [string]$stem, [int]$timeoutMs) {
    $so = "$stem.out"; $se = "$stem.err"
    foreach ($x in @($so, $se)) { if (Test-Path $x) { Remove-Item $x -Force } }
    $splat = @{}
    if ($arguments.Count -gt 0) { $splat.ArgumentList = $arguments }
    $p = Start-Process -FilePath $exe @splat -NoNewWindow -PassThru -RedirectStandardOutput $so -RedirectStandardError $se
    $null = $p.Handle  # keeps the process handle so that ExitCode is available
    if (-not $p.WaitForExit($timeoutMs)) { try { $p.Kill() } catch {}; return @{ Code = 124; Bytes = [byte[]]@(); Err = "timeout" } }
    $p.WaitForExit()
    return @{ Code = $p.ExitCode; Bytes = [IO.File]::ReadAllBytes($so); Err = [IO.File]::ReadAllText($se) }
}

$names = @(Get-ChildItem $testsDir -Filter "*.tg" | Where-Object { $_.Name -like "win_test_*" -or $_.Name -like "test_*" -or $_.Name -like "wasm_test_*" } | Sort-Object Name | ForEach-Object { $_.BaseName })
if ($Only.Count -gt 0) { $names = @($names | Where-Object { $Only -contains $_ }) }

$pass = 0; $fail = 0; $skip = 0; $refused = 0
foreach ($n in $names) {
    $src = Join-Path $testsDir "$n.tg"
    $wasm = Join-Path $Out "$n.wasm"
    $exe = Join-Path $Out "$n.exe"
    foreach ($x in @($wasm, $exe)) { if (Test-Path $x) { Remove-Item $x -Force } }
    $why = $null
    foreach ($k in $unsupported.Keys) { if ($n.StartsWith($k)) { $why = $unsupported[$k] } }
    $built = Invoke-Captured $Daomai (@("build", "`"$src`"", "--target", "wasm32", "-o", "`"$wasm`"") + $paths) (Join-Path $Out "$n.build") 120000
    $buildText = ($built.Err + [Text.Encoding]::UTF8.GetString($built.Bytes)).Trim()
    if ($built.Code -ne 0) {
        if ($why -ne $null -and $buildText -match $why) { $refused++; if ($Skips) { Write-Host "REFUSED $n  $($buildText.Split("`n")[0])" }; continue }
        $fail++
        Write-Host "FAIL  $n  wasm build: $(($buildText -split "`n")[0..1] -join ' | ')"
        continue
    }
    $nat = Invoke-Captured $Daomai (@("build", "`"$src`"", "-o", "`"$exe`"") + $paths) (Join-Path $Out "$n.nbuild") 120000
    if ($nat.Code -ne 0 -or -not (Test-Path $exe)) { $skip++; if ($Skips) { Write-Host "SKIP  $n  (the native build does not work: no oracle)" }; continue }
    $want = Invoke-Captured $exe @() (Join-Path $Out "$n.native") 60000
    $got = Invoke-Captured $Node @("`"$runner`"", "`"$wasm`"") (Join-Path $Out "$n.wasmrun") 60000
    $same = ($got.Code -eq $want.Code) -and ([BitConverter]::ToString($got.Bytes) -eq [BitConverter]::ToString($want.Bytes))
    if ($same) {
        $pass++
        if ($Skips) { Write-Host ("PASS  {0}  exit={1} stdout={2} bytes  wasm={3} bytes" -f $n, $got.Code, $got.Bytes.Length, (Get-Item $wasm).Length) }
    } else {
        $fail++
        $g = [Text.Encoding]::UTF8.GetString($got.Bytes); $w = [Text.Encoding]::UTF8.GetString($want.Bytes)
        $at = 0; while ($at -lt $g.Length -and $at -lt $w.Length -and $g[$at] -ceq $w[$at]) { $at++ }
        $ctx = { param($s) $s.Substring([Math]::Max(0, $at - 20), [Math]::Min(60, $s.Length - [Math]::Max(0, $at - 20))) -replace "`r?`n", "\n" }
        Write-Host ("FAIL  {0}  wasm exit={1} native exit={2}; first difference at {3}: wasm '{4}' native '{5}'; stderr: {6}" -f $n, $got.Code, $want.Code, $at, (& $ctx $g), (& $ctx $w), (($got.Err -split "`n")[0]))
    }
}
Write-Host ""
Write-Host "SUMMARY programs=$($names.Count) pass=$pass fail=$fail refused=$refused no_oracle=$skip"
exit $fail
