param(
    [Parameter(Mandatory)][string]$Runner,
    [Parameter(Mandatory)][string]$ModuleRoot,
    [Parameter(Mandatory)][string]$Output
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'web_gate_paths.ps1')
$Runner = (Resolve-Path -LiteralPath $Runner).Path
$ModuleRoot = (Resolve-Path -LiteralPath $ModuleRoot).Path
$moduleArgs = @(Get-WebModuleArgs @($ModuleRoot))
$Output = [IO.Path]::GetFullPath($Output)
$FixtureRoot = Join-Path $PSScriptRoot 'fixtures'
$ContractHtmlPath = Join-Path $FixtureRoot 'web_a11y_contract.html'
$ContractJsonPath = Join-Path $FixtureRoot 'web_a11y_contract.json'

function Assert-Contains([string]$Text, [string]$Needle, [string]$Message) {
    if ($Text.IndexOf($Needle, [StringComparison]::Ordinal) -lt 0) {
        throw $Message
    }
}

function Assert-Regex([string]$Text, [string]$Pattern, [string]$Message) {
    if ($Text -notmatch $Pattern) {
        throw $Message
    }
}

function Convert-HexColor([string]$Color) {
    $value = $Color.Trim().TrimStart('#')
    if ($value.Length -eq 3) {
        $value = (($value[0].ToString() * 2) + ($value[1].ToString() * 2) + ($value[2].ToString() * 2))
    }
    if ($value -notmatch '^[0-9a-fA-F]{6}$') {
        throw "unsupported contrast color: $Color"
    }
    $red = [double]([Convert]::ToInt32($value.Substring(0, 2), 16)) / 255.0
    $green = [double]([Convert]::ToInt32($value.Substring(2, 2), 16)) / 255.0
    $blue = [double]([Convert]::ToInt32($value.Substring(4, 2), 16)) / 255.0
    return @($red, $green, $blue)
}

function Get-RelativeLuminance([double[]]$Rgb) {
    $linear = @()
    foreach ($channel in $Rgb) {
        if ($channel -le 0.03928) { $linear += ($channel / 12.92) }
        else { $linear += [Math]::Pow((($channel + 0.055) / 1.055), 2.4) }
    }
    return (0.2126 * $linear[0]) + (0.7152 * $linear[1]) + (0.0722 * $linear[2])
}

function Get-ContrastRatio([string]$Foreground, [string]$Background) {
    $foregroundRgb = [double[]](Convert-HexColor $Foreground)
    $backgroundRgb = [double[]](Convert-HexColor $Background)
    $foregroundLum = [double](Get-RelativeLuminance -Rgb $foregroundRgb)
    $backgroundLum = [double](Get-RelativeLuminance -Rgb $backgroundRgb)
    $lighter = [double][Math]::Max($foregroundLum, $backgroundLum)
    $darker = [double][Math]::Min($foregroundLum, $backgroundLum)
    return [double](($lighter + 0.05) / ($darker + 0.05))
}

if (-not (Test-Path -LiteralPath $ContractHtmlPath)) { throw "missing accessibility fixture: $ContractHtmlPath" }
if (-not (Test-Path -LiteralPath $ContractJsonPath)) { throw "missing accessibility fixture: $ContractJsonPath" }
$contractHtml = Get-Content -Raw -LiteralPath $ContractHtmlPath
$contract = Get-Content -Raw -LiteralPath $ContractJsonPath | ConvertFrom-Json

# This fixture is deliberately a contract smoke test, not a claim of full WCAG conformance.
Assert-Contains $contractHtml 'id="details-toggle"' 'fixture accessible-name control is missing'
Assert-Contains $contractHtml 'aria-expanded="false"' 'fixture aria-expanded contract is missing'
Assert-Contains $contractHtml 'aria-controls="details-panel"' 'fixture aria-controls contract is missing'
Assert-Contains $contractHtml 'role="dialog"' 'fixture dialog role is missing'
Assert-Contains $contractHtml 'aria-modal="true"' 'fixture modal state is missing'
Assert-Contains $contractHtml 'aria-labelledby="settings-title"' 'fixture dialog accessible name reference is missing'
Assert-Contains $contractHtml 'data-tigr-focus-restore="open-settings"' 'fixture dialog focus-restore contract is missing'
Assert-Contains $contractHtml 'data-tigr-focus-target="settings-dialog"' 'fixture dialog focus-target contract is missing'
Assert-Contains $contractHtml $contract.reduced_motion 'fixture reduced-motion contract is missing'
Assert-Regex $contractHtml 'button[^>]*>\s*Details\s*<' 'fixture button accessible name is missing'

$ratio = Get-ContrastRatio $contract.contrast.foreground $contract.contrast.background
if ($ratio -lt [double]$contract.contrast.minimum_ratio) {
    throw "fixture contrast token ratio $ratio is below $($contract.contrast.minimum_ratio)"
}

New-Item -ItemType Directory -Force -Path $Output | Out-Null
$fixture = Get-WebFixturePath $ModuleRoot 'test_web_assets.tg'
& $Runner run --features ui-debug @moduleArgs $fixture $Output
if ($LASTEXITCODE -ne 0) { throw "accessibility fixture failed ($LASTEXITCODE)" }
$server = Get-Content -Raw -LiteralPath (Join-Path $Output 'fixture.html')
$serverCss = Get-Content -Raw -LiteralPath (Join-Path $Output 'fixture.css')
$enhanced = Get-Content -Raw -LiteralPath (Join-Path $Output 'enhanced.html')
$enhancedJs = Get-Content -Raw -LiteralPath (Join-Path $Output 'enhanced.js')

if ($server -match '<script\b') { throw 'server fallback contains JavaScript' }
foreach ($required in @(
    'class="tigr-skip-link"',
    'href="#main"',
    'id="main"',
    'for="asset-name"',
    'id="asset-name"',
    'role="tablist"',
    'role="tab"',
    'aria-selected="true"',
    'aria-selected="false"',
    'aria-controls="asset-tabs-panel-0"',
    'role="tabpanel"',
    'aria-live="polite"',
    '<table'
)) {
    Assert-Contains $server $required "server accessibility contract missing: $required"
}
Assert-Regex $server '<label[^>]*for="asset-name"[^>]*>\s*Name\s*<' 'server input accessible name is missing'
foreach ($required in @('role="listbox"', 'role="option"', 'data-tigr-index=', 'data-tigr-id=')) {
    Assert-Contains $enhanced $required "enhanced accessibility contract missing: $required"
}

Assert-Contains $serverCss 'color:#fff' 'generated contrast foreground token is missing'
Assert-Contains $serverCss 'background:#4f6bff' 'generated contrast background token is missing'
Assert-Contains $serverCss 'color:#172033' 'generated normal-text foreground token is missing'
Assert-Contains $serverCss 'background:#ffffff' 'generated normal-text background token is missing'
$generatedTextRatio = Get-ContrastRatio '#172033' '#ffffff'
$generatedBoundaryRatio = Get-ContrastRatio '#fff' '#4f6bff'
if ($generatedTextRatio -lt 4.5) { throw "generated normal-text contrast ratio $generatedTextRatio is below WCAG AA 4.5" }
if ($generatedBoundaryRatio -lt 3.0) { throw "generated UI boundary contrast ratio $generatedBoundaryRatio is below WCAG 3.0" }
Assert-Contains $enhancedJs 'prefers-reduced-motion: reduce' 'enhanced runtime has no reduced-motion guard'

"web accessibility contract smoke: names, state references, dialog focus metadata, WCAG contrast (text >= 4.5; boundary >= 3.0; ratios $generatedTextRatio/$generatedBoundaryRatio), and reduced-motion checks passed"
