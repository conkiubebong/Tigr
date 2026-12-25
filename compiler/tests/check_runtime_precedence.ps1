# compiler/tests/check_runtime_precedence.ps1
#
# A compiler that lies below an unrelated checkout must take the run-time its --path names,
# not that checkout's. A stage built in a scratch folder of one checkout once compiled another
# source tree against that checkout's older runtime, and the next stage trapped with
# KeyError: '5:int_to_str'. The same program built twice must also give the same image.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File check_runtime_precedence.ps1 -Compiler <daomai.exe>
# Exit code 0 / 1.
param([Parameter(Mandatory = $true)][string]$Compiler)
$ErrorActionPreference = 'Continue'
$compilerDir = Split-Path $PSScriptRoot -Parent
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
$work = Join-Path ([IO.Path]::GetTempPath()) ("tigr-rtprec-" + [Guid]::NewGuid().ToString("N"))
$decoy = Join-Path $work "outer\compiler\runtime"
$bin = Join-Path $work "outer\scratch\bin"
$project = Join-Path $work "project"
New-Item -ItemType Directory -Force $decoy, $bin, $project | Out-Null
$failures = 0
try {
    Copy-Item -LiteralPath $Compiler (Join-Path $bin "daomai.exe")
    # A whole run-time by its contract line, which no program can be built against.
    foreach ($name in "str", "collections", "repr") {
        [IO.File]::WriteAllText((Join-Path $decoy "$name.tg"), "# rt-contract: 1`ndef broken(:`n")
    }
    $source = "def main() -> None:`n    d: dict[str, int] = {`"a`": 1}`n    print(str(d))`n    print(`" x `".strip() + str(d[`"a`"]))`nmain()`n"
    [IO.File]::WriteAllText((Join-Path $project "main.tg"), $source)
    Push-Location $project
    $images = @()
    foreach ($round in 1, 2) {
        $out = Join-Path $project "p$round.exe"
        $said = & (Join-Path $bin "daomai.exe") build main.tg -o $out --path $compilerDir --no-cache
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path $out)) { Write-Host "FAIL build $round took the parent checkout's runtime: $said"; $failures++; break }
        $got = (& $out) -join "|"
        if ($got -ne "{'a': 1}|x1") { Write-Host "FAIL program printed '$got'"; $failures++ }
        $images += (Get-FileHash $out -Algorithm SHA256).Hash
    }
    if ($images.Count -eq 2 -and $images[0] -ne $images[1]) { Write-Host "FAIL two builds of one program differ"; $failures++ }
    Pop-Location
} finally {
    Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
}
Write-Host "SUMMARY: runtime-precedence failures=$failures"
if ($failures -gt 0) { exit 1 }
exit 0
