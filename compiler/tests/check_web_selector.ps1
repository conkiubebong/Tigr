param(
    [Parameter(Mandatory)][string]$Compiler,
    [Parameter(Mandatory)][string]$Output
)
$ErrorActionPreference = 'Stop'
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
$root = New-Item -ItemType Directory -Path $Output
$source = Join-Path $root.FullName 'main.tg'
@'
#if feature("web")
print("web")
#else
print("native")
#endif
'@ | Set-Content -LiteralPath $source -Encoding ascii

$server = Join-Path $root.FullName 'server.exe'
$serverRepeat = Join-Path $root.FullName 'server-repeat.exe'
$enhanced = Join-Path $root.FullName 'enhanced.exe'
$enhancedRepeat = Join-Path $root.FullName 'enhanced-repeat.exe'
$wasm = Join-Path $root.FullName 'web.wasm'
$wasmRepeat = Join-Path $root.FullName 'web-repeat.wasm'

& $Compiler build $source --web --no-cache -o $server
if ($LASTEXITCODE -ne 0) { throw "--web server build failed ($LASTEXITCODE)" }
if ((& $server) -ne 'web') { throw 'server web feature was not enabled' }
& $Compiler build $source --web --no-cache -o $serverRepeat
if ($LASTEXITCODE -ne 0 -or (Get-FileHash $server).Hash -ne (Get-FileHash $serverRepeat).Hash) { throw '--web server build is not reproducible' }

& $Compiler build $source --web=enhanced --no-cache -o $enhanced
if ($LASTEXITCODE -ne 0) { throw "--web=enhanced build failed ($LASTEXITCODE)" }
if ((& $enhanced) -ne 'web') { throw 'enhanced web feature was not enabled' }
& $Compiler build $source --web=enhanced --no-cache -o $enhancedRepeat
if ($LASTEXITCODE -ne 0 -or (Get-FileHash $enhanced).Hash -ne (Get-FileHash $enhancedRepeat).Hash) { throw '--web=enhanced build is not reproducible' }

$runOutput = & $Compiler run $source --web
if ($LASTEXITCODE -ne 0 -or $runOutput -notcontains 'web') { throw "run --web selector failed: $runOutput" }

& $Compiler build $source --web=wasm --no-cache -o $wasm
if ($LASTEXITCODE -ne 0) { throw "--web=wasm build failed ($LASTEXITCODE)" }
$wasmOutput = & node (Join-Path $PSScriptRoot '..\wasm\host\run_node.mjs') $wasm
if ($wasmOutput -notcontains 'web') { throw "wasm web output mismatch: $wasmOutput" }
& $Compiler build $source --web=wasm --no-cache -o $wasmRepeat
if ($LASTEXITCODE -ne 0 -or (Get-FileHash $wasm).Hash -ne (Get-FileHash $wasmRepeat).Hash) { throw '--web=wasm build is not reproducible' }

& $Compiler build $source --web=invalid --no-cache -o (Join-Path $root.FullName 'invalid.exe') 2>$null
if ($LASTEXITCODE -ne 2) { throw "invalid --web mode was not rejected ($LASTEXITCODE)" }

"web selector: server, enhanced and wasm modes pass; invalid mode rejected"
exit 0
