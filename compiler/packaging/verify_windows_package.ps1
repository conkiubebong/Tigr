param(
    [Parameter(Mandatory = $true)][string]$PackageDir,
    [Parameter(Mandatory = $true)][string]$Version,
    [Parameter(Mandatory = $true)][string]$SourceCommit,
    [Parameter(Mandatory = $true)][string]$SourceRepo
)

$ErrorActionPreference = 'Stop'
$binary = Join-Path $PackageDir 'daomai.exe'
& "$PSScriptRoot/verify_version_provenance.ps1" -Binary $binary -Version $Version -SourceCommit $SourceCommit

$runtime = Get-Item -LiteralPath (Join-Path $PackageDir 'runtime') -Force
if (-not $runtime.PSIsContainer -or ($runtime.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw "Expected a packaged runtime directory at $($runtime.FullName)"
}
$files = @(Get-ChildItem -LiteralPath $runtime.FullName -Force)

Add-Type -AssemblyName System.IO.Compression.FileSystem
$archivePath = [IO.Path]::GetTempFileName()
try {
    git -c core.autocrlf=false -C $SourceRepo archive --format=zip "--output=$archivePath" $SourceCommit compiler/runtime
    if ($LASTEXITCODE -ne 0) { throw "Could not export the runtime from $SourceCommit" }
    $archive = [IO.Compression.ZipFile]::OpenRead($archivePath)
    try {
        $expected = @($archive.Entries | Where-Object FullName -CMatch '^compiler/runtime/[^/]+\.tg$')
        if ($expected.Count -eq 0 -or $files.Count -ne $expected.Count) {
            throw "Packaged runtime file count differs from source in $($runtime.FullName)"
        }
        foreach ($entry in $expected) {
            $file = $files | Where-Object Name -CEQ $entry.Name
            if (-not $file -or $file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                throw "Expected packaged runtime file runtime/$($entry.Name) in $PackageDir"
            }
            $stream = $entry.Open()
            try {
                $expectedHash = (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash
            } finally {
                $stream.Dispose()
            }
            if ((Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash -cne $expectedHash) {
                throw "Packaged runtime differs: runtime/$($entry.Name) in $PackageDir"
            }
        }
    } finally {
        $archive.Dispose()
    }
} finally {
    Remove-Item -LiteralPath $archivePath -Force
}
Write-Output "WINDOWS-PACKAGE-OK version=$Version commit=$SourceCommit runtime_files=$($expected.Count) package=$PackageDir"
