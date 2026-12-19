param(
    [Parameter(Mandatory = $true)][string]$Binary,
    [Parameter(Mandatory = $true)][string]$Version,
    [Parameter(Mandatory = $true)][string]$SourceCommit
)

$output = (& $Binary --version 2>&1 | Out-String).Trim()
if ($LASTEXITCODE -ne 0) { throw "--version failed for $Binary" }
if ($output -notmatch [regex]::Escape($Version)) {
    throw "--version does not contain release version $Version`: $output"
}
if ($output -notmatch [regex]::Escape($SourceCommit)) {
    throw "--version does not contain source commit $SourceCommit`: $output"
}
if ($output -notmatch '(?i)\b(clean|dirty)\b') {
    throw "--version does not declare clean/dirty source state`: $output"
}
Write-Output "VERSION-PROVENANCE-OK version=$Version commit=$SourceCommit"
