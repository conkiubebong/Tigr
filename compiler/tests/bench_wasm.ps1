# compiler/tests/bench_wasm.ps1
#
# The numbers of the table in compiler/wasm/README_WASM.md: module sizes, start-up time and
# throughput of the wasm32 target against the Windows x64 executable of the same program.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File bench_wasm.ps1 [-Daomai <daomai.exe>] [-Node <node.exe>] [-Runs 3]
#
# Needs .scratch\modules (run check_wasm_modules.ps1 first) for the CBOR benchmark, which
# is tests\bench_cbor.tg of tigr-cbor (200 iterations of encoding and decoding a sample).

param(
    [string]$Daomai = "",
    [string]$Node = "F:\Android_Build\node22\node.exe",
    [int]$Runs = 3,
    [string]$Repos = "E:\github"
)

$ErrorActionPreference = 'Stop'
$testsDir = $PSScriptRoot
$compilerDir = Split-Path $testsDir -Parent
$repo = Split-Path $compilerDir -Parent
if ($Daomai -eq "") { $Daomai = Join-Path $repo ".scratch\daomai.exe" }
$Daomai = (Resolve-Path $Daomai).Path
$out = Join-Path $repo ".scratch\wasm-bench"
New-Item -ItemType Directory -Force $out | Out-Null
$runner = Join-Path $compilerDir "wasm\host\run_node.mjs"
$mods = Join-Path $repo ".scratch\modules\modules"
$rt = Join-Path $compilerDir "rt"

function Build([string]$src, [string]$name, [string[]]$paths) {
    $exe = Join-Path $out "$name.exe"
    $wasm = Join-Path $out "$name.wasm"
    & $Daomai build $src -o $exe @paths | Out-Null
    & $Daomai build $src --target wasm32 -o $wasm @paths | Out-Null
    return @{ Exe = $exe; Wasm = $wasm }
}

function Time-Run([string]$exe, [string[]]$arguments) {
    $best = [double]::MaxValue
    for ($i = 0; $i -lt $Runs; $i++) {
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $splat = @{}
        if ($arguments.Count -gt 0) { $splat.ArgumentList = $arguments }
        $p = Start-Process $exe @splat -NoNewWindow -PassThru -RedirectStandardOutput (Join-Path $out "run.out") -RedirectStandardError (Join-Path $out "run.err")
        $null = $p.Handle
        $p.WaitForExit()
        $watch.Stop()
        if ($watch.Elapsed.TotalMilliseconds -lt $best) { $best = $watch.Elapsed.TotalMilliseconds }
    }
    return $best
}

$base = @("--path", $rt)
Write-Host "| What | Windows x64 | wasm32 (Node $(& $Node --version)) | wasm / native |"
Write-Host "|---|---|---|---|"

# sizes and start-up of hello world
$hello = Join-Path $out "hello.tg"
Set-Content $hello "print(`"hello`")`n"
$h = Build $hello "hello" $base
$startup = (& $Node (Join-Path $testsDir "wasm_bench\startup.mjs") $h.Wasm 30).Trim()
Write-Host ("| hello world: size | {0:N0} bytes | {1:N0} bytes | |" -f (Get-Item $h.Exe).Length, (Get-Item $h.Wasm).Length)
Write-Host ("| hello world: compile + instantiate + run in a warm process | | {0} ms | |" -f $startup)
$nativeHello = Time-Run $h.Exe @()
$wasmHello = Time-Run $Node @("`"$runner`"", "`"$($h.Wasm)`"")
Write-Host ("| hello world: process start to exit | {0:N0} ms | {1:N0} ms (includes Node and a worker thread) | |" -f $nativeHello, $wasmHello)

# CPU loop
$c = Build (Join-Path $testsDir "wasm_bench\cpu_loop.tg") "cpu_loop" $base
$n = Time-Run $c.Exe @()
$w = Time-Run $Node @("`"$runner`"", "`"$($c.Wasm)`"")
Write-Host ("| CPU loop, 100 million iterations: size | {0:N0} bytes | {1:N0} bytes | |" -f (Get-Item $c.Exe).Length, (Get-Item $c.Wasm).Length)
Write-Host ("| CPU loop, 100 million iterations: time | {0:N0} ms | {1:N0} ms | {2:N2} |" -f $n, $w, ($w / $n))

# CBOR codec
$cborSrc = Join-Path $Repos "tigr-cbor\tests\bench_cbor.tg"
if ((Test-Path $cborSrc) -and (Test-Path $mods)) {
    $p = @("--path", (Join-Path $mods "tigr-cbor"), "--path", (Join-Path $mods "tigr-binformat"), "--path", $rt)
    $b = Build $cborSrc "cbor" $p
    $n2 = Time-Run $b.Exe @("200")
    $w2 = Time-Run $Node @("`"$runner`"", "`"$($b.Wasm)`"", "200")
    Write-Host ("| CBOR codec (tigr-cbor v0.1.0): size | {0:N0} bytes | {1:N0} bytes | |" -f (Get-Item $b.Exe).Length, (Get-Item $b.Wasm).Length)
    Write-Host ("| CBOR codec, 200 rounds of encode + decode: time | {0:N0} ms | {1:N0} ms | {2:N2} |" -f $n2, $w2, ($w2 / $n2))
}

# the module programs of check_wasm_modules.ps1
$moduleOut = Join-Path $repo ".scratch\wasm-modules"
foreach ($name in @("json_probe", "bytes_unit", "websocket_frame", "cbor", "url_corpus")) {
    $e = Join-Path $moduleOut "$name.exe"
    $wa = Join-Path $moduleOut "$name.wasm"
    if ((Test-Path $e) -and (Test-Path $wa)) {
        Write-Host ("| {0}: size | {1:N0} bytes | {2:N0} bytes | |" -f $name, (Get-Item $e).Length, (Get-Item $wa).Length)
    }
}
