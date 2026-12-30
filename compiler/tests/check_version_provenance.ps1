param(
    [string]$Tigr = "",
    [string]$ExpectedVersion = "",
    [string]$ExpectedCommit = ""
)

$ErrorActionPreference = "Stop"
$root = (Resolve-Path (Join-Path $PSScriptRoot "..\..\")).Path
$toolText = Get-Content -Raw (Join-Path $root "cli\tool_update.tg")
$driverText = Get-Content -Raw (Join-Path $root "cli\daomai_driver.tg")
$packagerText = Get-Content -Raw (Join-Path $root "compiler\packaging\build_release.tg")

if ($toolText -notmatch 'DAOMAI_BUILD_COMMIT\s*=\s*"working-tree"') {
    throw "tool_update.tg must expose the unstamped commit marker"
}
if ($toolText -notmatch 'DAOMAI_BUILD_STATE\s*=\s*"dirty"') {
    throw "tool_update.tg must expose the unstamped dirty marker"
}
if ($driverText -notmatch 'DAOMAI_BUILD_COMMIT') { throw "CLI does not import build commit" }
if ($driverText -notmatch 'DAOMAI_BUILD_STATE') { throw "CLI does not import build state" }
if ($driverText -notmatch 'Build commit:') { throw "CLI does not print build commit" }
if ($driverText -notmatch 'Build source:') { throw "CLI does not print build state" }
if ($packagerText -notmatch 'stamp_build_provenance') {
    throw "packager does not stamp provenance before self-build"
}
if ($packagerText -notmatch 'DAOMAI_BUILD_COMMIT') {
    throw "packager does not replace the commit marker"
}
if ($packagerText -notmatch 'DAOMAI_BUILD_STATE') {
    throw "packager does not replace the state marker"
}
if ($packagerText -notmatch 'resolve_revision') {
    throw "packager does not resolve refs to a full source commit"
}

if ($Tigr -ne "") {
    $output = @(& $Tigr --version 2>&1)
    if ($LASTEXITCODE -ne 0) { throw "compiler --version failed: $output" }
    $versions = @($output -cmatch '^DaoMai ')
    $commits = @($output -cmatch '^Build commit: ')
    $states = @($output -cmatch '^Build source: ')
    if ($versions.Count -ne 1 -or ($ExpectedVersion -ne "" -and $versions[0] -cne "DaoMai $ExpectedVersion")) {
        throw "Unexpected compiler version: $output"
    }
    if ($commits.Count -ne 1 -or ($ExpectedCommit -ne "" -and $commits[0] -cne "Build commit: $ExpectedCommit")) {
        throw "Unexpected compiler commit: $output"
    }
    if ($states.Count -ne 1 -or $states[0] -cnotmatch '^Build source: (clean|dirty)$') {
        throw "Unexpected compiler source state: $output"
    }
    Write-Output $output
}

Write-Output "VERSION-PROVENANCE-SOURCE-OK"
