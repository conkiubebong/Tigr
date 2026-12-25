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
    # 63 list fields: the mask's sign bit and a full word of counted lists.
    [void]$sb.Append("class L:`n    def __init__(self, k: int) -> None:`n")
    for ($i = 0; $i -lt 63; $i++) { [void]$sb.Append("        self.f$i = [`"v`" + str(k)]`n") }
    [void]$sb.Append("`n")
    [void]$sb.Append("def one(k: int) -> int:`n    a: A = A(k)`n    b: B = B(k)`n    d: D = D(k)`n    l: L = L(k)`n    return len(a.s62) + len(b.s69) + len(d.s129) + len(d.t) + len(l.f62)`n`n")
    [void]$sb.Append("total: int = 0`nfor k in range(200):`n    total += one(k)`nprint(total)`n")
    Write-Program "wide" $sb.ToString()
    $want = 0
    for ($k = 0; $k -lt 200; $k++) { $want += 5 + "$($k + 62)".Length + "$($k + 69)".Length + "$($k + 129)".Length + "$k".Length }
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

# Keys built to share one probe chain under an unseeded hash stay as fast as ordinary
# keys, and iteration stays in insertion order, module-level dicts included.
function Test-HashSeed {
    Write-Program "flooddict" @'
TABLE: dict[str, int] = {"a": 1, "b": 2, "c": 3, "d": 4, "e": 5, "f": 6, "g": 7, "h": 8, "i": 9, "j": 10}
'@
    Write-Program "flood" @'
import time
from flooddict import TABLE

def unxs(x: int) -> int:
    return x ^ (x >> 16)

def unmix(h: int) -> int:
    x: int = unxs(h)
    x = (x * 295559667) & 4294967295
    x = unxs(x)
    x = (x * 295559667) & 4294967295
    return unxs(x)

def fill(keys: list[int]) -> float:
    d: dict[int, int] = {}
    t: float = time.monotonic()
    for k in keys:
        d[k] = 1
    return time.monotonic() - t

def main() -> None:
    good: list[int] = []
    bad: list[int] = []
    for i in range(32000):
        good.append(i)
        bad.append(unmix(i * 131072))
    print(fill(bad) < 20.0 * fill(good) + 0.2)
    d: dict[str, int] = {}
    for i in range(40):
        d["k" + str(i)] = i
    del d["k3"]
    order: str = ""
    for k in d:
        order = order + k + " "
    print(order[0:14], d["k39"], TABLE["j"])

main()
'@
    $want = "True`nk0 k1 k2 k4 k5 39 10"
    foreach ($mode in @("--native", "--interpret")) {
        $r = Invoke-Daomai @("run", $mode, "--no-cache", "flood.tg") "flood"
        Assert-That "hash seed $mode" ($r.Code -eq 0 -and $r.Text.Replace("`r", "").Trim() -eq $want) "exit $($r.Code) '$($r.Text)' $($r.Err)"
    }
    $b = Invoke-Daomai @("build", "flood.tg", "--mem-stats", "--mem-debug", "--no-cache", "-o", "flood.exe") "flood-build"
    $r = Invoke-Captured (Join-Path $work "flood.exe") @() (Join-Path $work "flood-run") $work 60
    Assert-That "hash seed released" ($b.Code -eq 0 -and $r.Code -eq 0 -and $r.Err -match 'live=0\b') "$($b.Err) $($r.Err)"
}

# A __tgcache__ entry that was not made with this user's secret is never run: the
# image of another program is put under a resealed entry (compiler cache.key).
function Test-PlantedCache {
    Write-Program "benign" "print(`"benign`")`n"
    Write-Program "other" "print(`"planted`")`n"
    foreach ($n in @("benign", "other")) { $r = Invoke-Daomai @("run", "--native", "$n.tg") "plant-$n" }
    $cache = Join-Path $work "__tgcache__"
    $mir = @(Get-ChildItem $cache -Filter "benign.tg.memrun-*.mir")
    $key = Join-Path (Split-Path $Compiler -Parent) "cache.key"
    Assert-That "planted cache setup" ($mir.Count -eq 1 -and (Test-Path $key)) "no entry or no cache.key"
    if ($mir.Count -ne 1) { return }
    $mir = $mir[0].FullName
    $img = $mir -replace '\.mir$', '.img'
    $planted = [IO.File]::ReadAllBytes(@(Get-ChildItem $cache -Filter "other.tg.memrun-*.img")[0].FullName)
    $utf = New-Object Text.UTF8Encoding($false)
    $lines = [IO.File]::ReadAllText($mir, $utf).Split("`n")
    $sha = [Security.Cryptography.SHA256]::Create()
    $lines[$lines.Count - 2] = ($sha.ComputeHash($planted) | ForEach-Object { $_.ToString("x2") }) -join ""
    $signed = (@($lines[0], $lines[1]) -join "`n") + "`n" + (($lines[3..($lines.Count - 1)]) -join "`n")
    # The control run uses the real secret: it proves the planted entry is otherwise well formed.
    foreach ($case in @(@{ secret = "0" * 64; want = "benign" }, @{ secret = [IO.File]::ReadAllText($key); want = "planted" })) {
        $hmac = New-Object Security.Cryptography.HMACSHA256
        $hmac.Key = $utf.GetBytes($case.secret)
        $lines[2] = ($hmac.ComputeHash($utf.GetBytes($signed)) | ForEach-Object { $_.ToString("x2") }) -join ""
        [IO.File]::WriteAllBytes($img, $planted)
        [IO.File]::WriteAllText($mir, ($lines -join "`n"), $utf)
        $r = Invoke-Daomai @("run", "--native", "benign.tg") "plant-run"
        Assert-That "planted cache ($($case.want))" ($r.Code -eq 0 -and $r.Text.Trim() -eq $case.want) "exit $($r.Code) '$($r.Text)' $($r.Err)"
    }
}

# An operator chain at the limit compiles; a longer one is a diagnostic, not a
# stack overflow of the compiler.
function Test-LongChain {
    foreach ($case in @(@{ n = "sum"; head = "x: int = "; term = "1"; op = " + "; want = "16001" },
                        @{ n = "all"; head = "x: bool = "; term = "True"; op = " and "; want = "True" })) {
        Write-Program $case.n ($case.head + ((@($case.term) * 16001) -join $case.op) + "`nprint(x)`n")
        $r = Invoke-Daomai @("run", "--native", "--no-cache", "$($case.n).tg") "chain"
        Assert-That "chain at limit ($($case.n))" ($r.Code -eq 0 -and $r.Text.Trim() -eq $case.want) "exit $($r.Code) '$($r.Text)' $($r.Err)"
        Write-Program $case.n ($case.head + ((@($case.term) * 20000) -join $case.op) + "`nprint(x)`n")
        foreach ($mode in @("--native", "--interpret")) {
            $r = Invoke-Daomai @("run", $mode, "--no-cache", "$($case.n).tg") "chain"
            Assert-That "chain too long ($($case.n) $mode)" ($r.Code -eq 1 -and ($r.Text + $r.Err) -match 'expression too long') "exit $($r.Code) '$($r.Text)' $($r.Err)"
        }
    }
}

# A bare DLL name is not taken from a current directory that does not hold the
# program being run.
function Test-DllSearch {
    New-Item -ItemType Directory -Force (Join-Path $work "dllapp"), (Join-Path $work "downloads") | Out-Null
    $system = Join-Path $env:SystemRoot "System32\version.dll"
    Copy-Item $system (Join-Path $work "downloads\planted_probe.dll")
    Write-Program "dllapp\load" "@extern(`"C`", dll=`"planted_probe.dll`", name=`"GetFileVersionInfoSizeA`")`ndef probe(name: int, handle: int) -> u32:`n    pass`n`nprobe(0, 0)`nprint(`"loaded`")`n"
    foreach ($mode in @("--native", "--interpret")) {
        $r = Invoke-Captured $Compiler @("run", $mode, "--no-cache", "..\dllapp\load.tg") (Join-Path $work "dll-run") (Join-Path $work "downloads") 120
        Assert-That "planted dll in the current directory $mode" ($r.Code -ne 0 -and $r.Text -notmatch "loaded") "exit $($r.Code) '$($r.Text)' $($r.Err)"
    }
    Copy-Item $system (Join-Path $work "dllapp\planted_probe.dll")
    foreach ($mode in @("--native", "--interpret")) {
        $r = Invoke-Captured $Compiler @("run", $mode, "--no-cache", "load.tg") (Join-Path $work "dll-run") (Join-Path $work "dllapp") 120
        Assert-That "the program's own dll $mode" ($r.Code -eq 0 -and $r.Text.Trim() -eq "loaded") "exit $($r.Code) '$($r.Text)' $($r.Err)"
    }
}

# A repeat no memory holds is reported, an empty one returns at once, and removing
# from a dict or set while looping over it stops instead of skipping entries.
function Test-Runtime {
    $changed = "changed size during iteration"
    $cases = @(
        @{ n = "strrepeat"; body = "n: int = 4611686018427387905`nprint(len(`"abcd`" * n))`n"; code = 71, 70; text = "out of memory" },
        @{ n = "listrepeat"; body = "n: int = 2305843009213693953`nprint(len([1, 2, 3, 4, 5, 6, 7, 8] * n))`n"; code = 71, 70; text = "out of memory" },
        @{ n = "emptyrepeat"; body = "xs: list[int] = []`nprint(len(xs * 4611686018427387904), len(`"`" * 4611686018427387904), `"ab`" * 3)`n"; code = , 0; text = "^0 0 ababab" },
        @{ n = "dictdel"; body = "d: dict[str, int] = {str(i): i for i in range(10)}`nfor k in d:`n    del d[k]`nprint(len(d))`n"; code = , 70; text = $changed },
        @{ n = "setdel"; body = "s: set[int] = {i for i in range(20)}`nfor x in s:`n    s.discard(x)`nprint(len(s))`n"; code = , 70; text = $changed },
        @{ n = "delbefore"; body = "d: dict[int, int] = {i: i for i in range(10)}`ndel d[3]`ntotal: int = 0`nfor k in d:`n    total += k`nfor k in d:`n    if k == 5:`n        del d[k]`n        break`nprint(total, len(d))`n"; code = , 0; text = "^42 8" })
    foreach ($case in $cases) {
        Write-Program $case.n $case.body
        foreach ($mode in @("--native", "--interpret")) {
            $r = Invoke-Daomai @("run", $mode, "--no-cache", "$($case.n).tg") "rt" 60
            Assert-That "$($case.n) $mode" ($case.code -contains $r.Code -and ($r.Text + " " + $r.Err) -match $case.text) "exit $($r.Code) '$($r.Text)' $($r.Err)"
        }
    }
}

# docs/ffi.md "What may be a callback": a float parameter or result is rejected.
function Test-FloatCallback {
    foreach ($case in @(@{ n = "cbparam"; sig = "x: float) -> i32"; body = "i32(0)" },
                        @{ n = "cbresult"; sig = "x: int) -> float"; body = "1.5" })) {
        Write-Program $case.n "@callback(`"C`")`ndef f($($case.sig):`n    return $($case.body)`n`nprint(callback_address(f) != 0)`n"
        $r = Invoke-Daomai @("run", "--native", "--no-cache", "$($case.n).tg") "cb"
        Assert-That "float callback rejected ($($case.n))" ($r.Code -eq 1 -and ($r.Text + $r.Err) -match 'E0394') "exit $($r.Code) '$($r.Text)' $($r.Err)"
    }
}

try {
    Push-Location $work
    if (Test-Wanted "callback") { Test-FloatCallback }
    if (Test-Wanted "runtime") { Test-Runtime }
    if (Test-Wanted "dll") { Test-DllSearch }
    if (Test-Wanted "chain") { Test-LongChain }
    if (Test-Wanted "cache") { Test-PlantedCache }
    if (Test-Wanted "wide") { Test-WideFields }
    if (Test-Wanted "hash") { Test-HashSeed }
}
finally {
    Pop-Location
    Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host "SUMMARY checks=$($script:checks) fail=$($script:failed)"
exit $script:failed
