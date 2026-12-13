<#
.SYNOPSIS
Verifies SSA option dispatch and runtime checks on Windows and Linux.
.DESCRIPTION
Builds the same checked program for each target, then executes every build
with the platform loader. Runs with PowerShell 7 and a WSL2 Linux distro.
.PARAMETER Compiler
Path to the native Windows compiler under test.
.PARAMETER Output
New directory for programs and emitted images. Existing directories are rejected.
.PARAMETER Baseline
Optional pre-change compiler for comparing the ordinary PE and ELF output hashes.
#>
param(
    [Parameter(Mandatory)][string]$Compiler,
    [Parameter(Mandatory)][string]$Output,
    [string]$Wsl = 'Debian',
    [string]$Baseline = '',
    [string]$WslScratch = ''
)
$ErrorActionPreference = 'Stop'
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
if ($Baseline) { $Baseline = (Resolve-Path -LiteralPath $Baseline).Path }
$root = New-Item -ItemType Directory -Path $Output
$path = Join-Path $root.FullName ('probe ' + [char]0x03bb)
$null = New-Item -ItemType Directory -Path $path
$self = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$source = Join-Path $path 'profile.tg'
$trap = Join-Path $path 'overflow.tg'
@'
def compute(x: int) -> int:
    """Multiply within a range that lets the optimizer prove safety."""
    if x >= 0 and x <= 32:
        return x * 5
    return -1

def sample() -> int:
    """Exercise list indexing together with the arithmetic."""
    values: list[int] = [4, 7, 11]
    return compute(values[1])

print(sample())
'@ | Set-Content -LiteralPath $source -Encoding ascii
@'
def multiply(x: int) -> int:
    """Keep the overflow check for an unrestricted integer."""
    return x * 5

print("before")
print(multiply(9223372036854775807))
'@ | Set-Content -LiteralPath $trap -Encoding ascii

function Invoke-Probe([string]$Program, [string[]]$Command) {
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.FileName = $Program
    $start.WorkingDirectory = $path
    $start.UseShellExecute = $false
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    if ($Program -eq 'wsl.exe') {
        $start.StandardOutputEncoding = [Text.Encoding]::UTF8
        $start.StandardErrorEncoding = [Text.Encoding]::UTF8
    }
    foreach ($argument in $Command) { $start.ArgumentList.Add($argument) }
    $child = [Diagnostics.Process]::Start($start)
    try {
        $stdout = $child.StandardOutput.ReadToEndAsync()
        $stderr = $child.StandardError.ReadToEndAsync()
        if (!$child.WaitForExit(30000)) {
            $child.Kill($true)
            throw "Timed out: $Program"
        }
        return @{ Code = $child.ExitCode; Out = $stdout.Result.Trim(); Err = $stderr.Result.Trim() }
    } finally {
        $child.Dispose()
    }
}

function Invoke-Image([string]$File, [string]$Target, [string[]]$Command = @()) {
    if ($Target -eq 'windows') { return Invoke-Probe $File $Command }
    $guest = Invoke-Probe 'wsl.exe' @('-d', $Wsl, '--', 'wslpath', '-a', $File.Replace('\','/'))
    if ($guest.Code) { throw "Unable to resolve WSL path: $($guest.Err)" }
    $image = $guest.Out
    if ($WslScratch) {
        $image = $WslScratch.TrimEnd('/') + '/' + (Split-Path -Leaf $File)
        $copy = Invoke-Probe 'wsl.exe' @('-d', $Wsl, '--exec', 'cp', '--', $guest.Out, $image)
        if ($copy.Code) { throw "Unable to stage ELF in WSL scratch: $($copy.Err)" }
        $mode = Invoke-Probe 'wsl.exe' @('-d', $Wsl, '--exec', 'chmod', '+x', '--', $image)
        if ($mode.Code) { throw "Unable to set stage execute permission: $($mode.Err)" }
    }
    return Invoke-Probe 'wsl.exe' (@('-d', $Wsl, '--exec', $image) + $Command)
}

foreach ($target in 'windows', 'linux') {
    $suffix = if ($target -eq 'windows') { 'exe' } else { 'elf' }
    $images = @{}
    $sets = [ordered]@{
        default = @()
        no_mulconst = @('--ssa-no-mulconst')
        diagnostic = @('--backend-stats', '--ssa-live-check', '--ssa-dump=compute')
        no_opt = @('--ssa-no-opt')
        overlap = @('--ssa-no-licm', '--ssa-no-opt', '--ssa-no-licm')
    }
    foreach ($label in $sets.Keys) {
        $file = Join-Path $path "$target-$label.$suffix"
        $build = Invoke-Probe $Compiler (@($source, "--target=$target", '--backend=ssa', '--path', $self, '-o', $file) + $sets[$label])
        if ($build.Code -or !(Test-Path -LiteralPath $file)) { throw "$target $label build failed: $($build.Out) $($build.Err)" }
        if ($label -eq 'diagnostic') {
            if ($build.Out -notmatch '(?m)^backend: .*0 by the stack back end' -or
                $build.Out -notmatch '(?m)^liveness-check: .*fail=0' -or
                $build.Out -notmatch 'allocation compute:') {
                throw "$target diagnostics missing or failed: $($build.Out)"
            }
        }
        $run = Invoke-Image $file $target
        if ($run.Code -ne 0 -or $run.Out -ne '35' -or $run.Err) { throw "$target $label runtime mismatch: $($run.Out) $($run.Err)" }
        $images[$label] = (Get-FileHash -LiteralPath $file).Hash
        "$target $label build=0 run=0 output=35"
    }
    if ($images.default -eq $images.no_mulconst) { throw "$target multiplier option did not change the image" }
    if ($images.default -ne $images.diagnostic) { throw "$target diagnostics changed the image" }
    if ($images.no_opt -ne $images.overlap) { throw "$target overlapping flags changed the image" }
    "$target multiplier option changes image; diagnostics and overlapping flags preserve matching hashes"
    foreach ($profile in 'release', 'debug', 'implicit') {
        $file = Join-Path $path "$target-profile-$profile.$suffix"
        $command = @('build', $source, "--target=$target", '--path', $self, '--backend-stats', '-o', $file)
        if ($profile -ne 'implicit') { $command += "--$profile" }
        $build = Invoke-Probe $Compiler $command
        $expected = if ($profile -eq 'release') { $images.default } else { $images.no_opt }
        if ($build.Code -or !(Test-Path -LiteralPath $file) -or
            (Get-FileHash -LiteralPath $file).Hash -ne $expected -or
            $build.Out -notmatch '(?m)^backend: .*0 by the stack back end') {
            throw "$target $profile build profile differs from the existing SSA mode: $($build.Out)"
        }
        $run = Invoke-Image $file $target
        if ($run.Code -or $run.Out -ne '35' -or $run.Err) {
            throw "$target $profile build profile runtime mismatch"
        }
        "$target $profile build profile matches the existing SSA image, run=0"
    }
    if ($Baseline) {
        $file = Join-Path $path "$target-reference.$suffix"
        $build = Invoke-Probe $Baseline @($source, "--target=$target", '--backend=ssa', '--path', $self, '-o', $file)
        if ($build.Code -or (Get-FileHash -LiteralPath $file).Hash -ne $images.default) {
            throw "$target default image differs from the reference: $($build.Out) $($build.Err)"
        }
        "$target default SHA-256 matches pre-change compiler"
    }
    foreach ($label in 'default', 'no_opt') {
        $file = Join-Path $path "$target-overflow-$label.$suffix"
        $build = Invoke-Probe $Compiler (@($trap, "--target=$target", '--backend=ssa', '--path', $self, '-o', $file) + $sets[$label])
        if ($build.Code) { throw "$target overflow fixture build failed: $($build.Out) $($build.Err)" }
        $run = Invoke-Image $file $target
        if ($run.Code -ne 70 -or $run.Out -ne 'before' -or $run.Err -notmatch 'integer overflow') {
            throw "$target $label overflow changed: $($run.Code), $($run.Out), $($run.Err)"
        }
        "$target $label overflow build=0 run=70 output=before"
    }
    $listFixture = Join-Path $PSScriptRoot 'win_test_ssa_f64_list_add.tg'
    $sseMessage = '(?m)^x64: SSE2 float64 list addition\r?$'
    $spanMessage = '(?m)^x64: SSE2 float64 list span addition\r?$'
    foreach ($function in 'add_values', 'add_span', 'add_shifted') {
        $file = Join-Path $path "$target-$function.$suffix"
        $command = @('build', $listFixture, "--target=$target", '--path', $self, '--release',
            '--strict', "--ssa-dump=$function", '-o', $file)
        $build = Invoke-Probe $Compiler $command
        if ($build.Code -or $build.Out -notmatch "(?m)^ssa $function \(optimised\):" -or
            (($build.Out -match $sseMessage) -ne ($function -eq 'add_values')) -or
            (($build.Out -match $spanMessage) -ne ($function -eq 'add_span'))) {
            throw "$target incorrect float64 list lowering for ${function}`n$($build.Out) $($build.Err)"
        }
        $run = Invoke-Image $file $target
        if ($run.Code -ne 0 -or $run.Out -ne 'float64 list addition' -or $run.Err) {
            throw "$target float64 list fixture failed $($run.Out) $($run.Err)"
        }
        if ($function -ne 'add_shifted') {
            $shortMode = if ($function -eq 'add_span') { 'shortspan' } else { 'short' }
            $short = Invoke-Image $file $target @($shortMode)
            if ($short.Code -ne 70 -or $short.Out -or $short.Err -ne 'trap: index out of range') {
                throw "$target float64 list fallback failed $($short.Out) $($short.Err)"
            }
        }
    }
    "$target SSE2 whole-list and span addition, aliasing, bounds fallback and shifted-index rejection passed"
}
foreach ($flag in '--backend=stack', '--ssa-range=0:1') {
    $file = Join-Path $path 'forbidden.elf'
    $build = Invoke-Probe $Compiler @($source, '--target=linux', '--path', $self, $flag, '-o', $file)
    if ($build.Code -ne 2 -or $build.Out -notmatch 'Linux requires the SSA backend' -or
        (Test-Path -LiteralPath $file)) {
        throw "Linux accepted unsupported option $flag"
    }
    "linux $flag rejected with exit=2 and no image"
}
$help = Invoke-Probe $Compiler @('build', '--help')
if ($help.Code -or $help.Out -notmatch 'daomai build.*--debug\|--release') {
    throw 'Named build profile help missing'
}
$profileOutput = Join-Path $path 'profile-conflict.exe'
foreach ($invalid in @('--release --debug', '--release --backend=stack')) {
    $build = Invoke-Probe $Compiler (@('build', $source, '-o', $profileOutput) + ($invalid -split ' '))
    if ($build.Code -ne 2 -or (Test-Path -LiteralPath $profileOutput)) {
        throw "Build profiles accepted invalid options: $invalid"
    }
}
'Build profile conflicts: both rejected with exit 2 and no image'
'SSA target options: all checks passed'
