# compiler/tests/check_strict.ps1  (ONO-0438, test plan layer L3; first version: ONO-0426)
#
# Negative tests of the self-hosted front end: every case of win_strict_cases.txt must be
# rejected by the native tigrc with exit status 1 and without an executable, and the FIRST
# line it prints must name the expected file and line and contain the expected message (see
# the header of win_strict_cases.txt for the format). The cases that import a module find it
# below this folder (win_mod\...) through --path.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File check_strict.ps1 [-Compiler <tigrc.exe>]
#       [-Tigr <tigr.exe>] [-Only <name>[,<name>]]
#
# -Compiler: the native tigrc to test. Default: the stage-2 compiler of
#   check_selfhost_fixedpoint.ps1 (repos\tigr\.scratch\win-native\fixedpoint\tigrc2.exe), built
#   through that script (-NoPrograms -ReuseStage1, with -Tigr) when it is missing.
# Output: one PASS / FAIL line per case, then `SUMMARY cases=N pass=N fail=N`.
# Exit code 0 = every case passed, 1 = a case failed, 99 = setup problem.
# Scratch output: repos\tigr\.scratch\strict\ (git-ignored). ASCII only.

param(
    [string]$Compiler = "",
    [string]$Tigr = "",
    [string[]]$Only = @()
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot "check_common.ps1")
Initialize-Tmp
$Only = @($Only | ForEach-Object { $_ -split "," } | Where-Object { $_ -ne "" })
$paths = Get-RepoPaths $PSScriptRoot
$testsDir = $paths.Tests
if ($Compiler -eq "") {
    $Compiler = Join-Path $paths.Fixed "tigrc2.exe"
    if (-not (Test-Path $Compiler)) {
        if ($Tigr -eq "") { $Tigr = Find-Oracle $paths }
        & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $testsDir "check_selfhost_fixedpoint.ps1") -Tigr $Tigr -NoPrograms -ReuseStage1 | Select-Object -Last 1 | Write-Host
    }
}
if (-not (Test-Path $Compiler)) { Write-Host "check_strict: native compiler not found: $Compiler"; Write-Host "SUMMARY cases=0 pass=0 fail=1"; exit 99 }
$Compiler = (Resolve-Path $Compiler).Path
$work = Join-Path $paths.Repo ".scratch\strict"
New-Item -ItemType Directory -Force $work | Out-Null

# The cases file.
$cases = @()
$current = $null
foreach ($line in [IO.File]::ReadAllLines((Join-Path $testsDir "win_strict_cases.txt"))) {
    if ($line.StartsWith("### ")) {
        if ($null -ne $current) { $cases += $current }
        $parts = $line.Substring(4).Split("|", 3)
        $current = @{ Name = $parts[0].Trim(); Where = $parts[1].Trim(); Message = $parts[2].Trim(); Lines = New-Object System.Collections.ArrayList }
    } elseif ($null -ne $current) {
        [void]$current.Lines.Add($line)
    }
}
if ($null -ne $current) { $cases += $current }
if ($Only.Count -gt 0) { $cases = @($cases | Where-Object { $Only -contains $_.Name }) }

$pass = 0; $fail = 0
$utf8 = New-Object Text.UTF8Encoding($false)
foreach ($case in $cases) {
    $name = $case.Name
    $src = Join-Path $work "$name.tg"
    $exe = Join-Path $work "$name.exe"
    if (Test-Path $exe) { try { Remove-Item $exe -Force } catch { Rename-Item $exe ($exe + "." + [guid]::NewGuid().ToString("N").Substring(0, 6) + ".old") } }
    while ($case.Lines.Count -gt 0 -and $case.Lines[$case.Lines.Count - 1] -eq "") { $case.Lines.RemoveAt($case.Lines.Count - 1) }
    $text = ($case.Lines -join "`n") + "`n"
    if ($name.StartsWith("bytes_")) {
        # ONO-0454: in a case named bytes_*, `\xNN` is the raw byte NN (a file that is not UTF-8).
        $bytes = New-Object System.Collections.Generic.List[byte]
        $pieces = [regex]::Split($text, '(\\x[0-9A-Fa-f]{2})')
        foreach ($piece in $pieces) {
            if ($piece -match '^\\x[0-9A-Fa-f]{2}$') { $bytes.Add([Convert]::ToByte($piece.Substring(2), 16)) }
            else { $bytes.AddRange($utf8.GetBytes($piece)) }
        }
        [IO.File]::WriteAllBytes($src, $bytes.ToArray())
    } else {
        [IO.File]::WriteAllText($src, $text, $utf8)
    }
    $r = Invoke-Proc -Exe $Compiler -Arguments @((Quote-Arg $src), "-o", (Quote-Arg $exe), "--path", (Quote-Arg $testsDir)) -WorkingDirectory $work -TimeoutSeconds 30
    $first = @($r.Text -split "`r?`n" | Where-Object { $_ -ne "" }) | Select-Object -First 1
    if ($null -eq $first) { $first = "" }
    $where = $case.Where.Replace("{}", "$name.tg") + ": "
    $ok = ($r.Code -eq 1) -and (-not (Test-Path $exe)) -and $first.Contains($where) -and $first.Contains($case.Message)
    if ($ok) {
        $pass++
        Write-Host "PASS  $name  $first"
    } else {
        $fail++
        Write-Host "FAIL  $name  exit=$($r.Code); expected '$where...$($case.Message)'; got: $first"
    }
}
Write-Host "SUMMARY cases=$($cases.Count) pass=$pass fail=$fail"
if ($fail -gt 0 -or $cases.Count -eq 0) { exit 1 }
exit 0
