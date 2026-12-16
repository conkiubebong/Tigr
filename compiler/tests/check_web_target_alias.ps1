param(
    [Parameter(Mandatory)][string]$Compiler,
    [Parameter(Mandatory)][string]$Output
)
$ErrorActionPreference = 'Stop'
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
$root = New-Item -ItemType Directory -Path $Output
@'
print("web-target")
'@ | Set-Content -LiteralPath (Join-Path $root.FullName 'main.tg') -Encoding ascii
$wasm = Join-Path $root.FullName 'main.wasm'
& $Compiler build --web (Join-Path $root.FullName 'main.tg') -o $wasm --no-cache
if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $wasm)) {
    throw 'daomai build --web did not produce a wasm artifact'
}
Write-Output 'WEB TARGET ALIAS CHECK PASSED'
