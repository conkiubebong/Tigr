# compiler/tests/check_ownership.ps1  (ONO-0415)
#
# Acceptance check of the self-hosted ownership checker (compiler/ownership/).
#
# 1. `tigr run own_runner.tg` runs the production pipeline and checker modules.
#    Explicit front-end overrides retain the concatenated runner.
#    The runner checks every tests/own_test_*.tg and compares the result with
#    the header of the test file:
#        # expect: accept | reject <code@line>...     the verdict and the diagnostics (a set)
#        # drops: <function:kind@line:variable>...    the drop points, in order (accepted cases)
#        # temps: <n>                                 the number of hoisted temporaries
#    PASS = all of them are as written.
# 2. Cross-check with the Rust-hosted checker: `tigr check <test>` must give the same verdict and
#    the same code@line set. A test whose header has a `# rust:` line documents a difference
#    (with `# why:`); then the Rust-hosted result must be what that line says. Every difference
#    is printed (RUST-DIFF = documented, RUST-FAIL = not documented, counted as a failure).
# 3. Cross-check of the drop points: for every case both checkers accept, the `drop` statements
#    in `tigr dev hir <test>` and the drop points of the self-hosted checker must be the same
#    multiset of function:variable (hoisted temporaries and dropped expression values compared
#    by kind, not by name; only functions the program reaches, because the Rust-hosted compiler
#    lowers no others). A difference is a failure (DROP-FAIL), unless the header documents it
#    with `# rust-drops: <function:variable>...` (the Rust-hosted list) and `# why:`
#    (DROP-DIFF; ONO-0442).
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File check_ownership.ps1 [-Tigr <tigr.exe>]
#       [-Only <name>[,<name>]] [-FrontEnd <core.tg>] [-Git <git.exe>] [-NoRust] [-SelfCheck]
#
# -FrontEnd: an explicit front end to concatenate for a historical comparison.
#   Concatenation suits a single-file front end with a single-file checker only; ownership\checker.tg
#   now imports the other ownership modules. The default imports the working-tree pipeline. `-FrontEnd frozen` selects commit aa6d0f6.
# -NoRust: steps 2 and 3 are skipped.
# -SelfCheck: two more cases, the compiler's own sources - the modules of the front end, and those
#   with the checker and ownership compile stage - which must be accepted with the same drops as the Rust-hosted
#   checker inserts. This takes minutes (the interpreter indexes a string in linear time).
#
# 4. (ONO-0457, ADR-0023; only with -Compiler <tigrc.exe>, the native compiler of check_all L0) the
#    analysis as a classifier, with that compiler:
#    a. STRICT: `tigrc <case> --strict` must give exactly the diagnostics of the case's `# expect:`
#       line (the 189 expectations, kept alive by --strict);
#    b. CLASSES: without --strict every case builds (`-o`), and `--explain-shared` lists exactly the
#       shared values written in the case's `# shared:` line (a trailing comment line, so that adding
#       it moves no line; no such line = nothing shared). A value is written `<line>/<subject>/<code>`:
#       subject `name@function`, `temp=<Kind>@function` or `type=<T>`, code the E code of the reason
#       (`note` for a construct not analysed, `type` for a binding shared through its type);
#    c. PROGRAMS: for every win_test_*.tg, `--explain-shared` prints exactly win_shared_<name>.txt
#       (when it exists) or only `shared: 0 value(s) ...`;
#    d. SELF (ADR-0023 decision 8): compiling main.tg with --strict reports no error. (ONO-0504
#       follow-up: no longer requires 0 shared values - a class above the classifier's audited
#       field-count bound now legitimately shares, see the comment above SELF-FAIL below.)
#    e. RT (ONO-0468, step M4 of MEMORY.md): the programs of c also print `--rt-report`; together they
#       load every runtime/*.tg file, no finding is located in one, and the run-time functions with a manual
#       contract are exactly those of tests/rt_manual.txt. Line: `rt strict: findings=0, manual=N ...`.
#    -UpdateShared rewrites the `# shared:` lines and the win_shared_<name>.txt files from the compiler's
#    output (review the diff).
#
# Last lines: `RUST agree=<n> documented=<n> undocumented=<n>`, `DROPS same=<n> different=<n>`,
# (with -Compiler) `CLASSIFIER strict=<pass>/<n> classes=<pass>/<n> programs=<pass>/<n>`,
# `SELF-STRICT errors=<n> shared=<n> unique=<n>`, then `SUMMARY cases=<n> pass=<n> fail=<n>` (the cases of
# steps 1-3, and with -Compiler those of step 4). Exit code: the number of failures.
# Scratch output: repos\tigr\.scratch\ownership\check\ (git-ignored).

param(
    [string]$Tigr = "",
    [string[]]$Only = @(),
    [string]$FrontEnd = "",
    [string]$Git = "",
    [switch]$NoRust,
    [switch]$SelfCheck,
    [string]$Compiler = "",      # ONO-0457: step 4
    [switch]$UpdateShared,        # ONO-0457
    [int]$Workers = 0             # classifier workers; 0 = safe capped default
)

$ErrorActionPreference = 'Stop'
# --- ONO-0439: a test program that crashes must not reach Windows Error Reporting (inherited
# by every process this script starts; without it each crash leaves a WER report) ---
if (-not ('Ono0439.ErrMode' -as [type])) { Add-Type -Namespace Ono0439 -Name ErrMode -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetErrorMode(uint mode);' }
[void][Ono0439.ErrMode]::SetErrorMode(0x8003)  # FAILCRITICALERRORS | NOGPFAULTERRORBOX | NOOPENFILEERRORBOX
# --- end ONO-0439 ---
$Only = @($Only | ForEach-Object { $_ -split "," } | Where-Object { $_ -ne "" })
$testsDir = $PSScriptRoot
$selfHosting = Split-Path $testsDir -Parent
$repo = Split-Path $selfHosting -Parent
$control = Split-Path (Split-Path $repo -Parent) -Parent
if ($Tigr -eq "") { $Tigr = Join-Path $control ".scratch\bin-own\tigr.exe" }
# Without the Rust-hosted compiler, the installed daomai runs the checker (steps 1 and 4 only).
if (-not (Test-Path $Tigr) -and $NoRust) { $found = Get-Command daomai.exe -ErrorAction SilentlyContinue; if ($found) { $Tigr = $found.Source } }
if (-not (Test-Path $Tigr)) { Write-Host "check_ownership: tigr.exe not found: $Tigr"; exit 99 }
$scratch = Join-Path $repo ".scratch\ownership\check"
New-Item -ItemType Directory -Force $scratch | Out-Null
if (Test-Path "F:\tigr-target\tmp") { $env:TMP = "F:\tigr-target\tmp"; $env:TEMP = "F:\tigr-target\tmp" }
$utf8 = New-Object System.Text.UTF8Encoding($false)
$frozenCommit = "aa6d0f6"

# Use the production imports unless an explicit front end or the historical self-check needs concatenation.
$useImportedPipeline = $FrontEnd -eq ""
if ($FrontEnd -eq "") {
    # --- ONO-0442: the working-tree front end by default ---
    # The canonical pipeline implementation, not compiler/main.tg.
    $FrontEnd = Join-Path $selfHosting "pipeline\pipeline.tg"
} elseif ($FrontEnd -eq "frozen") {
    $FrontEnd = Join-Path $scratch "pipeline_v2_$frozenCommit.tg"
    if (-not (Test-Path $FrontEnd) -or (Get-Item $FrontEnd).Length -eq 0) {
        if ($Git -eq "") {
            $found = Get-Command git -ErrorAction SilentlyContinue
            if ($found) { $Git = $found.Source } else { $Git = "F:\Android_Build\PortableGit\bin\git.exe" }
        }
        if (-not (Test-Path $Git)) { Write-Host "check_ownership: git not found (give -Git or -FrontEnd)"; exit 99 }
        $spec = "${frozenCommit}:repos/tigr/compiler/pipeline/pipeline_v2.tg"
        $p = Start-Process -FilePath $Git -ArgumentList @("cat-file", "blob", $spec) -WorkingDirectory $control -NoNewWindow -PassThru -Wait -RedirectStandardOutput $FrontEnd -RedirectStandardError (Join-Path $scratch "git.err")
        if ($p.ExitCode -ne 0 -or (Get-Item $FrontEnd).Length -eq 0) {
            Remove-Item $FrontEnd -Force
            Write-Host "check_ownership: cannot read $spec from git (give -FrontEnd)"; exit 99
        }
    }
} elseif (-not (Test-Path $FrontEnd)) {
    Write-Host "check_ownership: front end not found: $FrontEnd"; exit 99
} else {
    $FrontEnd = (Resolve-Path $FrontEnd).Path
}

$tests = @(Get-ChildItem $testsDir -Filter "own_test_*.tg" | Sort-Object Name)
if ($Only.Count -gt 0) { $tests = @($tests | Where-Object { $Only -contains $_.BaseName -or $Only -contains ($_.BaseName -replace '^own_test_', '') }) }
if ($tests.Count -eq 0) { Write-Host "check_ownership: no test files"; exit 99 }
if ($SelfCheck) {
    # The compiler's own sources as two more cases (written to the scratch directory). The front
    # end checks every function of the modules a case imports.
    $selfFront = Join-Path $scratch "own_test_self_frontend.tg"
    [IO.File]::WriteAllText($selfFront, "# expect: accept`nfrom pipeline.pipeline import compile_front`n", $utf8)
    $selfChecker = Join-Path $scratch "own_test_self_checker.tg"
    [IO.File]::WriteAllText($selfChecker, "# expect: accept`nfrom pipeline.pipeline import compile_front`nfrom ownership.checker import OwnershipChecker`nfrom ownership.compile import own_compile`n", $utf8)
    $tests += @((Get-Item $selfFront), (Get-Item $selfChecker))
}

function Invoke-Tigr([string[]]$arguments) {
    # Runs tigr.exe; returns the exit code and stdout + stderr as text.
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Tigr; $psi.Arguments = ($arguments -join " ")
    $psi.RedirectStandardError = $true; $psi.RedirectStandardOutput = $true; $psi.UseShellExecute = $false
    $psi.WorkingDirectory = $scratch
    $p = [System.Diagnostics.Process]::Start($psi)
    $errTask = $p.StandardError.ReadToEndAsync()
    $out = $p.StandardOutput.ReadToEnd(); $p.WaitForExit()
    return @{ Code = $p.ExitCode; Out = $out; Err = $errTask.Result }
}

function Quote-Arg([string]$s) { return '"' + $s + '"' }

function Get-RustVerdict([string]$path) {
    # `accept`, or `reject <code@line>...` (sorted, each once) from `tigr check`.
    $r = Invoke-Tigr @("check", (Quote-Arg $path))
    $codes = @(); $all = ($r.Err + "`n" + $r.Out) -split "`n"
    for ($i = 0; $i -lt $all.Count; $i++) {
        if ($all[$i] -match '^error\[(E\d+)\]') {
            $code = $Matches[1]; $line = '?'
            if ($i + 1 -lt $all.Count -and $all[$i + 1] -match ':(\d+):\d+\s*$') { $line = $Matches[1] }
            $codes += "$code@$line"
        }
    }
    $codes = @($codes | Sort-Object -Unique)
    if ($codes.Count -eq 0) {
        if ($r.Code -ne 0) { return "error exit=$($r.Code)" }
        return 'accept'
    }
    return 'reject ' + ($codes -join ' ')
}

function Get-Header([string]$path, [string]$key, [switch]$Raw) {
    # The text after `# <key>:` in the leading comment lines of a test file, or $null.
    # Without -Raw it is a verdict: the first word, then the other words sorted, each once.
    foreach ($line in [IO.File]::ReadAllLines($path)) {
        if (-not $line.StartsWith("#")) { break }
        if ($line.StartsWith("# ${key}:")) {
            if ($Raw) { return $line.Substring($key.Length + 3).Trim() }
            $words = @($line.Substring($key.Length + 3) -split ' ' | Where-Object { $_ -ne '' })
            if ($words.Count -le 1) { return ($words -join ' ') }
            return $words[0] + ' ' + (@($words[1..($words.Count - 1)] | Sort-Object -Unique) -join ' ')
        }
    }
    return $null
}

function Get-DropKey([string]$function, [string]$variable) {
    # Hoisted temporaries and dropped expression values are compared by kind, not by name;
    # a method is `Class.method` here and `method` in the HIR dump.
    $function = $function -replace '^.*\.', ''
    if ($variable -match '^__own_t\d+$' -or $variable -match '^%hoist\.') { return "${function}:%temporary" }
    if ($variable -eq '' -or $variable -match '^%own\.') { return "${function}:%value" }
    return "${function}:$variable"
}

# --- ONO-0457: step 4, the classifier (see the header) ---
if ($Compiler -ne "") {
    if (-not (Test-Path $Compiler)) { Write-Host "check_ownership: compiler not found: $Compiler"; exit 99 }
    $Compiler = (Resolve-Path $Compiler).Path
}
$newRepos = Join-Path $control ".scratch\new-repos"
$parentScratchRepos = Join-Path (Split-Path $control -Parent) ".scratch\new-repos"
if (-not (Test-Path $newRepos) -and (Test-Path $parentScratchRepos)) { $newRepos = $parentScratchRepos }
# TDB-2: $selfHosting itself (NOT compiler/runtime) added so a win_test_*.tg program (tests/) can
# `from rt.tigr_db_btree import ...` (a dotted import, resolved as runtime/tigr_db_btree.tg below a
# search folder) across directories. compiler/runtime is deliberately not added directly: its
# generically named files (random.tg, json.tg, time.tg, crypto.tg, re.tg, str.tg, fs.tg,
# collections.tg, ...) would otherwise resolve as the matching *built-in* stdlib module for every
# program on this search path (loader/core.tg mod_resolve: a file found by mod_locate always wins
# over mod_is_reserved, even for a reserved name) -- a real regression caught and reverted here.
$compilerRoots = @($selfHosting, (Join-Path $repo "cli"), (Join-Path $selfHosting "pipeline"), (Join-Path $selfHosting "native"), (Join-Path $selfHosting "interp"), (Join-Path $selfHosting "wasm"), (Join-Path $repo "compiler\modules\tigr_pe"), (Join-Path $repo "compiler\modules\tigr_bytesutil"), (Join-Path $repo "compiler\modules\tigr_sha256"), (Join-Path $repo "compiler\modules\tigr_checksums"))
$peRepo = Join-Path $newRepos "tigr-pe"
$bytesRepo = Join-Path $newRepos "tigr-bytesutil"
$shaRepo = Join-Path $newRepos "tigr-sha256"
$checksumsRepo = Join-Path $newRepos "tigr-checksums"
if (-not (Test-Path $peRepo)) { $peRepo = Join-Path $repo "compiler\modules\tigr_pe" }
if (-not (Test-Path $bytesRepo)) { $bytesRepo = Join-Path $repo "compiler\modules\tigr_bytesutil" }
if (-not (Test-Path $shaRepo)) { $shaRepo = Join-Path $repo "compiler\modules\tigr_sha256" }
if (-not (Test-Path $checksumsRepo)) { $checksumsRepo = Join-Path $repo "compiler\modules\tigr_checksums" }
$libPaths = @($peRepo, $bytesRepo, $shaRepo, $checksumsRepo, $selfHosting)
$ownershipModuleRoots = @($compilerRoots + $libPaths | Select-Object -Unique)
# The ownership driver starts a second `tigr run` for the concatenated checker
# program. Pass the same module roots to that child; inheriting only the parent
# process' working directory is not enough for `from pipeline` / `from ownership`.
$env:TIGR_PATH = $ownershipModuleRoots -join ";"
$runPathArgs = @()
foreach ($p in $ownershipModuleRoots) {
    $runPathArgs += @("--path", (Quote-Arg $p))
}

function Invoke-Many([object[]]$jobs, [int]$workers) {
    # Runs $Compiler once per job (an argument list), at most $workers at a time, in the tests folder;
    # returns one @{ Code; Out } per job, in order.
    $results = New-Object object[] $jobs.Count
    $running = @()
    $next = 0
    while ($next -lt $jobs.Count -or $running.Count -gt 0) {
        while ($next -lt $jobs.Count -and $running.Count -lt $workers) {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $Compiler
            $psi.Arguments = (@($jobs[$next] | ForEach-Object { if ($_ -match '[\s"]') { '"' + $_ + '"' } else { $_ } }) -join " ")
            $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.UseShellExecute = $false
            $psi.WorkingDirectory = $testsDir
            $p = [System.Diagnostics.Process]::Start($psi)
            $running += @{ Index = $next; Proc = $p; Out = $p.StandardOutput.ReadToEndAsync(); Err = $p.StandardError.ReadToEndAsync() }
            $next++
        }
        $still = @()
        foreach ($r in $running) {
            if ($r.Proc.HasExited) {
                $r.Proc.WaitForExit()
                $results[$r.Index] = @{ Code = $r.Proc.ExitCode; Out = (($r.Out.Result + $r.Err.Result) -replace "`r`n", "`n") }
            } else { $still += $r }
        }
        $running = $still
        if ($running.Count -ge $workers) { Start-Sleep -Milliseconds 20 }
    }
    return $results
}

function Get-SharedKey([string]$line) {
    # `file:line: shared: <what>: <reason>` -> `<line>/<subject>/<code>` (see the header), or $null.
    if ($line -notmatch '^(.+?):(\d+): shared: (.+?): (.*)$') { return $null }
    $at = $Matches[2]; $what = $Matches[3]; $why = $Matches[4]
    $subject = $what
    if ($what -match "^values of type '(.+)'$") { $subject = "type=" + $Matches[1] }
    elseif ($what -match '^temporary (\S+) \((.+)\) in (.+)$') { $subject = "temp=" + $Matches[1] + "@" + $Matches[3] }
    elseif ($what -match '^(\S+) \((.+)\) in (.+)$') { $subject = $Matches[1] + "@" + $Matches[3] }
    $code = "type"
    if ($why -match '\b(E\d{4}):') { $code = $Matches[1] } elseif ($why -match 'not checked:') { $code = "note" }
    return ("$at/$subject/$code" -replace ' ', '')
}

function Get-SharedKeys([string]$text) {
    return @(@($text -split "`n" | ForEach-Object { Get-SharedKey $_ } | Where-Object { $_ }) | Sort-Object -Unique)
}

function Get-SharedHeader([string]$path) {
    # The keys of the last `# shared:` line of a test file (anywhere in it), sorted; @() when none.
    $found = @()
    foreach ($line in [IO.File]::ReadAllLines($path)) {
        if ($line.StartsWith("# shared:")) { $found = @($line.Substring(9) -split ' ' | Where-Object { $_ -ne '' }) }
    }
    return @($found | Sort-Object -Unique)
}

function Set-SharedHeader([string]$path, [string[]]$keys) {
    $text = [IO.File]::ReadAllText($path)
    $nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $lines = @([IO.File]::ReadAllLines($path) | Where-Object { -not $_.StartsWith("# shared:") })
    if ($keys.Count -gt 0) { $lines += "# shared: " + ($keys -join ' ') }
    [IO.File]::WriteAllText($path, (($lines -join $nl) + $nl), $utf8)
}

function Invoke-ClassifierChecks([object[]]$cases) {
    $workers = if ($Workers -gt 0) { $Workers } else { [Math]::Min(4, [Math]::Max(2, [int]([Environment]::ProcessorCount / 2))) }
    $cls = Join-Path $scratch "classifier"
    New-Item -ItemType Directory -Force $cls | Out-Null
    $own = @($cases | Where-Object { $_.DirectoryName -eq $testsDir })
    $pathArgs = @()
    foreach ($lp in (@((Join-Path $selfHosting "pipeline"), (Join-Path $selfHosting "interp"), (Join-Path $selfHosting "cli"), (Join-Path $selfHosting "wasm")) + $libPaths)) {
        $pathArgs += @("--path", $lp)
    }
    # ONO-0460: win_test_x64_encode imports the encoder itself (native/win/x64.tg), as in check_native_win.ps1.
    $pathArgs += @("--path", (Join-Path $selfHosting "native"))
    $total = 0; $ok = 0; $bad = 0
    # a. STRICT and b. CLASSES on the ownership cases.
    $jobs = @()
    foreach ($t in $own) { $jobs += ,(@("--strict", "--explain-shared") + $pathArgs + @($t.Name)) }
    foreach ($t in $own) { $jobs += ,(@("--explain-shared", "-o", (Join-Path $cls ($t.BaseName + ".exe"))) + $pathArgs + @($t.Name)) }
    $res = Invoke-Many $jobs $workers
    $strictOk = 0; $classOk = 0
    for ($i = 0; $i -lt $own.Count; $i++) {
        $t = $own[$i]; $r = $res[$i]; $total++
        $codes = @(@($r.Out -split "`n" | Where-Object { $_ -notmatch ': shared: ' } | ForEach-Object { if ($_ -match '^.+?:(\d+): (E\d{4}): ') { "$($Matches[2])@$($Matches[1])" } }) | Sort-Object -Unique)
        $got = if ($codes.Count -eq 0) { "accept" } else { "reject " + ($codes -join ' ') }
        $want = Get-Header $t.FullName "expect"
        if ($r.Code -ne 0 -and $codes.Count -eq 0) { $got = "error exit=$($r.Code): " + (($r.Out -split "`n") | Select-Object -First 1) }
        if ($got -eq $want) { $strictOk++; $ok++ } else { $bad++; Write-Host "STRICT-FAIL $($t.Name)  expected [$want], got [$got]" }
    }
    for ($i = 0; $i -lt $own.Count; $i++) {
        $t = $own[$i]; $r = $res[$own.Count + $i]; $total++
        $keys = Get-SharedKeys $r.Out
        if ($UpdateShared -and $r.Code -eq 0) { Set-SharedHeader $t.FullName $keys }
        $want = Get-SharedHeader $t.FullName
        if ($r.Code -eq 0 -and ($keys -join ' ') -eq ($want -join ' ') -and (($r.Out -split "`n" | Where-Object { $_ -match ': shared: ' }).Count -ge $keys.Count)) { $classOk++; $ok++ }
        else { $bad++; Write-Host "CLASSES-FAIL $($t.Name)  exit=$($r.Code) expected [$($want -join ' ')], got [$($keys -join ' ')]" }
    }
    # c. PROGRAMS: every win_test_*.tg.
    $progs = @(Get-ChildItem $testsDir -Filter "win_test_*.tg" | Sort-Object Name)
    # The classifier can analyze a Linux source without emitting or running it.
    $progs += @(Get-Item -LiteralPath (Join-Path $testsDir "linux_unix_fixture.tg"))
    if ($Only.Count -gt 0) { $progs = @() }
    # ONO-0468: with --rt-report (one `rt:` line, taken out before the comparison) for step e.
    $jobs = @(); foreach ($p in $progs) { $jobs += ,(@("--explain-shared", "--rt-report") + $pathArgs + @($p.Name)) }
    $res = Invoke-Many $jobs $workers
    $progOk = 0; $sharedTotal = 0; $uniqueTotal = 0; $withShared = 0
    $rtFiles = @{}; $rtManual = @{}; $rtFindings = 0; $rtLines = 0
    for ($i = 0; $i -lt $progs.Count; $i++) {
        $p = $progs[$i]; $r = $res[$i]; $total++
        # --- ONO-0468: the rt report of the program ---
        $rtLine = @($r.Out -split "`n" | Where-Object { $_ -match '^rt: files=' }) | Select-Object -Last 1
        if ($rtLine -match '^rt: files=\d+ functions=\d+ findings=(\d+) manual=\d+ files:(\S*) manual:(\S*)') {
            $rtLines++; $rtFindings += [int]$Matches[1]
            if ([int]$Matches[1] -gt 0) { Write-Host "RT-PROGRAM $($p.Name) findings=$($Matches[1]) files=$($Matches[2])" }
            foreach ($f in ($Matches[2] -split ',')) { if ($f -ne '') { $rtFiles[$f] = $true } }
            foreach ($m in ($Matches[3] -split ',')) { if ($m -ne '') { $rtManual[$m] = $true } }
        }
        $r.Out = (@($r.Out -split "`n" | Where-Object { $_ -notmatch '^rt: files=' }) -join "`n")
        # A line located in a runtime file carries the checkout's own path: make it relative.
        $r.Out = $r.Out.Replace($selfHosting + "\", "").Replace($selfHosting + "/", "")
        $expectFile = Join-Path $testsDir ("win_shared_" + $p.BaseName + ".txt")
        $summary = @($r.Out -split "`n" | Where-Object { $_ -match '^shared: \d+ value' }) | Select-Object -Last 1
        if ($summary -match '^shared: (\d+) value\(s\) in \d+ function\(s\); unique: (\d+)$') {
            $sharedTotal += [int]$Matches[1]; $uniqueTotal += [int]$Matches[2]; if ([int]$Matches[1] -gt 0) { $withShared++ }
        }
        if ($UpdateShared -and $r.Code -eq 0) {
            if ($summary -match '^shared: 0 ') { if (Test-Path $expectFile) { Remove-Item $expectFile -Force } }
            else { [IO.File]::WriteAllText($expectFile, $r.Out, $utf8) }
        }
        $good = $false
        if ($r.Code -eq 0) {
            if (Test-Path $expectFile) { $good = ($r.Out -eq ([IO.File]::ReadAllText($expectFile) -replace "`r`n", "`n")) }
            else { $good = ($r.Out -match '^shared: 0 value\(s\) in 0 function\(s\); unique: \d+\n?$') }
        }
        if ($good) { $progOk++; $ok++ } else { $bad++; Write-Host "PROGRAM-FAIL $($p.Name)  exit=$($r.Code): $(($r.Out -split "`n" | Select-Object -Last 3) -join ' | ')" }
    }
    Write-Host "CLASSIFIER strict=$strictOk/$($own.Count) classes=$classOk/$($own.Count) programs=$progOk/$($progs.Count); programs: shared=$sharedTotal unique=$uniqueTotal in $withShared program(s) with shared values"
    # --- ONO-0468: e. RT: the run-time support files (runtime/*.tg) are analysed by the programs of c; together
    # they must load every rt file, with no finding in any of them, and the functions with a manual contract
    # must be exactly those recorded in tests/rt_manual.txt (one name per line, `#` comments). ---
    if ($progs.Count -gt 0) {
        # Cross-target analysis adds the runtime modules that Windows fixtures cannot load.
        $runtimeTargets = @(
            @("android-arm64", "time_android.tg", "rt_time_fixture.tg"),
            @("android-armv7", "time_android.tg", "rt_time_fixture.tg"),
            @("macos-arm64", "time_macos.tg", "rt_time_fixture.tg"),
            @("linux-x64", "ffipack_linux.tg", "linux_ffi_packed_leases.tg")
        )
        $jobs = @(); foreach ($c in $runtimeTargets) { $jobs += ,(@("--explain-shared", "--rt-report", "--target", $c[0]) + $pathArgs + @($c[2])) }
        $res = Invoke-Many $jobs $workers
        for ($i = 0; $i -lt $runtimeTargets.Count; $i++) {
            $target = $runtimeTargets[$i][0]; $runtime = $runtimeTargets[$i][1]; $fixture = $runtimeTargets[$i][2]
            $r = $res[$i]; $total++
            $rtLine = @($r.Out -split "`n" | Where-Object { $_ -match '^rt: files=' }) | Select-Object -Last 1
            $good = $false
            if ($r.Code -eq 0 -and $rtLine -match '^rt: files=\d+ functions=\d+ findings=(\d+) manual=\d+ files:(\S*) manual:(\S*)') {
                $findings = [int]$Matches[1]; $files = @($Matches[2] -split ',' | Where-Object { $_ -ne '' }); $names = @($Matches[3] -split ',' | Where-Object { $_ -ne '' })
                $rtFindings += $findings
                foreach ($f in $files) { $rtFiles[$f] = $true }
                foreach ($m in $names) { $rtManual[$m] = $true }
                $good = ($findings -eq 0) -and ($files -contains $runtime) -and ($r.Out -match '(?m)^shared: 0 value\(s\) in 0 function\(s\); unique: \d+$')
            }
            if ($good) { $ok++ } else { $bad++; Write-Host "RT-TARGET-FAIL $fixture --target $target (needs $runtime)  exit=$($r.Code): $(($r.Out -split "`n" | Select-Object -Last 3) -join ' | ')" }
        }
        $total++
        $rtAllFull = @(Get-ChildItem (Join-Path $selfHosting "runtime") -Filter "*.tg" | ForEach-Object { $_.Name } | Sort-Object)
        # TDB-0 (commit 4ed50151) landed tigr_db_os.tg/tigr_db_os_linux.tg (the OS file-layer
        # primitives) with no caller yet - no `tigr_db` public API exists for a win_test_*.tg
        # program to reach them through (the native-compile auto-load that gets fs.tg/time.tg/
        # random.tg etc. loaded, ONO-0459, only fires for a program that calls a built-in
        # module's hostcall; tigr_db_os.tg is not wired as one). tests/rt_no_caller.txt records
        # such files by name, with the reason, so step e does not require them to be loaded until
        # a real caller lands (removing their line from that file then) - every OTHER rt file
        # still must be loaded by some program, unchanged.
        $noCallerFile = Join-Path $testsDir "rt_no_caller.txt"
        $noCaller = @()
        if (Test-Path $noCallerFile) { $noCaller = @([IO.File]::ReadAllLines($noCallerFile) | ForEach-Object { ($_ -split '#')[0].Trim() } | Where-Object { $_ -ne '' } | Sort-Object -Unique) }
        $rtAll = @($rtAllFull | Where-Object { $noCaller -notcontains $_ })
        $rtSeen = @($rtAll | Where-Object { $rtFiles.ContainsKey($_) })
        $recordedFile = Join-Path $testsDir "rt_manual.txt"
        $recorded = @()
        if (Test-Path $recordedFile) { $recorded = @([IO.File]::ReadAllLines($recordedFile) | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' -and -not $_.StartsWith('#') } | Sort-Object -Unique) }
        $manual = @($rtManual.Keys | Sort-Object)
        # Every manual function carries its one-line contract (`# manual (ONO-0468): ...`) right above its `def`.
        $uncommented = @()
        $rtText = @{}
        foreach ($f in (Get-ChildItem (Join-Path $selfHosting "runtime") -Filter "*.tg")) { $rtText[$f.Name] = [IO.File]::ReadAllLines($f.FullName) }
        foreach ($m in $recorded) {
            $found = $false
            foreach ($lines in $rtText.Values) {
                for ($k = 1; $k -lt $lines.Count; $k++) {
                    if ($lines[$k].StartsWith("def $m(") -and $lines[$k - 1].StartsWith("# manual (ONO-0468): ")) { $found = $true }
                }
            }
            if (-not $found) { $uncommented += $m }
        }
        Write-Host "rt strict: findings=$rtFindings, manual=$($manual.Count) (recorded $($recorded.Count): tests/rt_manual.txt), files=$($rtSeen.Count)/$($rtAll.Count) (no-caller $($noCaller.Count): tests/rt_no_caller.txt) (reports from $rtLines program(s))"
        $rtGood = ($rtFindings -eq 0) -and (($manual -join ' ') -eq ($recorded -join ' ')) -and ($rtSeen.Count -eq $rtAll.Count) -and ($rtLines -eq $progs.Count) -and ($uncommented.Count -eq 0)
        if ($uncommented.Count -gt 0) { Write-Host "RT-FAIL manual function(s) without a '# manual (ONO-0468): <contract>' line above the def: $($uncommented -join ' ')" }
        if ($rtGood) { $ok++ } else {
            $bad++
            $missing = @($rtAll | Where-Object { -not $rtFiles.ContainsKey($_) })
            Write-Host "RT-FAIL findings=$rtFindings manual=[$($manual -join ' ')] recorded=[$($recorded -join ' ')] files not loaded by any program: [$($missing -join ' ')]"
        }
    }
    # d. SELF: the compiler's own sources are strict-clean (ADR-0023 decision 8).
    # ONO-0504 follow-up: decision 8's "0 shared" half is no longer the pass criterion.
    # It encoded the classifier's unsound CL_UNIQUE default for large, unaudited classes
    # (self-compiling main.tg never produced a finding for its own TypeInfo/
    # OwnershipChecker-sized classes, so --strict reported 0 shared even though a real
    # aliasing path exists in one of them - the ONO-0504 M6 class_refs crash). The
    # classifier now defaults such a class to CL_SHARED (compiler/ownership/
    # classification.tg, `cls_unaudited`), so a strict-clean self-compile legitimately reports
    # shared > 0 (every binding of one of those classes) - that is the fix working, not a
    # regression. The real invariant check_ownership.ps1 kept is still exact: no error
    # (findings do not turn into hard errors anywhere outside --strict's own 0-error
    # promise) and exit 0.
    $selfArgs = @("--strict", "--explain-shared")
    foreach ($d in @($compilerRoots + (Join-Path $selfHosting "wasm\lib") + (Join-Path $selfHosting "runtime"))) { $selfArgs += @("--path", $d) }
    # The compiler self-check must not load external test dependencies from
    # $libPaths; those are inputs for ownership fixtures, not compiler sources.
    $selfArgs += @((Join-Path $selfHosting "main.tg"))
    $selfJobs = New-Object object[] 1
    $selfJobs[0] = $selfArgs
    $r = @(Invoke-Many $selfJobs 1)[0]
    # `--explain-shared` repeats a finding inside `shared:` lines. Those are
    # classifier explanations, not additional compiler diagnostics; count only
    # the actual diagnostic lines, as the strict fixture parser does above.
    $errors = @($r.Out -split "`n" | Where-Object { $_ -notmatch ': shared: ' -and $_ -match ': E\d{4}: ' }).Count
    $selfShared = -1; $selfUnique = -1
    if ($r.Out -match '(?m)^shared: (\d+) value\(s\) in \d+ function\(s\); unique: (\d+)$') { $selfShared = [int]$Matches[1]; $selfUnique = [int]$Matches[2] }
    Write-Host "SELF-STRICT errors=$errors shared=$selfShared unique=$selfUnique (main.tg --strict, exit=$($r.Code))"
    $total++
    if ($r.Code -eq 0 -and $errors -eq 0 -and $selfShared -ge 0) { $ok++ } else { $bad++; Write-Host "SELF-FAIL $(($r.Out -split "`n" | Select-Object -First 5) -join ' | ')" }
    return @{ Cases = $total; Pass = $ok; Fail = $bad }
}

$fail = 0
Push-Location $scratch
try {
    # 1. One interpreter run checks every test file.
    $runner = Join-Path $testsDir "own_runner.tg"
    [IO.File]::WriteAllText((Join-Path $scratch "own_cases.txt"), ((@($tests | ForEach-Object { $_.FullName }) -join "`n") + "`n"), $utf8)
    [IO.File]::WriteAllText((Join-Path $scratch "own_paths.txt"), (($ownershipModuleRoots -join "`n") + "`n"), $utf8)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $driverLog = ""
    if ($useImportedPipeline) {
        $run = Invoke-Tigr (@("run") + $runPathArgs + @((Quote-Arg $runner)))
    } else {
        $program = Join-Path $scratch "own_program.tg"
        if (Test-Path -LiteralPath $program) { Remove-Item -LiteralPath $program -Force }
        $checker = Join-Path $selfHosting "ownership\checker.tg"
        $job = "frontend=$FrontEnd`nchecker=$checker`nrunner=$runner`nout=$program`n"
        [IO.File]::WriteAllText((Join-Path $scratch "own_driver.job"), $job, $utf8)
        $driver = Invoke-Tigr @("run", (Quote-Arg (Join-Path $testsDir "own_driver.tg")))
        $run = $driver
        if ($driver.Code -eq 0 -and (Test-Path -LiteralPath $program)) {
            $driverLog = $driver.Out + $driver.Err + "`n"
            $run = Invoke-Tigr (@("run") + $runPathArgs + @((Quote-Arg $program)))
        }
    }
    $seconds = $sw.Elapsed.TotalSeconds
    [IO.File]::WriteAllText((Join-Path $scratch "own_program.log"), $driverLog + $run.Out + $run.Err, $utf8)
    $lines = @(($run.Out -split "`r?`n") | Where-Object { $_ -ne "" })
    $verdict = @{}; $drops = @{}; $passed = @{}; $done = $false
    foreach ($line in $lines) {
        if ($line -match '^own: CASE (\S+) (.*)$') { $verdict[$Matches[1]] = $Matches[2].Trim() }
        elseif ($line -match '^own: DROPS (\S+)\s*(.*)$') { $drops[$Matches[1]] = $Matches[2].Trim() }
        elseif ($line -match '^own: PASS (\S+)') { $passed[$Matches[1]] = $true }
        elseif ($line -match '^own: FAIL ') { Write-Host $line }
        elseif ($line -match '^own: DONE ') { $done = $true }
        elseif ($line -match '^own-driver: (OK|EXIT)') { Write-Host $line }
        elseif ($line -notmatch '^own: ') { Write-Host $line }
    }
    if ($run.Err.Trim() -ne "") { Write-Host $run.Err.TrimEnd() }
    Write-Host ("ownership checker: {0} test file(s) checked under tigr run in {1:N2} s (log: {2})" -f $tests.Count, $seconds, (Join-Path $scratch "own_program.log"))
    if (-not $done) { Write-Host "check_ownership: the test program did not finish (exit=$($run.Code))" }
    Write-Host ""

    # 2 and 3. The Rust-hosted checker on the same files.
    $pass = 0; $agree = 0; $documented = 0; $undocumented = 0; $dropSame = 0; $dropDiff = 0
    foreach ($test in $tests) {
        $name = $test.Name
        $ok = $passed.ContainsKey($name)
        $note = ""
        if (-not $ok) { $note = "  (self-hosted: " + $verdict[$name] + ")" }
        if (-not $NoRust -and $verdict.ContainsKey($name)) {
            $self = $verdict[$name]
            $rust = Get-RustVerdict $test.FullName
            $rustExpected = Get-Header $test.FullName "rust"
            if ($null -ne $rustExpected) {
                if ($rust -eq $rustExpected) {
                    $documented++
                    $why = Get-Header $test.FullName "why" -Raw
                    Write-Host "RUST-DIFF $name  self-hosted: $self; Rust-hosted: $rust; why: $why"
                } else {
                    $undocumented++; $ok = $false
                    Write-Host "RUST-FAIL $name  the header says the Rust-hosted checker gives [$rustExpected], it gives [$rust]"
                }
            } elseif ($rust -eq $self) {
                $agree++
            } else {
                $undocumented++; $ok = $false
                Write-Host "RUST-FAIL $name  self-hosted: $self; Rust-hosted: $rust"
            }
            if ($self -eq 'accept' -and $rust -eq 'accept') {
                $theirs = @(); $function = ''; $instances = @{ '<module>' = $true }
                $hir = Invoke-Tigr @("dev", "hir", (Quote-Arg $test.FullName))
                foreach ($line in ($hir.Out -split "`r?`n")) {
                    if ($line -match '^instance \d+ ([A-Za-z_0-9.]+)\(') { $function = $Matches[1]; $instances[$function] = $true }
                    elseif ($line -match '^main\s*$') { $function = '<module>' }
                    elseif ($line -match '^\s*drop \((local|global) \d+ ([^)]+)\)\s*$') { $theirs += Get-DropKey $function $Matches[2] }
                    elseif ($line -match '^\s*drop ') { $theirs += "${function}:?" + $line.Trim() }
                }
                # The Rust-hosted compiler lowers only the functions the program can reach;
                # the self-hosted checker checks every function. Compare the reachable ones.
                $mine = @()
                foreach ($word in @($drops[$name] -split ' ' | Where-Object { $_ -ne '' })) {
                    $parts = $word -split ':'
                    $variable = ''
                    if ($parts.Count -ge 3) { $variable = $parts[2] }
                    if ($instances.ContainsKey(($parts[0] -replace '^.*\.', ''))) { $mine += Get-DropKey $parts[0] $variable }
                }
                $mineText = (@($mine | Sort-Object) -join ' '); $theirsText = (@($theirs | Sort-Object) -join ' ')
                # ONO-0442: `# rust-drops: <key>...` documents a drop difference (with `# why:`):
                # then the Rust-hosted drops must be exactly that list.
                $rustDrops = Get-Header $test.FullName "rust-drops" -Raw
                if ($null -ne $rustDrops) { $rustDrops = (@($rustDrops -split ' ' | Where-Object { $_ -ne '' } | Sort-Object) -join ' ') }
                if ($mineText -eq $theirsText) {
                    $dropSame++
                } elseif ($null -ne $rustDrops -and $rustDrops -eq $theirsText) {
                    $dropSame++
                    Write-Host "DROP-DIFF $name  self-hosted: [$mineText]; Rust-hosted: [$theirsText]; why: $(Get-Header $test.FullName 'why' -Raw)"
                } else {
                    $dropDiff++; $ok = $false
                    Write-Host "DROP-FAIL $name  self-hosted: [$mineText]; Rust-hosted: [$theirsText]"
                }
            }
        }
        if ($ok) { $pass++; Write-Host "PASS      $name" } else { $fail++; Write-Host "FAIL      $name$note" }
    }
    Write-Host ""
    if (-not $NoRust) {
        Write-Host "RUST agree=$agree documented=$documented undocumented=$undocumented"
        Write-Host "DROPS same=$dropSame different=$dropDiff"
    }
    $cases = $tests.Count
    # --- ONO-0457: step 4, the classifier with the native compiler ---
    if ($Compiler -ne "") {
        $r4 = Invoke-ClassifierChecks $tests
        $cases += $r4.Cases; $pass += $r4.Pass; $fail += $r4.Fail
    }
    Write-Host "SUMMARY cases=$cases pass=$pass fail=$fail"
    exit $fail
} finally {
    Pop-Location
}
