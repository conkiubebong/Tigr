# compiler/tests/check_linux_backend.ps1
#
# Regression check of the Linux x64 back end gaps closed on the
# linux-backend-gaps branch. For every compiler/tests/linux_gap_<name>.tg that
# has a linux_gap_<name>.expected.txt it
#   1. builds the program with --target linux-x64 and runs the ELF in WSL,
#   2. builds the same program for Windows x64 and runs the exe,
# and requires both outputs to equal the expected file (the Windows output
# when the file was recorded). A missing optional linux_gap_<name>.args.txt
# is not read; a linux_gap_<name>.exit.txt holds an expected exit code; a
# linux_gap_<name>.linux-only marker skips the Windows run (libc.so.6 programs).
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File check_linux_backend.ps1 -Compiler <daomai.exe> [-Only a,b]
#
# Exit code: the number of failures. Scratch output: <repo>\.scratch\linux-gap\.

param(
    [Parameter(Mandatory = $true)][string]$Compiler,
    [string[]]$Only = @(),
    [switch]$NoWindows
)

$ErrorActionPreference = 'Stop'
$Only = @($Only | ForEach-Object { $_ -split "," } | Where-Object { $_ -ne "" })
$tests = $PSScriptRoot
$repo = Split-Path (Split-Path $tests -Parent) -Parent
$scratch = Join-Path $repo ".scratch\linux-gap"
New-Item -ItemType Directory -Force $scratch | Out-Null
$Compiler = (Resolve-Path $Compiler).Path

function ConvertTo-WslPath([string]$p) {
    $full = (Resolve-Path $p).Path
    $drive = $full.Substring(0, 1).ToLower()
    return "/mnt/$drive" + $full.Substring(2).Replace('\', '/')
}

$failures = 0
foreach ($exp in (Get-ChildItem (Join-Path $tests "linux_gap_*.expected.txt") | Sort-Object Name)) {
    $name = $exp.Name -replace '\.expected\.txt$', ''
    if ($Only.Count -gt 0 -and ($Only -notcontains $name) -and ($Only -notcontains ($name -replace '^linux_gap_', ''))) { continue }
    $src = Join-Path $tests "$name.tg"
    $want = [IO.File]::ReadAllText($exp.FullName).Replace("`r`n", "`n")
    $wantExit = 0
    $exitFile = Join-Path $tests "$name.exit.txt"
    if (Test-Path $exitFile) { $wantExit = [int](Get-Content $exitFile -Raw).Trim() }

    $elf = Join-Path $scratch $name
    Remove-Item $elf -ErrorAction SilentlyContinue
    $msg = & $Compiler build $src --target linux-x64 -o $elf 2>&1 | Out-String
    if (-not (Test-Path $elf)) {
        Write-Host "FAIL $name (linux build): $($msg.Trim())"
        $failures++
        continue
    }
    $got = (& wsl -e (ConvertTo-WslPath $elf) | Out-String).Replace("`r`n", "`n")
    $code = $LASTEXITCODE
    $status = "PASS"
    if ($got -ne $want -or $code -ne $wantExit) { $status = "FAIL"; $failures++ }
    Write-Host "$status $name (linux, exit $code)"
    if ($status -eq "FAIL") { Set-Content -Encoding ascii (Join-Path $scratch "$name.linux.out") $got }

    $linuxOnly = Test-Path (Join-Path $tests "$name.linux-only")
    if (-not $NoWindows -and -not $linuxOnly) {
        $exe = Join-Path $scratch "$name.exe"
        Remove-Item $exe -ErrorAction SilentlyContinue
        & $Compiler build $src -o $exe *> $null
        if (-not (Test-Path $exe)) {
            Write-Host "FAIL $name (windows build)"
            $failures++
            continue
        }
        $gotW = (& $exe | Out-String).Replace("`r`n", "`n")
        $codeW = $LASTEXITCODE
        $statusW = "PASS"
        if ($gotW -ne $want -or $codeW -ne $wantExit) { $statusW = "FAIL"; $failures++ }
        Write-Host "$statusW $name (windows, exit $codeW)"
    }
}
Write-Host "check_linux_backend: $failures failure(s)"
exit $failures
