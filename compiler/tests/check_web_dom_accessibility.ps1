param(
    [Parameter(Mandatory)][string]$Compiler,
    [Parameter(Mandatory)][string]$Output,
    [string]$Node = "node"
)

$ErrorActionPreference = 'Stop'
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
$repo = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$root = New-Item -ItemType Directory -Force -Path $Output
$source = Join-Path $repo 'compiler/modules/daomaiui/test_dui_web_dom_tree.tg'
$wasm = Join-Path $root.FullName 'app.wasm'
$paths = @(
    '--path', (Join-Path $repo 'compiler'),
    '--path', (Join-Path $repo 'compiler/modules/daomaiui'),
    '--path', (Join-Path $repo 'compiler/wasm/lib')
)
& $Compiler build $source --web=wasm --features ui-debug @paths -o $wasm --no-cache
if ($LASTEXITCODE -ne 0) { throw "Web DOM accessibility fixture build failed ($LASTEXITCODE)" }

$check = Join-Path $repo 'compiler/tests/web_dom_tree_check.mjs'
& $Node $check $wasm
if ($LASTEXITCODE -ne 0) { throw "Web DOM accessibility regression failed ($LASTEXITCODE)" }

'web DOM accessibility gate passed: roles, disabled/hidden policy and custom-control tab stops'
