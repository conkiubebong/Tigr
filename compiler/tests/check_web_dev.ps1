param(
  [string]$Runner = '',
  [string]$ModuleRoot = ''
)

$ErrorActionPreference = 'Stop'

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$seed = if ($Runner -ne '') { (Resolve-Path -LiteralPath $Runner).Path } else { Join-Path $env:LOCALAPPDATA 'Programs\Tigr\SelfHost\daomai.exe' }
if (-not (Test-Path -LiteralPath $seed)) { throw "DaoMai seed not found: $seed" }
$module = if ($ModuleRoot -ne '') { (Resolve-Path -LiteralPath $ModuleRoot).Path } else { Join-Path $repo 'modules\tigr_daomaiui' }

$out = Join-Path $repo 'out\web-dev-gate'
$site = Join-Path $out 'site'
New-Item -ItemType Directory -Force -Path $out, $site | Out-Null
$server = Join-Path $out 'web-dev.exe'
Set-Content -LiteralPath (Join-Path $site 'index.html') -Encoding UTF8 -Value '<!doctype html><html><body><main>dev</main></body></html>'
Set-Content -LiteralPath (Join-Path $site 'app.css') -Encoding UTF8 -Value 'main{color:#fff}'

& $seed build (Join-Path $module 'daomaiui\web\dev.tg') -o $server --path $module --path (Join-Path (Split-Path -Parent $module) 'tigr_net') --no-cache
if ($LASTEXITCODE -ne 0) { throw 'web dev server build failed' }

$port = 18785
$proc = $null
try {
  $proc = Start-Process -FilePath $server -ArgumentList @($site, $port) -PassThru -WindowStyle Hidden
  $base = "http://127.0.0.1:$port"
  $ready = $false
  for ($i = 0; $i -lt 50; $i++) {
    Start-Sleep -Milliseconds 100
    try { Invoke-WebRequest -UseBasicParsing -Uri "$base/__tigr_dev/version" -TimeoutSec 1 | Out-Null; $ready = $true; break } catch {}
  }
  if (-not $ready) { throw 'web dev server did not start' }

  $index = Invoke-WebRequest -UseBasicParsing -Uri "$base/" -TimeoutSec 5
  if ($index.StatusCode -ne 200 -or $index.Content -notmatch 'dev' -or $index.Content -notmatch '__tigr_dev/version') { throw 'index response or reload hook contract failed' }

  $css = Invoke-WebRequest -UseBasicParsing -Uri "$base/app.css" -TimeoutSec 5
  if ($css.StatusCode -ne 200 -or $css.Headers['Content-Type'] -notmatch 'text/css') { throw 'CSS response failed' }

  $diag = Invoke-WebRequest -UseBasicParsing -Uri "$base/__tigr_dev/diagnostics.json" -TimeoutSec 5 | ConvertFrom-Json
  if ($diag.schema -ne 'tigr-web-dev/1' -or $diag.mode -ne 'development' -or $diag.reload -ne $true -or [string]::IsNullOrEmpty($diag.version)) { throw 'diagnostics contract failed' }

  $missing = $null
  try { $missing = Invoke-WebRequest -UseBasicParsing -Uri "$base/missing.css" -TimeoutSec 5 -ErrorAction Stop } catch { if ($_.Exception.Response.StatusCode.value__ -ne 404) { throw } }
  if ($null -ne $missing) { throw 'missing file was not rejected' }

  $bad = $null
  try { $bad = Invoke-WebRequest -UseBasicParsing -Uri "$base/%2e%2e/%2e%2e/index.html" -TimeoutSec 5 -ErrorAction Stop } catch { if ($_.Exception.Response.StatusCode.value__ -notin @(400,404)) { throw } }
  if ($null -ne $bad) { throw 'traversal path was served' }

  Write-Host 'web dev server gate passed'
}
finally {
  if ($null -ne $proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
}
