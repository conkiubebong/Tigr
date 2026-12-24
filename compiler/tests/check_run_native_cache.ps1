# compiler/tests/check_run_native_cache.ps1
#
# `run --native` keeps its image in __tgcache__ (docs/caching.md). Every run here
# must behave like a fresh compile: after an edit, after a file appears that takes
# precedence, and after the image is damaged.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File check_run_native_cache.ps1 -Compiler <daomai.exe>
#
# Last line: SUMMARY checks=N fail=N.  Exit code: the number of failures.
param([Parameter(Mandatory = $true)][string]$Compiler)

$ErrorActionPreference = 'Stop'
$Compiler = (Resolve-Path $Compiler).Path
$work = Join-Path ([IO.Path]::GetTempPath()) ("run-native-cache-" + $PID)
New-Item -ItemType Directory -Force (Join-Path $work "modules\pkg") | Out-Null
$checks = 0
$failed = 0

function Set-Word([string]$folder, [string]$word) {
    New-Item -ItemType Directory -Force $folder | Out-Null
    [IO.File]::WriteAllText((Join-Path $folder "part.tg"), "def word() -> str:`n    return `"$word`"`n")
}

function Test-Run([string]$label, [string]$word) {
    $out = & $Compiler run --native main.tg a b
    $script:checks++
    if (($out -join "|") -ne "$word 3" -or $LASTEXITCODE -ne 3) {
        $script:failed++
        Write-Host "FAIL $label : '$($out -join '|')' exit $LASTEXITCODE"
    }
}

Push-Location $work
try {
    [IO.File]::WriteAllText((Join-Path $work "main.tg"), "import sys`nfrom pkg.part import word`n`nprint(word(), len(sys.argv))`nsys.exit(3)`n")
    Set-Word (Join-Path $work "modules\pkg") "one"
    Test-Run "first" "one"
    $checks++
    $image = Get-ChildItem __tgcache__ -Filter *.img -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $image) { $failed++; Write-Host "FAIL no image was cached" }
    else {
        $stamp = $image.LastWriteTimeUtc
        Test-Run "cached" "one"
        $checks++
        if ((Get-Item $image.FullName).LastWriteTimeUtc -ne $stamp) { $failed++; Write-Host "FAIL a warm run rebuilt the image" }
        Set-Word (Join-Path $work "modules\pkg") "two"
        Test-Run "edited" "two"
        Set-Word (Join-Path $work "pkg") "shadow"
        Test-Run "shadowed" "shadow"
        Remove-Item (Join-Path $work "pkg") -Recurse -Force
        Test-Run "shadow removed" "two"
        $bytes = [IO.File]::ReadAllBytes($image.FullName)
        $bytes[2000] = ($bytes[2000] + 1) % 256
        [IO.File]::WriteAllBytes($image.FullName, $bytes)
        Test-Run "damaged image" "two"
        [IO.File]::WriteAllBytes($image.FullName, [byte[]](1, 2, 3))
        Test-Run "truncated image" "two"
    }
}
finally {
    Pop-Location
    Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host "SUMMARY checks=$checks fail=$failed"
exit $failed
