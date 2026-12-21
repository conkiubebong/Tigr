[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$Daomai,
    [string]$OutputDirectory = '',
    [string]$OriginalFixture = ''
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'check_common.ps1')
$locations = Get-RepoPaths $PSScriptRoot
$repoRoot = $locations.Repo
if (!$OutputDirectory) { $OutputDirectory = Join-Path $repoRoot 'out/global-ownership-gate' }
$output = (New-Item -ItemType Directory -Force -Path $OutputDirectory).FullName
if (!$OriginalFixture) { $OriginalFixture = Join-Path $PSScriptRoot 'win_mem8_global_replacement.tg' }
$original = (Resolve-Path -LiteralPath $OriginalFixture).Path
$compiler = (Get-Command $Daomai -ErrorAction Stop).Source
$pathArgs = @()
foreach ($root in (Get-ModulePaths $locations)) { $pathArgs += @('--path', (Quote-Arg $root)) }
$pathArgs += @('--path', (Quote-Arg (Join-Path $locations.SelfHosting 'rt')))
$identity = @{
    Compiler = $compiler
    CompilerSha256 = Get-Sha256 $compiler
    OriginalFixture = $original
    OriginalFixtureSha256 = Get-Sha256 $original
    SourceHead = (& git -C $repoRoot rev-parse HEAD)
}
$identity | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $output 'inputs.json') -Encoding utf8

function Save-Outcome([string]$name, $result) {
    [IO.File]::WriteAllText((Join-Path $output ($name + '.out')), $result.Text)
    $result | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $output ($name + '.json')) -Encoding utf8
    if ($result.Code -ne 0) { throw "$name failed with exit $($result.Code): $($result.Text)" }
}

$probes = @(
    @{Name='matrix'; Source='ownership_global_proof_probe.tg'; Counts=@($original)},
    @{Name='state'; Source='ownership_state_dataflow_probe.tg'; Counts=@('')},
    @{Name='lifetime'; Source='ownership_global_lifetime_probe.tg'; Counts=@('1','10','100')}
)
foreach ($probe in $probes) {
    $program = Join-Path $output ($probe.Name + '.exe')
    $arguments = @('build', (Quote-Arg (Join-Path $PSScriptRoot $probe.Source)),
        '--strict', '--release', '--no-cache', '--mem-stats', '--mem-debug',
        '-o', (Quote-Arg $program)) + $pathArgs
    $arguments | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $output ($probe.Name + '-argv.json')) -Encoding utf8
    $built = Invoke-Proc -Exe $compiler -Arguments $arguments -WorkingDirectory $repoRoot -TimeoutSeconds 120
    Save-Outcome ($probe.Name + '-build') $built
    (Get-Sha256 $program) | Set-Content -LiteralPath (Join-Path $output ($probe.Name + '.sha256')) -Encoding ascii
    $iteration = 0
    foreach ($value in $probe.Counts) {
        $runArgs = if ($value -eq '') { @() } else { @((Quote-Arg $value)) }
        $result = Invoke-Proc -Exe $program -Arguments $runArgs -WorkingDirectory $repoRoot -TimeoutSeconds 60
        Save-Outcome ($probe.Name + '-run-' + $iteration) $result
        if ($result.Text -notmatch '(?m)^mem: alloc=\d+ free=\d+ live=0\b') {
            throw "$($probe.Name) has an unbalanced ownership result: $($result.Text)"
        }
        $iteration++
    }
    Write-Output ("PASS " + $probe.Name)
}
Write-Output 'PASS global ownership diagnostics, proofs, state and private table lifetime'
