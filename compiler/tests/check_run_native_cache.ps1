# compiler/tests/check_run_native_cache.ps1
#
# The __tgcache__ files (docs/caching.md). Every native `run` here must behave
# like a fresh compile: after an edit, after a file appears that takes precedence,
# and after the image is damaged. `run --interpret`, `build` and `run` keep one fixed
# file per entry and mode: repeated edits and other options add none, earlier
# versions' files of that source are removed, and parallel processes leave no temporary files.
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

    # One fixed file per entry and mode, whatever changed.
    Remove-Item __tgcache__ -Recurse -Force
    New-Item -ItemType Directory -Force __tgcache__ | Out-Null
    $legacy = @("0123456789abcdef0123456789abcdef.mir", "fedcba9876543210fedcba9876543210.img",
        "0123456789abcdef0123456789abcdef.mir.tmp-1-2",
        "main.tg.build-0123456789abcdef.mir", "main.tg.interp-fedcba9876543210.mir",
        "main.tg.memrun-0123456789abcdef.img", "other.tg.build-0123456789abcdef.mir.tmp-3-4")
    $others = @("notes.txt", "0123456789abcdef.mir", "0123456789abcdef0123456789abcdeg.mir",
        "main.tg.build-0123456789abcde.mir", "main.tg.build-0123456789abcdef.mir.bak",
        "main.tg.build-1123456789abcdeF.mir", "main.tg.mine-0123456789abcdef.mir",
        "main.tg.build-copy.mir", "lib.tg.build-0123456789abcdef.mir", "main.tg.build.mir.tmp-notes")
    foreach ($name in $legacy + $others) { [IO.File]::WriteAllText((Join-Path "$work\__tgcache__" $name), "x") }
    Copy-Item main.tg other.tg

    function Test-All([string]$word) {
        foreach ($entry in "main.tg", "other.tg") {
            foreach ($mode in "interpret", "native", "build", "build-strict") {
                $script:checks++
                if ($mode -eq "interpret") { $out = & $Compiler run --interpret $entry a b }
                elseif ($mode -eq "native") { $out = & $Compiler run --native $entry a b }
                else {
                    $extra = @(); if ($mode -eq "build-strict") { $extra = @("--strict") }
                    & $Compiler build $entry @extra -o out.exe | Out-Null
                    $out = & .\out.exe a b
                }
                if (($out -join "|") -ne "$word 3" -or $LASTEXITCODE -ne 3) {
                    $script:failed++
                    Write-Host "FAIL $entry $mode : '$($out -join '|')' exit $LASTEXITCODE, wanted $word"
                }
            }
        }
    }

    function Get-CacheNames { (Get-ChildItem __tgcache__ -Force | ForEach-Object Name | Sort-Object) -join " " }

    Test-All "two"
    $names = Get-CacheNames
    foreach ($word in "three", "four", "three", "five") {
        Set-Word (Join-Path $work "modules\pkg") $word
        Test-All $word
        $checks++
        if ((Get-CacheNames) -ne $names) { $failed++; Write-Host "FAIL files changed after edit '$word': $(Get-CacheNames)" }
    }
    # per entry: interp, build (strict or not) and memrun manifests, and one image
    $checks++
    $mine = @(Get-ChildItem __tgcache__ -Force | Where-Object { $others -notcontains $_.Name })
    if ($mine.Count -ne 8) { $failed++; Write-Host "FAIL wanted 8 cache files, got $($mine.Count): $(Get-CacheNames)" }
    $checks++
    foreach ($name in $legacy) { if (Test-Path "__tgcache__\$name") { $failed++; Write-Host "FAIL kept $name"; break } }
    $checks++
    foreach ($name in $others) { if (-not (Test-Path "__tgcache__\$name")) { $failed++; Write-Host "FAIL removed $name"; break } }

    # Each mode keeps its own entry: repeating a command rewrites nothing.
    function Get-Stamps { (Get-ChildItem __tgcache__ | ForEach-Object { "$($_.Name) $($_.LastWriteTimeUtc.Ticks)" }) -join ";" }
    foreach ($command in "run --interpret main.tg a b", "run --native main.tg a b", "build main.tg -o out.exe") {
        $parts = $command.Split(" ")
        & $Compiler @parts | Out-Null
        $stamps = Get-Stamps
        & $Compiler @parts | Out-Null
        $checks++
        if ((Get-Stamps) -ne $stamps) { $failed++; Write-Host "FAIL a warm '$command' rewrote the cache" }
    }

    # Parallel processes replacing the same files.
    foreach ($round in "six", "seven", "eight") {
        Set-Word (Join-Path $work "modules\pkg") $round
        $jobs = @()
        foreach ($i in 1..8) {
            $argline = if ($i % 2) { "run main.tg a b" } else { "run --interpret main.tg a b" }
            $p = Start-Process $Compiler -ArgumentList $argline -NoNewWindow -PassThru -RedirectStandardOutput "par$i.out" -RedirectStandardError "par$i.err"
            $null = $p.Handle
            $jobs += $p
        }
        foreach ($i in 1..8) {
            $p = $jobs[$i - 1]
            $p.WaitForExit()
            $checks++
            $text = "$(Get-Content "par$i.out" -Raw)".Trim()
            if ($text -ne "$round 3" -or $p.ExitCode -ne 3) { $failed++; Write-Host "FAIL parallel $round #$i : '$text' exit $($p.ExitCode) $(Get-Content "par$i.err" -Raw)" }
        }
        $checks++
        if ((Get-CacheNames) -ne $names) { $failed++; Write-Host "FAIL files after parallel runs: $(Get-CacheNames)" }
    }

    # A cached build is byte for byte the clean build, whatever kind of edit led
    # to it: a body, a signature, a class layout, a constant, an implicit generic.
    $library = Join-Path $work "modules\pkg\part.tg"
    [IO.File]::WriteAllText((Join-Path $work "app.tg"), "from pkg.part import Box, make, show, LIMIT`n`nb: Box = make()`nprint(show(b), LIMIT)`n")
    $base = "LIMIT: int = 3`n`nclass Box:`n    a: int`n    def __init__(self) -> None:`n        self.a = 1`n`ndef make() -> Box:`n    return Box()`n`ndef twice(v):`n    return v + v`n`ndef show(b: Box) -> str:`n    return str(twice(b.a))`n"
    $edits = [ordered]@{
        "start"            = $base
        "body"             = $base.Replace("self.a = 1", "self.a = 21")
        "constant"         = $base.Replace("LIMIT: int = 3", "LIMIT: int = 4000000000")
        "class layout"     = $base.Replace("    a: int`n", "    z: str`n    a: int`n").Replace("self.a = 1", "self.z = `"q`"`n        self.a = 5")
        "signature"        = $base.Replace("def show(b: Box) -> str:", "def show(b: Box, mark: str = `"!`") -> str:").Replace("return str(twice(b.a))", "return str(twice(b.a)) + mark")
        "generic argument" = $base.Replace("return str(twice(b.a))", "return twice(str(b.a))")
        "back to start"    = $base
    }
    foreach ($edit in $edits.Keys) {
        [IO.File]::WriteAllText($library, $edits[$edit])
        foreach ($round in "cold", "warm") {
            & $Compiler build app.tg -o cached.exe | Out-Null
            & $Compiler build app.tg --no-cache -o clean.exe | Out-Null
            $checks++
            if ((Get-FileHash cached.exe).Hash -ne (Get-FileHash clean.exe).Hash) { $failed++; Write-Host "FAIL build differs from a clean build: $edit, $round" }
            $want = (& .\clean.exe) -join "|"
            foreach ($mode in "interpret", "default") {
                $checks++
                if ($mode -eq "interpret") { $got = (& $Compiler run --interpret app.tg) -join "|" }
                else { $got = (& $Compiler run app.tg) -join "|" }
                if ($got -ne $want) { $failed++; Write-Host "FAIL $mode after $edit, $round : '$got' wanted '$want'" }
            }
        }
    }
}
finally {
    Pop-Location
    Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host "SUMMARY checks=$checks fail=$failed"
exit $failed
