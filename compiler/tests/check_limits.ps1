# compiler/tests/check_limits.ps1
#
# Regression checks of the compiler's and runtime's size limits and hardening.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File check_limits.ps1 -Compiler <daomai.exe> [-Only <name>[,<name>]]
#
# Last line: SUMMARY checks=N fail=N.  Exit code: the number of failures.
param(
    [Parameter(Mandatory = $true)][string]$Compiler,
    [string[]]$Only = @()
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot "check_common.ps1")
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
$Only = @($Only | ForEach-Object { $_ -split "," } | Where-Object { $_ -ne "" })
$work = Join-Path ([IO.Path]::GetTempPath()) ("tigr-limits-" + [guid]::NewGuid().ToString("N").Substring(0, 8))
New-Item -ItemType Directory -Force $work | Out-Null
$script:checks = 0
$script:failed = 0

function Assert-That([string]$label, [bool]$ok, [string]$detail) {
    $script:checks++
    if (-not $ok) { $script:failed++; Write-Host "FAIL $label : $(Short $detail)" }
}

function Write-Program([string]$name, [string]$text) {
    [IO.File]::WriteAllText((Join-Path $work "$name.tg"), $text.Replace("`r`n", "`n"))
}

function Invoke-Daomai([string[]]$arguments, [string]$stem, [int]$timeout = 120) {
    return Invoke-Captured $Compiler $arguments (Join-Path $work $stem) $work $timeout
}

function Test-Wanted([string]$name) { return ($Only.Count -eq 0 -or $Only -contains $name) }

# A class with more reference fields than one mask word, plain and inherited:
# every field is released (live=0), natively and interpreted.
function Test-WideFields {
    $sb = New-Object Text.StringBuilder
    foreach ($shape in @(@{ n = "A"; str = 63; int = 0 }, @{ n = "B"; str = 70; int = 63 }, @{ n = "C"; str = 130; int = 0 })) {
        [void]$sb.Append("class $($shape.n):`n")
        for ($i = 0; $i -lt $shape.int; $i++) { [void]$sb.Append("    i$i`: int`n") }
        for ($i = 0; $i -lt $shape.str; $i++) { [void]$sb.Append("    s$i`: str`n") }
        [void]$sb.Append("    def __init__(self, k: int) -> None:`n")
        for ($i = 0; $i -lt $shape.int; $i++) { [void]$sb.Append("        self.i$i = k`n") }
        for ($i = 0; $i -lt $shape.str; $i++) { [void]$sb.Append("        self.s$i = `"v`" + str(k + $i)`n") }
        [void]$sb.Append("`n")
    }
    [void]$sb.Append("class D(C):`n    t: str`n    def __init__(self, k: int) -> None:`n        super().__init__(k)`n        self.t = `"d`" + str(k)`n`n")
    [void]$sb.Append("def one(k: int) -> int:`n    a: A = A(k)`n    b: B = B(k)`n    d: D = D(k)`n    return len(a.s62) + len(b.s69) + len(d.s129) + len(d.t)`n`n")
    [void]$sb.Append("total: int = 0`nfor k in range(200):`n    total += one(k)`nprint(total)`n")
    Write-Program "wide" $sb.ToString()
    $want = 0
    for ($k = 0; $k -lt 200; $k++) { $want += 4 + "$($k + 62)".Length + "$($k + 69)".Length + "$($k + 129)".Length + "$k".Length }
    foreach ($backend in @("debug", "release")) {
        $b = Invoke-Daomai @("build", "wide.tg", "--$backend", "--mem-stats", "--mem-debug", "--no-cache", "-o", "wide-$backend.exe") "wide-build"
        Assert-That "wide fields build $backend" ($b.Code -eq 0) ($b.Text + $b.Err)
        if ($b.Code -ne 0) { continue }
        $r = Invoke-Captured (Join-Path $work "wide-$backend.exe") @() (Join-Path $work "wide-run") $work 60
        Assert-That "wide fields output $backend" ($r.Code -eq 0 -and $r.Text.Trim() -eq "$want") "exit $($r.Code) '$($r.Text)' wanted $want $($r.Err)"
        Assert-That "wide fields released $backend" ($r.Err -match 'mem: alloc=\d+ free=\d+ live=0\b') $r.Err
    }
    $r = Invoke-Daomai @("run", "--interpret", "--no-cache", "wide.tg") "wide-interp" 600
    Assert-That "wide fields interpreted" ($r.Code -eq 0 -and $r.Text.Trim() -eq "$want") "exit $($r.Code) '$($r.Text)' wanted $want $($r.Err)"
}

try {
    Push-Location $work
    if (Test-Wanted "wide") { Test-WideFields }
}
finally {
    Pop-Location
    Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host "SUMMARY checks=$($script:checks) fail=$($script:failed)"
exit $script:failed
