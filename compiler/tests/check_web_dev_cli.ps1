$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$cli = Join-Path $repo 'out\daomai-web-current.exe'
if (-not (Test-Path -LiteralPath $cli)) { throw "current CLI not found: $cli" }
$site = Join-Path $repo 'out\web-dev-gate\site'
$port = 18786
$proc = $null
try {
  $proc = Start-Process -FilePath $cli -ArgumentList @('web-dev', $site, $port, '--no-reload') -PassThru -WindowStyle Hidden
  $ready = $false
  for ($i = 0; $i -lt 50; $i++) {
    Start-Sleep -Milliseconds 100
    try { $reply = Invoke-WebRequest -UseBasicParsing -Uri "http://127.0.0.1:$port/__tigr_dev/diagnostics.json" -TimeoutSec 1; $ready = $true; break } catch {}
  }
  if (-not $ready) { throw 'CLI web-dev did not start' }
  $diag = $reply.Content | ConvertFrom-Json
  if ($diag.schema -ne 'tigr-web-dev/1' -or $diag.reload -ne $false) { throw 'CLI diagnostics contract failed' }
  Write-Host 'CLI web-dev smoke passed'
}
finally {
  if ($null -ne $proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
}
