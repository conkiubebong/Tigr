# compiler/tests/check_selfhost_fixedpoint.ps1  (ONO-0409)
#
# The fixed point of the self-hosted compiler, with real files.
#
#   stage 1   tigr run main.tg -- main.tg -o tigrc1.exe       the interpreter runs the compiler
#   stage 2   tigrc1.exe main.tg -o tigrc2.exe                the compiler compiles itself
#   stage 3   tigrc2.exe main.tg -o tigrc3.exe                and once more
#
# Required: tigrc2.exe and tigrc3.exe are the same file, byte for byte. Reported, and expected:
# tigrc1.exe is that same file too (the interpreted compiler and the native compiler agree).
# Then, unless -NoPrograms is given, check_native_win.ps1 -Compiler tigrc2.exe compiles and runs
# every test program with the stage-2 compiler; no program may FAIL, and every image must be
# byte-identical to the one the interpreted compiler writes.
#
# One line says how it went:
#   FIXEDPOINT-OK   stage1 == stage2 == stage3: <bytes> bytes, sha256 <hash>; stage 1 <s> s, ...
#   FIXEDPOINT-FAIL <what differed or failed first>
# Exit code 0 / 1.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File check_selfhost_fixedpoint.ps1 [-Tigr <tigr.exe>]
#                                                             [-NoPrograms] [-ReuseStage1]
#
# -ReuseStage1: skip stage 1 when tigrc1.exe exists and is newer than every source file of the
#   compiler (stage 1 takes minutes: the interpreter indexes a string in time proportional to its
#   length, so lexing a file is quadratic in its size).
#
# The compiler's sources: every *.tg of compiler\ (without tests\ and modules\) and cli\, and
# pe_writer.tg / byteints.tg / hexcodec.tg from .scratch\new-repos or compiler\modules. Without -Tigr,
# and with no Rust-hosted tigr.exe there, daomai.exe on PATH runs stage 1. Output:
# repos\tigr\.scratch\win-native\fixedpoint\ (git-ignored).

param(
    [string]$Tigr = "",
    [switch]$NoPrograms,
    [switch]$ReuseStage1
)

. (Join-Path $PSScriptRoot "check_common.ps1")
$ErrorActionPreference = 'Stop'
# --- ONO-0439: a test program that crashes must not reach Windows Error Reporting (inherited
# by every process this script starts; without it each crash leaves a WER report) ---
if (-not ('Ono0439.ErrMode' -as [type])) { Add-Type -Namespace Ono0439 -Name ErrMode -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetErrorMode(uint mode);' }
[void][Ono0439.ErrMode]::SetErrorMode(0x8003)  # FAILCRITICALERRORS | NOGPFAULTERRORBOX | NOOPENFILEERRORBOX
# --- end ONO-0439 ---
$testsDir = $PSScriptRoot
$selfHosting = Split-Path $testsDir -Parent
$repo = Split-Path $selfHosting -Parent
$control = Split-Path (Split-Path $repo -Parent) -Parent
if ($Tigr -eq "") { $Tigr = Join-Path $control ".scratch\bin-pe\tigr.exe" }
if (-not (Test-Path $Tigr)) { $found = Get-Command daomai.exe -ErrorAction SilentlyContinue; if ($found) { $Tigr = $found.Source } }
if (-not (Test-Path $Tigr)) { Write-Host "FIXEDPOINT-FAIL tigr.exe not found: $Tigr"; exit 1 }
$Tigr = (Resolve-Path -LiteralPath $Tigr).Path
$newRepos = Join-Path $control ".scratch\new-repos"
$peRepo = Join-Path $newRepos "tigr-pe"
$bytesRepo = Join-Path $newRepos "tigr-bytesutil"
$shaRepo = Join-Path $newRepos "tigr-sha256"
$checksumsRepo = Join-Path $newRepos "tigr-checksums"
if (-not (Test-Path $peRepo)) { $peRepo = Join-Path $repo "compiler\modules\tigr_pe" }
if (-not (Test-Path $bytesRepo)) { $bytesRepo = Join-Path $repo "compiler\modules\tigr_bytesutil" }
if (-not (Test-Path $shaRepo)) { $shaRepo = Join-Path $repo "compiler\modules\tigr_sha256" }
if (-not (Test-Path $checksumsRepo)) { $checksumsRepo = Join-Path $repo "compiler\modules\tigr_checksums" }
$work = Join-Path $repo ".scratch\win-native\fixedpoint"
New-Item -ItemType Directory -Force $work | Out-Null
if (Test-Path "F:\tigr-target\tmp") { $env:TMP = "F:\tigr-target\tmp"; $env:TEMP = "F:\tigr-target\tmp" }

# The folders of the compiler's modules: TIGR_PATH for the interpreter, --path for tigrc itself.
# ONO-0488: tigr-sha256 / tigr-checksums added alongside tigr-bytesutil (hexcodec/byteints/strbytes)
# so the module search path agrees with the other self-hosted test tooling.
$cliRepo = Join-Path $repo "cli"
$modulePaths = @($cliRepo, $selfHosting, (Join-Path $selfHosting "native"), (Join-Path $selfHosting "wasm\lib"), (Join-Path $selfHosting "runtime"), $peRepo, $bytesRepo, $shaRepo, $checksumsRepo)
$env:TIGR_PATH = $modulePaths -join ";"
$source = Join-Path $selfHosting "main.tg"
# Every compiler package and the CLI (the tests and the vendored modules/ folder excluded), and the
# module files the compiler imports.
$sourceFiles = @(Get-ChildItem $selfHosting -Recurse -Filter "*.tg" | Where-Object { $_.FullName.Substring($selfHosting.Length) -notmatch '^\\(tests|modules)\\' } | ForEach-Object { $_.FullName })
$sourceFiles += @(Get-ChildItem $cliRepo -Recurse -Filter "*.tg" | ForEach-Object { $_.FullName })
$sourceFiles += @((Join-Path $peRepo "pe_writer.tg"), (Join-Path $bytesRepo "byteints.tg"), (Join-Path $bytesRepo "hexcodec.tg"))
$sourceBytes = 0; $sourceLines = 0
foreach ($f in $sourceFiles) { $sourceBytes += (Get-Item $f).Length; $sourceLines += @(Get-Content $f).Count }

function Quote-Arg([string]$s) { return $s }

function Invoke-Stage([string]$exe, [string[]]$prefix, [string]$output, [string]$stem) {
    # Runs one compiler (the interpreter with `run main.tg --`, or a tigrc executable) on main.tg.
    if (Test-Path $output) {
        # An executable that a dead-but-not-reaped process still maps cannot be deleted, only renamed.
        try { Remove-Item $output -Force -ErrorAction Stop }
        catch {
            $stale = Join-Path (Split-Path $output -Parent) "stale"
            New-Item -ItemType Directory -Force $stale | Out-Null
            Move-Item -LiteralPath $output -Destination (Join-Path $stale ((Split-Path $output -Leaf) + "." + [DateTime]::UtcNow.Ticks)) -Force
        }
    }
    $arguments = @($prefix) + @((Quote-Arg $source), "-o", (Quote-Arg $output))
    foreach ($p in $modulePaths) { $arguments += @("--path", (Quote-Arg $p)) }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $oldLocation = Get-Location
    try {
        Set-Location $work
        & $exe @arguments > "$stem.out" 2> "$stem.err"
        $exitCode = $LASTEXITCODE
    } finally {
        Set-Location $oldLocation
    }
    $seconds = $sw.Elapsed.TotalSeconds
    $text = ([IO.File]::ReadAllText("$stem.out") + [IO.File]::ReadAllText("$stem.err")).Trim()
    return @{ Code = $exitCode; Seconds = $seconds; Text = $text; Ok = ($exitCode -eq 0 -and (Test-Path $output)) }
}

function Get-FirstDifference([string]$a, [string]$b) {
    $x = [IO.File]::ReadAllBytes($a); $y = [IO.File]::ReadAllBytes($b)
    $at = 0
    while ($at -lt $x.Length -and $at -lt $y.Length -and $x[$at] -eq $y[$at]) { $at++ }
    return "$($x.Length) bytes against $($y.Length), first difference at offset $at"
}

function Fail([string]$message) { Write-Host "FIXEDPOINT-FAIL $message"; exit 1 }

$exe1 = Join-Path $work "tigrc1.exe"
$exe2 = Join-Path $work "tigrc2.exe"
$exe3 = Join-Path $work "tigrc3.exe"
Write-Host ("compiler sources: {0} files, {1} lines, {2} bytes" -f $sourceFiles.Count, $sourceLines, $sourceBytes)

# Stage 1: the interpreter runs the compiler on the compiler.
$stage1Note = ""
$reuse = $false
if ($ReuseStage1 -and (Test-Path $exe1)) {
    $built = (Get-Item $exe1).LastWriteTimeUtc
    $reuse = $true
    foreach ($f in $sourceFiles) { if ((Get-Item $f).LastWriteTimeUtc -gt $built) { $reuse = $false } }
}
if ($reuse) {
    $stage1Seconds = 0.0
    $stage1Note = " (reused, not rebuilt)"
    Write-Host "stage 1: reusing $exe1 (newer than every source file)"
} else {
    Write-Host "stage 1: tigr run main.tg -- main.tg -o tigrc1.exe  (the interpreter; this takes minutes) ..."
    $stage1Prefix = @("run") + @(Get-InterpreterFlag $Tigr)
    foreach ($modulePath in $modulePaths) { $stage1Prefix += @("--path", (Quote-Arg $modulePath)) }
    $stage1Prefix += @((Quote-Arg $source), "--", (Quote-Arg $source), "-o", (Quote-Arg $exe1))
    foreach ($modulePath in $modulePaths) { $stage1Prefix += @("--path", (Quote-Arg $modulePath)) }
    $stage1Stem = Join-Path $work "stage1"
    $stage1OldLocation = Get-Location
    $stage1Watch = [Diagnostics.Stopwatch]::StartNew()
    try {
        Set-Location $work
        & $Tigr @stage1Prefix > "$stage1Stem.out" 2> "$stage1Stem.err"
        $stage1Code = $LASTEXITCODE
    } finally {
        Set-Location $stage1OldLocation
    }
    $stage1Text = ([IO.File]::ReadAllText("$stage1Stem.out") + [IO.File]::ReadAllText("$stage1Stem.err")).Trim()
    $s1 = @{ Code = $stage1Code; Seconds = $stage1Watch.Elapsed.TotalSeconds; Text = $stage1Text; Ok = ($stage1Code -eq 0 -and (Test-Path $exe1)) }
    if (-not $s1.Ok) { Fail ("stage 1 (tigr run main.tg) failed, exit=$($s1.Code): " + ($s1.Text -replace "`r?`n", " | ")) }
    $stage1Seconds = $s1.Seconds
}
Write-Host ("stage 1: tigrc1.exe {0} bytes in {1:N1} s{2}" -f (Get-Item $exe1).Length, $stage1Seconds, $stage1Note)

# Stages 2 and 3: the compiler compiles itself, as native code.
$s2 = Invoke-Stage $exe1 @() $exe2 (Join-Path $work "stage2")
if (-not $s2.Ok) { Fail ("stage 2 (tigrc1.exe main.tg) failed, exit=$($s2.Code): " + ($s2.Text -replace "`r?`n", " | ")) }
Write-Host ("stage 2: tigrc2.exe {0} bytes in {1:N1} s" -f (Get-Item $exe2).Length, $s2.Seconds)
$s3 = Invoke-Stage $exe2 @() $exe3 (Join-Path $work "stage3")
if (-not $s3.Ok) { Fail ("stage 3 (tigrc2.exe main.tg) failed, exit=$($s3.Code): " + ($s3.Text -replace "`r?`n", " | ")) }
Write-Host ("stage 3: tigrc3.exe {0} bytes in {1:N1} s" -f (Get-Item $exe3).Length, $s3.Seconds)

$h1 = (Get-FileHash $exe1 -Algorithm SHA256).Hash.ToLower()
$h2 = (Get-FileHash $exe2 -Algorithm SHA256).Hash.ToLower()
$h3 = (Get-FileHash $exe3 -Algorithm SHA256).Hash.ToLower()
if ($h2 -ne $h3) { Fail ("tigrc2.exe and tigrc3.exe differ: " + (Get-FirstDifference $exe2 $exe3)) }
$stages = "stage1 == stage2 == stage3"
if ($h1 -ne $h2) { $stages = "stage2 == stage3, but stage1 DIFFERS (" + (Get-FirstDifference $exe1 $exe2) + ")" }

# The stage-2 compiler on every test program.
$programs = "programs not run (-NoPrograms)"
if (-not $NoPrograms) {
    Write-Host "programs: check_native_win.ps1 -Compiler tigrc2.exe ..."
    $log = Join-Path $work "programs.log"
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $testsDir "check_native_win.ps1") -Tigr $Tigr -Compiler $exe2 > $log 2>&1
    $programsExit = $LASTEXITCODE
    $lines = @(Get-Content $log)
    $verdicts = @($lines | Where-Object { $_ -match "^(PASS|DIFF-REF|FAIL) " })
    foreach ($v in $verdicts) { if ($v.Length -gt 150) { Write-Host ("  " + $v.Substring(0, 150) + " ...") } else { Write-Host "  $v" } }
    $summary = @($lines | Where-Object { $_ -match "^SUMMARY: " }) | Select-Object -Last 1
    $images = @($lines | Where-Object { $_ -match "^IMAGES: " }) | Select-Object -Last 1
    if ($null -eq $summary) { Fail "check_native_win.ps1 -Compiler tigrc2.exe printed no SUMMARY (exit=$programsExit); see $log" }
    if ($programsExit -ne 0 -or $summary -notmatch "fail=0$" -or $images -notmatch "unbuildable=0 ") { Fail ("tigrc2.exe on the test programs: $summary; $images; see $log") }
    $programs = ($summary -replace "^SUMMARY: ", "") + ", " + ($images -replace "^IMAGES: ", "images ")
}

$line = "{0}: {1} bytes, sha256 {2}; stage 1 {3:N1} s{4}, stage 2 {5:N1} s, stage 3 {6:N1} s; sources {7} files, {8} lines; {9}" -f $stages, (Get-Item $exe2).Length, $h2, $stage1Seconds, $stage1Note, $s2.Seconds, $s3.Seconds, $sourceFiles.Count, $sourceLines, $programs
if ($h1 -ne $h2) { Fail $line }
Write-Host "FIXEDPOINT-OK $line"
exit 0
