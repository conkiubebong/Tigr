# compiler/tests/check_run_default.ps1
#
# Which back end `daomai run` takes on Windows x64: the native one unless the
# interpreter is asked for, by --interpret or by an option only it implements.
# `math.sin` tells them apart: the interpreter does not execute it.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File check_run_default.ps1 -Compiler <daomai.exe>
#
# Last line: SUMMARY checks=N fail=N.  Exit code: the number of failures.
param([Parameter(Mandatory = $true)][string]$Compiler)

$ErrorActionPreference = 'Continue'
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
$work = Join-Path ([IO.Path]::GetTempPath()) ("run-default-" + $PID)
New-Item -ItemType Directory -Force $work | Out-Null
$script:checks = 0
$script:failed = 0

function Test-Command([string]$label, [string[]]$arguments, [int]$code, [string]$want) {
    $out = (& $Compiler @arguments 2>&1 | ForEach-Object { "$_" }) -join "|"
    $script:checks++
    if ($LASTEXITCODE -ne $code -or $out -notmatch $want) {
        $script:failed++
        Write-Host "FAIL $label : exit $LASTEXITCODE '$out', wanted exit $code /$want/"
    }
}

Push-Location $work
try {
    [IO.File]::WriteAllText("$work\math_use.tg", "import math`nprint(math.sin(0.0))`n")
    [IO.File]::WriteAllText("$work\args.tg", "import sys`nfor a in sys.argv:`n    print(`"<`" + a + `">`")`nsys.exit(4)`n")
    [IO.File]::WriteAllText("$work\unsafe.tg", "G: list[int] = [17]`ndef replace(old: list[int]) -> int:`n    global G`n    G = [29]`n    return old[0]`nprint(replace(G))`n")

    Test-Command "default is native" @("run", "math_use.tg") 0 '^0\.0$'
    Test-Command "shorthand is native" @("math_use.tg") 0 '^0\.0$'
    Test-Command "--native" @("run", "--native", "math_use.tg") 0 '^0\.0$'
    Test-Command "--native after --path" @("run", "--path", $work, "--native", "math_use.tg") 0 '^0\.0$'
    Test-Command "--interpret" @("run", "--interpret", "math_use.tg") 1 'unsupported instruction fcall sin'
    Test-Command "--timings interprets" @("run", "--timings", "math_use.tg") 1 'timing phase=compile.*fcall sin'
    Test-Command "--mem-debug interprets" @("run", "--mem-debug", "math_use.tg") 1 'unsupported instruction fcall sin'
    Test-Command "--native with --interpret" @("run", "--native", "--interpret", "math_use.tg") 2 'cannot be combined'
    Test-Command "--native with --timings" @("run", "--timings", "--native", "math_use.tg") 2 '--timings needs the interpreter'
    foreach ($mode in "", "--interpret") {
        $flags = @(); if ($mode -ne "") { $flags = @($mode) }
        Test-Command "arguments $mode" (@("run") + $flags + @("args.tg", "--", "a b", "--interpret", "-x")) 4 '^<args\.tg>\|<a b>\|<--interpret>\|<-x>$'
    }
    # `run` uses the optimizing back end: a fault is at the same place as in `build --release`.
    $fault = Join-Path $PSScriptRoot "win_test_mem_protect_fault.tg"
    & $Compiler build $fault --release -o fault.exe | Out-Null
    $built = (& .\fault.exe 2>&1 | ForEach-Object { "$_" } | Select-String 'access violation at 0x[0-9a-f]+').Matches.Value
    $ran = (& $Compiler run $fault 2>&1 | ForEach-Object { "$_" } | Select-String 'access violation at 0x[0-9a-f]+').Matches.Value
    $script:checks++
    if (-not $built -or $built -ne $ran) {
        $script:failed++
        Write-Host "FAIL run back end : run '$ran', build --release '$built'"
    }
    Test-Command "ownership error is reported"@("run", "unsafe.tg") 1 'E0403.*--interpret'
    Test-Command "ownership error, interpreter" @("run", "--interpret", "unsafe.tg") 0 '^17$'
}
finally {
    Pop-Location
    Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host "SUMMARY checks=$($script:checks) fail=$($script:failed)"
exit $script:failed
