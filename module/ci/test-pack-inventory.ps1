param([string]$PackScript = (Join-Path $PSScriptRoot 'pack-module.ps1'))
$ErrorActionPreference = 'Stop'
$work = Join-Path ([IO.Path]::GetTempPath()) ('tigr-pack-inventory-' + [guid]::NewGuid().ToString('N'))
$repo = Join-Path $work 'tigr_pack_fixture'
New-Item -ItemType Directory -Path $repo | Out-Null
foreach ($name in @('tigr_pack_fixture','tests','releases')) {
    New-Item -ItemType Directory -Path (Join-Path $repo $name) | Out-Null
}
$utf8 = New-Object Text.UTF8Encoding $false
$sources = [ordered]@{
    'README.md' = '# Inventory fixture'
    'LICENSE' = 'MIT'
    'MODULE_MAP.md' = 'fixture API'
    'tests/test.tg' = 'assert True'
    'tigr_pack_fixture/__init__.tg' = "def answer() -> int:`n    return 42`n"
    'update.json' = '{"name":"tigr_pack_fixture","imports":["tigr_pack_fixture"]}'
}
foreach ($entry in $sources.GetEnumerator()) {
    [IO.File]::WriteAllText((Join-Path $repo $entry.Key), $entry.Value, $utf8)
}
[IO.File]::WriteAllBytes((Join-Path $repo 'releases/previous.zip'), [byte[]]@(80,75,3,4,42))
git -c core.fsmonitor=false init --quiet $repo
git -C $repo config core.fsmonitor false
git -C $repo config core.autocrlf false
git -C $repo config user.name Fixture
git -C $repo config user.email fixture@example.invalid
git -C $repo -c commit.gpgsign=false add .
git -C $repo -c commit.gpgsign=false commit --quiet -m 'Package inventory fixture'
if ($LASTEXITCODE -ne 0) { throw 'fixture commit failed' }
$previousRepository = $env:GITHUB_REPOSITORY
try {
    $env:GITHUB_REPOSITORY = 'fixture/tigr_pack_fixture'
    & $PackScript -Repo $repo -Out (Join-Path $work 'package.zip')
    if ($LASTEXITCODE -ne 0) { throw 'package build failed' }
} finally {
    if ($null -eq $previousRepository) { Remove-Item Env:GITHUB_REPOSITORY -ErrorAction SilentlyContinue }
    else { $env:GITHUB_REPOSITORY = $previousRepository }
}
$zip = [IO.Compression.ZipFile]::OpenRead((Join-Path $work 'package.zip'))
try {
    $expected = @('LICENSE','README.md','tigr_pack_fixture/__init__.tg')
    if (@(Compare-Object $expected @($zip.Entries.FullName)).Count -ne 0) {
        throw 'package inventory includes build/test/release files or loses runtime entries'
    }
    foreach ($entry in $zip.Entries) {
        $stream = $entry.Open()
        $reader = New-Object IO.StreamReader $stream, $utf8
        try {
            if ($reader.ReadToEnd() -cne $sources[$entry.FullName]) { throw 'source content changed' }
        } finally { $reader.Dispose() }
    }
} finally { $zip.Dispose() }
Write-Output "PACK-INVENTORY-PASS artifacts=$work"
