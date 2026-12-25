# compiler/tests/check_definite_assignment.ps1
#
# Definite assignment and missing return (typeck/flow.tg).
#   flow_valid.tg must build and run, natively and under --interpret, with the same output.
#   A read no path assigns, and a missing return, must be rejected with its code.
#   A read only some path leaves unassigned must warn, then run or stop with a message.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File check_definite_assignment.ps1 -Compiler <daomai.exe>
#
# Exit code: the number of failures.
param([Parameter(Mandatory = $true)][string]$Compiler)
$ErrorActionPreference = 'Stop'
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
$work = Join-Path ([IO.Path]::GetTempPath()) ("tigr-flow-" + [Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Force $work | Out-Null
$script:pass = 0
$script:fail = 0

function Invoke-Compiler([string[]]$Arguments) {
    $saved = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $text = @(& $Compiler @Arguments 2>&1 | ForEach-Object { "$_" }) -join "`n"
    $code = $LASTEXITCODE
    $ErrorActionPreference = $saved
    return @{ Text = $text; Code = $code }
}

function Add-Result([string]$name, [bool]$ok, [string]$detail) {
    if ($ok) { $script:pass++ } else { $script:fail++; Write-Host "FAIL $name : $detail" }
}

# ---- valid program ---------------------------------------------------------
$valid = Join-Path $PSScriptRoot "flow_valid.tg"
$expected = "3|caught|1 2|zero one many|105|2 4|7 1 2|a b 1 False|[0, 1, 4]|5|yes3|9|['n']"
$exe = Join-Path $work "valid.exe"
$built = Invoke-Compiler @("build", $valid, "--no-cache", "-o", $exe)
if ($built.Code -ne 0) {
    Add-Result "valid-build" $false $built.Text
} else {
    $out = @(& $exe) -join "|"
    Add-Result "valid-native" ($LASTEXITCODE -eq 0 -and $out -ceq $expected) "exit $LASTEXITCODE, output $out"
}
$run = Invoke-Compiler @("run", "--interpret", $valid)
Add-Result "valid-interpret" ($run.Code -eq 0 -and ($run.Text -replace "`n", "|") -ceq $expected) "exit $($run.Code), output $($run.Text)"

# ---- rejected programs -----------------------------------------------------
$cases = [ordered]@{
    after_del      = @("E0201", "def f():`n    x = 'a' + str(1)`n    del x`n    print(x)`nf()")
    no_path        = @("E0201", "def f():`n    print(y)`n    y = 3`nf()")
    local_shadow   = @("E0201", "x = 1`ndef f():`n    print(x)`n    x = 2`nf()")
    global_early   = @("E0202", "def f() -> int:`n    return len(G)`nprint(f())`nG = [1, 2, 3]")
    global_through = @("E0202", "def g() -> str:`n    return NAME`ndef f() -> str:`n    return g()`nprint(f())`nNAME = 'x'")
    return_int     = @("E0309", "def f(c: bool) -> int:`n    if c:`n        return 1`nprint(f(False))")
    return_str     = @("E0309", "def f() -> str:`n    pass`nprint(f())")
    return_list    = @("E0309", "def f(n: int) -> list[int]:`n    while n > 0:`n        return [n]`nprint(f(0))")
    return_bare    = @("E0309", "def f(c: bool) -> int:`n    if c:`n        return`n    return 1`nprint(f(True))")
    return_try     = @("E0309", "def f() -> int:`n    try:`n        return 1`n    except ValueError:`n        pass`nprint(f())")
    field_method   = @("E0352", "class N:`n    def __init__(self):`n        self.show()`n        self.s = 'a'`n    def show(self):`n        print(len(self.s))`nN()")
    field_read     = @("E0352", "class N:`n    def __init__(self):`n        print(len(self.s))`n        self.s = 'a'`nN()")
}
foreach ($name in $cases.Keys) {
    $code = $cases[$name][0]
    $source = Join-Path $work ($name + ".tg")
    [IO.File]::WriteAllText($source, $cases[$name][1] + "`n")
    $built = Invoke-Compiler @("build", $source, "--no-cache", "-o", (Join-Path $work ($name + ".exe")))
    Add-Result "$name-build" ($built.Code -ne 0 -and $built.Text.Contains("($code)")) "exit $($built.Code): $($built.Text)"
    $run = Invoke-Compiler @("run", "--interpret", $source)
    Add-Result "$name-interpret" ($run.Code -ne 0 -and $run.Text.Contains("($code)")) "exit $($run.Code): $($run.Text)"
}

# ---- warned programs -------------------------------------------------------
# Warning code, exit status, text the run must print, source.
$trap = "trap: UnboundLocalError"
$warned = [ordered]@{
    branch         = @("W0201", 70, $trap, "def f(c: bool):`n    if c:`n        s = 'hello'`n    print(len(s))`nf(False)")
    loop_variable  = @("W0201", 70, $trap, "def f(xs: list[str]):`n    for s in xs:`n        pass`n    print(len(s))`nf([])")
    empty_loop     = @("W0201", 0, "0", "def f():`n    for i in range(0):`n        x = 5`n    print(x)`nf()")
    while_break    = @("W0201", 0, "2", "n = 0`nwhile True:`n    n += 1`n    if n == 3:`n        break`n    seen = n`nprint(seen)")
    except_path    = @("W0201", 0, "0", "def f(c: bool):`n    try:`n        if c:`n            raise ValueError('z')`n        x = 5`n    except ValueError:`n        pass`n    print(x)`nf(True)")
    match_float    = @("W0201", 0, "0.0", "def f(n: int):`n    match n:`n        case 0:`n            r = 1.5`n    print(r)`nf(1)")
    correlated     = @("W0201", 0, "ab", "def f(c: bool):`n    if c:`n        s = 'ab'`n    if c:`n        print(s)`nf(True)")
    augmented      = @("W0201", 70, $trap, "def f(c: bool):`n    if c:`n        s = 'a'`n    s += 'b'`n    print(s)`nf(False)")
    captured       = @("W0201", 70, $trap, "def f(c: bool):`n    if c:`n        s = 'a'`n    def g() -> str:`n        return s`n    print(g())`nf(False)")
    maybe_global   = @("W0202", 70, $trap, "if len('') > 0:`n    G = 'x' + str(1)`ndef f() -> int:`n    return len(G)`nprint(f())")
    field_branch   = @("W0352", 70, $trap, "class N:`n    def __init__(self, c: bool):`n        if c:`n            self.v = 'x'`nprint(len(N(False).v))")
    field_loop     = @("W0352", 0, "269", "class M:`n    one: int`n    def __init__(self):`n        k = 0`n        while k < 540:`n            if k == 269:`n                self.one = k`n            k += 1`nprint(M().one)")
    field_later    = @("W0352", 0, "x1", "class N:`n    s: str`n    def __init__(self):`n        pass`nn = N()`nn.s = 'x' + str(1)`nprint(n.s)")
    field_none     = @("W0352", 0, "True", "class N:`n    s: str | None`n    def __init__(self):`n        pass`nprint(N().s is None)")
}
foreach ($name in $warned.Keys) {
    $code, $status, $text, $program = $warned[$name]
    $source = Join-Path $work ($name + ".tg")
    [IO.File]::WriteAllText($source, $program + "`n")
    foreach ($mode in "native", "release", "interpret") {
        if ($mode -eq "interpret") {
            $run = Invoke-Compiler @("run", "--interpret", $source)
            $ok = $run.Text.Contains("($code)")
        } else {
            $binary = Join-Path $work ($name + "_" + $mode + ".exe")
            $arguments = @("build", $source, "--no-cache", "-o", $binary)
            if ($mode -eq "release") { $arguments += "--release" }
            $built = Invoke-Compiler $arguments
            if ($built.Code -ne 0) { Add-Result "$name-$mode-build" $false $built.Text; continue }
            $ok = $built.Text.Contains("($code)")
            $saved = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            $out = @(& $binary 2>&1 | ForEach-Object { "$_" }) -join "`n"
            $run = @{ Text = $out; Code = $LASTEXITCODE }
            $ErrorActionPreference = $saved
        }
        Add-Result "$name-$mode" ($ok -and $run.Code -eq $status -and $run.Text.Contains($text)) "exit $($run.Code): $($run.Text)"
    }
}
Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
Write-Host "SUMMARY pass=$($script:pass) fail=$($script:fail)"
exit $script:fail
