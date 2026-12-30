param(
    [Parameter(Mandatory = $true)][string]$Binary,
    [Parameter(Mandatory = $true)][string]$Version,
    [Parameter(Mandatory = $true)][string]$SourceCommit
)

if ($SourceCommit -cnotmatch '^[0-9a-f]{40}$') { throw 'Expected a full lowercase source SHA' }
$output = @(& $Binary --version 2>&1)
if ($LASTEXITCODE -ne 0) { throw "--version failed for $Binary" }
$details = $output -join [Environment]::NewLine
$versionLines = @($output -cmatch '^DaoMai ')
if ($versionLines.Count -ne 1 -or $versionLines[0] -cne "DaoMai $Version") {
    throw "--version does not report DaoMai $Version`: $details"
}
$commitLines = @($output -cmatch '^Build commit: ')
if ($commitLines.Count -ne 1 -or $commitLines[0] -cne "Build commit: $SourceCommit") {
    throw "--version does not report Build commit: $SourceCommit`: $details"
}
$stateLines = @($output -cmatch '^Build source: ')
if ($stateLines.Count -ne 1 -or $stateLines[0] -cnotmatch '^Build source: (clean|dirty)$') {
    throw "--version does not declare clean/dirty source state`: $details"
}
Write-Output "VERSION-PROVENANCE-OK version=$Version commit=$SourceCommit"
