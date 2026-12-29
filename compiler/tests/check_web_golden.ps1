param(
    [Parameter(Mandatory)][string]$Runner,
    [Parameter(Mandatory)][string]$ModuleRoot,
    [string]$Output = '.tmp/web-golden'
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'web_gate_paths.ps1')
$Runner = (Resolve-Path -LiteralPath $Runner).Path
$ModuleRoot = (Resolve-Path -LiteralPath $ModuleRoot).Path
$moduleArgs = @(Get-WebModuleArgs @($ModuleRoot))
$Output = [IO.Path]::GetFullPath($Output)
New-Item -ItemType Directory -Force -Path $Output | Out-Null
$goldenPath = Join-Path $PSScriptRoot 'fixtures\web_golden.json'
$golden = Get-Content -LiteralPath $goldenPath -Raw | ConvertFrom-Json
if ($golden.schema -ne 'tigr-web-golden/1') { throw 'unsupported Web golden schema' }
$fixture = Get-WebFixturePath $ModuleRoot 'test_web_assets.tg'
& $Runner run @moduleArgs $fixture $Output
if ($LASTEXITCODE -ne 0) { throw "Web golden fixture failed ($LASTEXITCODE)" }
foreach ($property in $golden.files.psobject.Properties) {
    $path = Join-Path $Output $property.Name
    if (-not (Test-Path -LiteralPath $path)) { throw "Web golden file missing: $($property.Name)" }
    $actual = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLower()
    if ($actual -ne $property.Value) { throw "Web golden mismatch: $($property.Name) expected $($property.Value), got $actual" }
}
'web golden: deterministic asset hashes match tigr-web-golden/1'
