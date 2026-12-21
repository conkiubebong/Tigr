# compiler/tests/check_linux_parity.ps1
#
# Survey of the Linux x64 back end against the Windows x64 back end: every
# compiler/tests/win_test*.tg is built for both targets with the same compiler,
# both programs are run (the ELF in WSL) and stdout and the exit code are
# compared. A win_args_<name>.txt holds the command line, as for
# check_native_win.ps1.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File check_linux_parity.ps1 -Compiler <daomai.exe> [-Only a,b] [-TimeoutSeconds 30]
#
# Verdicts: SAME (equal output and exit code), DIFF (both ran, outputs differ),
# NOBUILD (the Linux build was refused; the reason is printed), WINFAIL (the
# Windows build or run failed: not comparable). Exit code: number of DIFF.
# Scratch output: <repo>\.scratch\linux-parity\.

param(
    [Parameter(Mandatory = $true)][string]$Compiler,
    [string[]]$Only = @(),
    [int]$TimeoutSeconds = 30
)

$ErrorActionPreference = 'Continue'
$Only = @($Only | ForEach-Object { $_ -split "," } | Where-Object { $_ -ne "" })
$tests = $PSScriptRoot
$repo = Split-Path (Split-Path $tests -Parent) -Parent
$scratch = Join-Path $repo ".scratch\linux-parity"
New-Item -ItemType Directory -Force $scratch | Out-Null
$Compiler = (Resolve-Path $Compiler).Path

function ConvertTo-WslPath([string]$p) {
    $full = (Resolve-Path $p).Path
    return "/mnt/" + $full.Substring(0, 1).ToLower() + $full.Substring(2).Replace('\', '/')
}

function Invoke-Timed([string]$exe, [string[]]$argv, [string]$stdoutFile) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.Arguments = ($argv | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } }) -join ' '
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.RedirectStandardInput = $true
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.WorkingDirectory = $scratch
    $p = [System.Diagnostics.Process]::Start($psi)
    $p.StandardInput.Close()
    $errTask = $p.StandardError.ReadToEndAsync()
    $outTask = $p.StandardOutput.ReadToEndAsync()
    if (-not $p.WaitForExit($TimeoutSeconds * 1000)) { try { $p.Kill() } catch {}; return @{ code = -999; out = "" } }
    $p.WaitForExit()
    $out = $outTask.Result
    return @{ code = $p.ExitCode; out = $out.Replace("`r`n", "`n") }
}

$counts = @{ SAME = 0; DIFF = 0; NOBUILD = 0; WINFAIL = 0 }
foreach ($src in (Get-ChildItem (Join-Path $tests "win_test*.tg") | Sort-Object Name)) {
    $name = $src.BaseName
    if ($Only.Count -gt 0 -and ($Only -notcontains $name)) { continue }
    $argv = @()
    $argFile = Join-Path $tests "win_args_$name.txt"
    if (Test-Path $argFile) { $argv = @((Get-Content $argFile -Raw).Trim() -split '\s+' | Where-Object { $_ -ne "" }) }

    $exe = Join-Path $scratch "$name.exe"
    $elf = Join-Path $scratch $name
    Remove-Item $exe, $elf -ErrorAction SilentlyContinue
    & $Compiler build $src.FullName -o $exe *> $null
    if (-not (Test-Path $exe)) { Write-Host "WINFAIL $name (windows build)"; $counts.WINFAIL++; continue }
    $msg = & $Compiler build $src.FullName --target linux-x64 -o $elf 2>&1 | Out-String
    if (-not (Test-Path $elf)) {
        $reason = ($msg -replace '(?s).*coverage: ', '' -replace '\s*\(see linux_runtime\.tg/.*', '').Trim()
        if ($reason.Length -gt 140) { $reason = $reason.Substring(0, 140) }
        Write-Host "NOBUILD $name : $reason"
        $counts.NOBUILD++
        continue
    }
    $w = Invoke-Timed $exe $argv ""
    if ($w.code -eq -999) { Write-Host "WINFAIL $name (windows run timed out)"; $counts.WINFAIL++; continue }
    $l = Invoke-Timed "wsl.exe" (@("-e", (ConvertTo-WslPath $elf)) + $argv) ""
    if ($l.code -eq $w.code -and $l.out -eq $w.out) {
        Write-Host "SAME $name"
        $counts.SAME++
    } else {
        Write-Host "DIFF $name (exit windows $($w.code), linux $($l.code))"
        Set-Content -Encoding ascii (Join-Path $scratch "$name.win.out") $w.out
        Set-Content -Encoding ascii (Join-Path $scratch "$name.linux.out") $l.out
        $counts.DIFF++
    }
}
Write-Host "check_linux_parity: SAME $($counts.SAME), DIFF $($counts.DIFF), NOBUILD $($counts.NOBUILD), WINFAIL $($counts.WINFAIL)"
exit $counts.DIFF
