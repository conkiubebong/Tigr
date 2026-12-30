# Check runtime precedence for a compiler below an unrelated checkout.
# Run with a native compiler on Windows or Linux. Pass -PackagedCompiler to
# also check an intact release package with an explicit stale search root.
param(
    [Parameter(Mandatory = $true)][string]$Compiler,
    [string]$PackagedCompiler
)

$ErrorActionPreference = 'Stop'
$compilerDir = Split-Path $PSScriptRoot -Parent
$runtime = Join-Path $compilerDir 'runtime'
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
if ($PackagedCompiler) {
    $PackagedCompiler = (Resolve-Path -LiteralPath $PackagedCompiler).Path
}
$command = if ($IsLinux) { 'daomai' } else { 'daomai.exe' }
$suffix = if ($IsLinux) { '' } else { '.exe' }
$temp = (Get-Item -LiteralPath ([IO.Path]::GetTempPath())).FullName
$work = Join-Path $temp ('tigr-rtprec-' + [Guid]::NewGuid().ToString('N'))
$outer = Join-Path $work 'outer'
$decoy = Join-Path $outer 'compiler/runtime'
$bin = Join-Path $outer 'scratch/bin'
$project = Join-Path $work 'project'
$bare = Join-Path $bin $command
New-Item -ItemType Directory -Force $decoy, $bin, $project | Out-Null

function Invoke-PrecedenceCase {
    param(
        [string]$Driver, [string]$Fixture, [string]$CaseName,
        [string]$Expected, [string[]]$Options
    )
    $out = Join-Path $project "$CaseName$suffix"
    $statsFile = Join-Path $project "$CaseName.stats"
    $messages = & $Driver build $Fixture --no-cache --mem-stats -o $out @Options
    if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $out -PathType Leaf)) {
        throw "$CaseName build failed: $($messages -join '|')"
    }
    # Windows PowerShell can report a redirected native stderr line as an error record.
    $ErrorActionPreference = 'Continue'
    $got = (& $out 2> $statsFile) -join '|'
    if ($LASTEXITCODE -ne 0 -or $got -cne $Expected) {
        throw "$CaseName printed '$got', expected '$Expected'"
    }
    $stats = Get-Content -LiteralPath $statsFile |
        Select-String 'mem: alloc=(\d+) free=\1 live=0(?:\s|$)'
    if (!$stats) {
        throw "$CaseName did not balance native allocations"
    }
    Write-Host "PASS $CaseName $stats"
    (Get-FileHash -LiteralPath $out -Algorithm SHA256).Hash
}

$failures = 0
try {
    Copy-Item -LiteralPath $Compiler -Destination $bare
    if ($IsLinux) {
        & chmod +x -- $bare
        if ($LASTEXITCODE -ne 0) { throw 'Could not make the compiler copy executable' }
    }

    # Preserve the original rejection trap and deterministic-build check.
    foreach ($name in 'str', 'collections', 'repr') {
        [IO.File]::WriteAllText((Join-Path $decoy "$name.tg"), "# rt-contract: 1`ndef broken(:`n")
    }
    $main = Join-Path $project 'main.tg'
    $source = @'
def main() -> None:
    d: dict[str, int] = {"a": 1}
    print(str(d))
    print(" x ".strip() + str(d["a"]))

main()
'@
    [IO.File]::WriteAllText($main, $source)
    Push-Location -LiteralPath $project
    try {
        $expected = "{'a': 1}|x1"
        $first = Invoke-PrecedenceCase $bare $main 'dictionary-1' $expected @('--path', $compilerDir)
        $second = Invoke-PrecedenceCase $bare $main 'dictionary-2' $expected @('--path', $compilerDir)
        if ($first -cne $second) { throw 'Two builds of the dictionary program differ' }
    } finally {
        Pop-Location
    }

    # An older str.tg owns the two methods now defined in str_class.tg. Keep
    # the same contract marker so the stale file is eligible during discovery.
    $oldMethods = @'

def rt_str_m_isalpha(s: str) -> bool:
    return False

def rt_str_m_isalnum(s: str) -> bool:
    return False
'@
    $str = [IO.File]::ReadAllText((Join-Path $runtime 'str.tg'))
    [IO.File]::WriteAllText((Join-Path $decoy 'str.tg'), $str + $oldMethods)
    foreach ($name in 'collections', 'repr') {
        Remove-Item -LiteralPath (Join-Path $decoy "$name.tg")
    }
    $unicode = Join-Path $project 'unicode.tg'
    $source = @"
def main() -> None:
    text: str = " $([char]0xc9)x "
    letters: str = text.strip()
    print(letters == "$([char]0xc9)x", letters.isalpha(), (letters + "7").isalnum())

main()
"@
    [IO.File]::WriteAllText($unicode, $source)

    Push-Location -LiteralPath $outer
    try {
        $flags = @('--strict', '--release')
        $expected = 'True True True'
        $null = Invoke-PrecedenceCase $bare $unicode 'unicode-explicit-root' $expected ($flags + @('--path', $compilerDir))

        Copy-Item -LiteralPath $runtime -Destination (Join-Path $bin 'runtime') -Recurse
        $null = Invoke-PrecedenceCase $bare $unicode 'unicode-adjacent-runtime' $expected $flags

        if ($PackagedCompiler) {
            $packageRuntime = Join-Path (Split-Path $PackagedCompiler -Parent) 'runtime'
            foreach ($name in 'str.tg', 'str_class.tg', 'str_class_data.tg') {
                if (!(Test-Path -LiteralPath (Join-Path $packageRuntime $name) -PathType Leaf)) {
                    throw "Packaged compiler is missing runtime/$name"
                }
            }
            $null = Invoke-PrecedenceCase $PackagedCompiler $unicode 'unicode-packaged-runtime' $expected ($flags + @('--path', $outer))
        }
    } finally {
        Pop-Location
    }
} catch {
    Write-Host "FAIL $_"
    $failures++
} finally {
    $resolvedWork = (Resolve-Path -LiteralPath $work).Path
    if ((Split-Path $resolvedWork -Parent).TrimEnd('/', '\') -cne $temp.TrimEnd('/', '\')) {
        throw "Unexpected test directory $resolvedWork"
    }
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        try {
            Remove-Item -LiteralPath $resolvedWork -Recurse -Force
            break
        } catch {
            if ($attempt -eq 3) { throw }
            Start-Sleep -Milliseconds 100
        }
    }
}
Write-Host "SUMMARY: runtime-precedence failures=$failures"
if ($failures -gt 0) { exit 1 }
exit 0
