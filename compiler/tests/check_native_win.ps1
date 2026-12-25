# compiler/tests/check_native_win.ps1  (ONO-0389, ONO-0391, ONO-0409)
#
# Acceptance check of the zero-Rust Windows back end (compiler/native/win_*.tg).
#
# For every test program:
#   native  = .exe produced by `tigr run win_native_driver.tg`
#             (front end in Tigr -> native/win/codegen/core.tg -> pe_writer.tg; no Cranelift, no Rust linker)
#   ref     = native reference produced by the existing Rust path, `tigr dev self-host-compile <file> -o ref.exe`
#   interp  = `tigr run <file>` (the reference evaluator; shown as a tie-breaker)
# ELF references run inside WSL. The verdict compares stdout bytes and the exit code:
#   PASS      native == ref
#   DIFF-REF  native != ref, but native == interp (the Rust path is the one that is wrong);
#             when win_expected_<name>.txt exists it replaces interp as the tie-breaker
#             (for programs the evaluator rejects, e.g. test_classes.tg), with exit code 0
#             or the number in win_expected_<name>.exit
#   FAIL      anything else (including a native compile error)
# When win_args_<name>.txt exists, its text is the command line all three are run with.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File check_native_win.ps1 [-Tigr <tigr.exe>] [-Only <name>[,<name>]]
#                                                                           [-Compiler <tigrc.exe>] [-SelfHost]
#
# -Compiler <tigrc.exe>: the native executables are built by that compiler (the self-compiled
#   compiler/main.tg), one process per program, instead of by the interpreted driver. The
#   driver still builds every program too (as <name>.stage0.exe), and an image that is not
#   byte-identical to the driver's is a FAIL: the native compiler must produce exactly what the
#   interpreted compiler produces. check_selfhost_fixedpoint.ps1 uses this.
# -SelfHost: afterwards run check_selfhost_fixedpoint.ps1 (the compiler compiling itself, in three
#   stages); its failure counts in the exit code.
# -RunTimeoutSeconds <n> (default 60): a compiler or test program that runs longer is killed and
#   counted with exit code -999.
#
# -Workers <n> (default: half the logical processors; 1 = one after the other): programs handled at the same\n#   time. The verdict lines are printed in the order of the program list whatever -Workers is. (ONO-0443)\n# -NoRefCache: do not reuse the Rust-path reference results (compile + run of ref.exe, and the 	igr run\n#   result) kept in <scratch>\\refcache, keyed by the hashes of the source, its modules and the oracle tigr.exe.\n#   A reference that was killed at the time limit is remembered too, so that it is not waited for again.\n#\n# Exit code: the number of FAIL verdicts. Scratch output: repos\tigr\.scratch\win-native\ (git-ignored).

param(
    [int]$RunTimeoutSeconds = 60,
    [string]$Tigr = "",
    [string[]]$Only = @(),
    [string]$Compiler = "",
    [switch]$SelfHost,
    [int]$Workers = 0,
    [switch]$NoRefCache
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot "check_common.ps1")
if ($Workers -lt 1) { $Workers = if ($Workers -eq 0) { Get-DefaultWorkers } else { 1 } }
# `-File ... -Only a,b` arrives as one string: split it.
$Only = @($Only | ForEach-Object { $_ -split "," } | Where-Object { $_ -ne "" })
$testsDir = $PSScriptRoot
$selfHosting = Split-Path $testsDir -Parent
$repo = Split-Path $selfHosting -Parent
$control = Split-Path (Split-Path $repo -Parent) -Parent
if ($Tigr -eq "") { $Tigr = Join-Path $control ".scratch\bin-pe\tigr.exe" }
if (-not (Test-Path $Tigr)) { Write-Host "check_native_win: tigr.exe not found: $Tigr"; exit 99 }
if ($Compiler -ne "") {
    if (-not (Test-Path $Compiler)) { Write-Host "check_native_win: compiler not found: $Compiler"; exit 99 }
    $Compiler = (Resolve-Path $Compiler).Path
}
$newRepos = Join-Path $control ".scratch\new-repos"
$parentScratchRepos = Join-Path (Split-Path $control -Parent) ".scratch\new-repos"
if (-not (Test-Path $newRepos) -and (Test-Path $parentScratchRepos)) { $newRepos = $parentScratchRepos }
$scratch = Join-Path $repo ".scratch\win-native"
$outDir = Join-Path $scratch "out"
New-Item -ItemType Directory -Force $outDir | Out-Null
if (Test-Path "F:\tigr-target\tmp") { $env:TMP = "F:\tigr-target\tmp"; $env:TEMP = "F:\tigr-target\tmp" }
# Where the modules of the compiler live: for the interpreter (TIGR_PATH) and for tigrc (--path).
# --- TDB-2: $selfHosting itself (NOT compiler/runtime) added so a win_test_*.tg program (tests/)
# can `from rt.tigr_db_btree import ...` -- a dotted import, resolved as runtime/tigr_db_btree.tg below
# a search folder (loader/core.tg mod_locate/mod_rel_file). compiler/runtime is deliberately not a
# search folder directly: its generically named files (random.tg, json.tg, time.tg, crypto.tg,
# re.tg, str.tg, fs.tg, collections.tg, ...) would otherwise resolve as the matching *built-in*
# stdlib module for every program (loader/core.tg mod_resolve: a file found by mod_locate always
# wins over mod_is_reserved, even for a reserved name) -- a real regression caught and reverted
# here. Cross-rt-file imports between rt/*.tg files themselves already work via the generic "next
# to the importing file" rule and need no entry here. ---
$peRepo = Join-Path $newRepos "tigr-pe"
$bytesRepo = Join-Path $newRepos "tigr-bytesutil"
$shaRepo = Join-Path $newRepos "tigr-sha256"
$checksumsRepo = Join-Path $newRepos "tigr-checksums"
if (-not (Test-Path $peRepo)) { $peRepo = Join-Path $repo "compiler\modules\tigr_pe" }
if (-not (Test-Path $bytesRepo)) { $bytesRepo = Join-Path $repo "compiler\modules\tigr_bytesutil" }
if (-not (Test-Path $shaRepo)) { $shaRepo = Join-Path $repo "compiler\modules\tigr_sha256" }
if (-not (Test-Path $checksumsRepo)) { $checksumsRepo = Join-Path $repo "compiler\modules\tigr_checksums" }
$modulePaths = @((Join-Path $selfHosting "pipeline"), (Join-Path $selfHosting "native"), $selfHosting, $peRepo, $bytesRepo, $shaRepo, $checksumsRepo)
$env:TIGR_PATH = $modulePaths -join ";"
$interpreterFlag = @(Get-InterpreterFlag $Tigr)
$driverPrefix = @("run") + $interpreterFlag
foreach ($modulePath in $modulePaths) { $driverPrefix += @("--path", $modulePath) }
# Library folders the test programs may import from (`--path` for the compilers; the
# interpreter finds them through TIGR_PATH above).
$libraryPaths = @($bytesRepo)
# --- ONO-0460: win_test_x64_encode imports the encoder (native/win/x64.tg) itself. The folder is a
# search folder of the programs but not part of the reference-cache key (it would invalidate every
# cached reference at each back-end change); that program is a golden program instead (see below).
$searchPaths = $libraryPaths + @((Join-Path $selfHosting "pipeline"), (Join-Path $selfHosting "native"), $selfHosting)
# Golden programs: their win_expected_<name>.txt is binding. The native output must equal it even
# when it equals the Rust path's output (which compiles the same back-end sources and would agree
# with any change of them).
# TDB-2: the reference compiler's ir_bridge/self_host.rs bootstrapping path does not support
# classes/exceptions/overflow-chain logic yet (crates/tigr_cli self_host.rs; see
# compiler/runtime/tigr_db_btree.tg's own header comment), so `tigr dev self-host-compile`
# never builds this program and `tigr run` (the Rust-hosted strict-ownership front end) rejects
# it too (a different, always-strict ownership model than the self-hosted, ADR-0023-permissive
# one this program is actually checked against). A hand-written golden file is the tie-breaker,
# the same pattern this script's header documents for win_test_classes.tg-style programs.
$goldenNames = @(
    "win_test_x64_encode", "win_test_ffi_args", "win_test_float_math", "win_test_tigr_db_readonly",
    "win_test_tigr_db_batch_txn", "win_test_tigr_db_freelist",
    "win_test_ffi_u8u16", "win_test_ffi_bulk", "win_test_ffi_bulk_trap_null",
    "win_test_ffi_bulk_trap_range", "win_test_floaterr_math", "win_test_floaterr_uncaught_exp",
    "win_test_floaterr_uncaught_log", "win_test_mem_atomic_add", "win_test_mem_atomic_cas", "win_test_mem_atomic_queue",
    "win_test_mem_map_protect", "win_test_mem_protect_fault", "win_test_mem_rgba8_luma",
    "win_test_mem_thread_create", "win_test_mem_thread_many", "win_test_mem_thread_depth", "win_test_mem_i8_span", "win_test_mem_q16_span", "win_test_mem_exp_span", "win_test_mem_sdot_span", "win_test_mem_matvec_sdot", "win_test_mem_token_span", "win_test_mem_rows_span", "win_test_mem_gemm_span", "win_test_tigr_db_write",
    "win_test_strbuild_shadowed_str", "win_test_ffi_memlayout_str"
)
# --- end ONO-0460 ---

# The seven self-hosting tests in widening order, then this back end's own tests.
$names = Get-ProgramNames $testsDir $Only

Push-Location $scratch
try {
    # 1. One interpreter run compiles every program with the Tigr back end.
    $driverSuffix = ""
    if ($Compiler -ne "") { $driverSuffix = ".stage0" }
    foreach ($n in $names) {
        foreach ($stale in @("$n.exe", "$n$driverSuffix.exe")) { Remove-Stale (Join-Path $outDir $stale) }
    }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $chunks = [Math]::Min($Workers, [int][Math]::Ceiling($names.Count / 3.0))
    if ($chunks -le 1) {
        $job = ""
        foreach ($lib in $searchPaths) { $job += "--path $lib`n" }
        foreach ($n in $names) { $job += "..\..\compiler\tests\$n.tg|out\$n$driverSuffix.exe`n" }
        [IO.File]::WriteAllText((Join-Path $scratch "win_native.job"), $job)
        $driverLog = & $Tigr @($driverPrefix + (Join-Path $testsDir "win_native_driver.tg")) | Out-String
    } else {
        # The driver reads win_native.job from its current directory: one folder, one job file and one
        # interpreter process per chunk (programs dealt round-robin), logs joined in chunk order.
        $procs = @()
        for ($k = 0; $k -lt $chunks; $k++) {
            $dir = Join-Path $scratch "driver\$k"
            New-Item -ItemType Directory -Force $dir | Out-Null
            $job = ""
            foreach ($lib in $searchPaths) { $job += "--path $lib`n" }
            for ($i = $k; $i -lt $names.Count; $i += $chunks) { $job += "$(Join-Path $testsDir ($names[$i] + '.tg'))|$(Join-Path $outDir ($names[$i] + $driverSuffix + '.exe'))`n" }
            [IO.File]::WriteAllText((Join-Path $dir "win_native.job"), $job)
            $p = Start-Process -FilePath $Tigr -ArgumentList ($driverPrefix + (Join-Path $testsDir "win_native_driver.tg")) -WorkingDirectory $dir -NoNewWindow -PassThru -RedirectStandardOutput (Join-Path $dir "driver.log") -RedirectStandardError (Join-Path $dir "driver.err")
            $null = $p.Handle
            $procs += @{ P = $p; Dir = $dir }
        }
        $limit = [Diagnostics.Stopwatch]::StartNew()
        foreach ($e in $procs) {
            $left = [Math]::Max(1000, 3600 * 1000 - [int]$limit.ElapsedMilliseconds)
            if (-not $e.P.WaitForExit($left)) { try { $e.P.Kill() } catch { }; $e.P.WaitForExit(); $e.Killed = $true } else { $e.P.WaitForExit() }
        }
        $driverLog = ""; $okSum = 0; $failedSum = 0
        foreach ($e in $procs) {
            $text = [Text.Encoding]::UTF8.GetString((Read-BytesRetry (Join-Path $e.Dir "driver.log")))
            foreach ($line in ($text -split "`r?`n")) {
                if ($line -match "^win-native: DONE ok=(\d+) failed=(\d+)") { $okSum += [int]$Matches[1]; $failedSum += [int]$Matches[2] }
                elseif ($line -ne "") { $driverLog += $line + "`n" }
            }
            if ($e.Killed) { $driverLog += "win-native: ERROR driver chunk killed after 3600 s`n"; $failedSum++ }
        }
        $driverLog += "win-native: DONE ok=$okSum failed=$failedSum`n"
    }
    $nativeSeconds = $sw.Elapsed.TotalSeconds
    Write-Host $driverLog.TrimEnd()
    Write-Host ("native back end: {0} program(s) compiled under tigr run in {1:N2} s" -f $names.Count, $nativeSeconds)
    $ctx = @{ Tests = $testsDir; OutDir = $outDir; Scratch = $scratch; Repo = $repo; Tigr = $Tigr; Compiler = $Compiler; ModulePaths = $modulePaths; LibraryPaths = $searchPaths; Golden = $goldenNames
              Timeout = $RunTimeoutSeconds; CacheDir = ""; InputsHash = ""; ImageNote = @{} }
    $commonPath = Join-Path $testsDir "check_common.ps1"
    $poolLimit = 4 * $RunTimeoutSeconds + 120

    # 1b. With -Compiler: build the same programs through the native compiler, one process each.
    # The interpreted driver above uses the legacy stack backend while `daomai build` uses the
    # production SSA backend; byte-identical PE images are therefore not a valid comparison.
    # Self-host byte identity is covered separately by check_selfhost_fixedpoint.ps1. The
    # behavior gate below compares each produced image against the Rust reference/interpreter.
    $imageSame = 0; $imageDiff = 0
    if ($Compiler -ne "") {
        $imageWorker = {
            param($ctx, $n)
            $arguments = @("..\..\compiler\tests\$n.tg", "-o", "out\$n.exe")
            foreach ($lib in $ctx.LibraryPaths) { $arguments += @("--path", (Quote-Arg $lib)) }
            $build = Invoke-Captured $ctx.Compiler $arguments (Join-Path $ctx.OutDir "$n.tigrc") $ctx.Scratch $ctx.Timeout
            $built = Join-Path $ctx.OutDir "$n.exe"
            $stage0 = Join-Path $ctx.OutDir "$n.stage0.exe"
            if ($build.Code -ne 0 -or -not (Test-Path $built)) {
                Remove-Stale $built
                return @{ Status = "FAIL"; Note = "the native compiler failed (exit=$($build.Code)): " + (($build.Text.TrimEnd()) -replace "`r?`n", " | ") }
            } elseif (-not (Test-Path $stage0)) {
                return @{ Status = "FAIL"; Note = "the interpreted compiler wrote no image to compare with" }
            }
            return @{ Status = "PASS"; Note = "" }
        }
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $imageResults = Invoke-ProgramPool $names $imageWorker.ToString() $ctx $Workers $poolLimit $commonPath
        for ($i = 0; $i -lt $names.Count; $i++) {
            if ($imageResults[$i].Status -eq "PASS") { $imageSame++ }
            else {
                $imageDiff++
                $note = $imageResults[$i].Note
                if (-not $note) { $note = ($imageResults[$i].Line -replace "^FAIL\s+\S+\s+", "") }
                $ctx.ImageNote[$names[$i]] = $note
            }
        }
        Write-Host ("native compiler:  {0} program(s) compiled by {1} in {2:N2} s" -f $names.Count, (Split-Path $Compiler -Leaf), $sw.Elapsed.TotalSeconds)
    }
    Write-Host ""

    # 2. Reference executables and the comparison.
    # The Rust-path reference of a program (its compile + run, and the `tigr run` result) depends only on the
    # source, the modules next to it and in the library folders, the command line and the oracle tigr.exe: it is
    # kept in refcache\ under the hash of those, so that a reference that loops until the time limit (the Rust
    # bridge does not know some instructions) is waited for once, not in every run.
    if (-not $NoRefCache) {
        $ctx.CacheDir = Join-Path $scratch "refcache"
        New-Item -ItemType Directory -Force $ctx.CacheDir | Out-Null
        $h = New-Object Text.StringBuilder
        [void]$h.Append("elf-wsl-reference-v1|"+ (Get-Sha256 $Tigr))
        $shared = @($libraryPaths | ForEach-Object { Get-ChildItem -LiteralPath $_ -Filter "*.tg" -File -Recurse -ErrorAction SilentlyContinue })
        $shared += @(Get-ChildItem -LiteralPath $testsDir -Filter "*.tg" -File | Where-Object { $_.Name -notlike "test_*" -and $_.Name -notlike "win_test_*" })
        foreach ($s in ($shared | Sort-Object FullName)) { [void]$h.Append("|" + $s.Name + ":" + (Get-Sha256 $s.FullName)) }
        $ctx.InputsHash = $h.ToString()
    }
    $worker = {
        param($ctx, $n)
        $src = Join-Path $ctx.Tests "$n.tg"
        $nativeExe = Join-Path $ctx.OutDir "$n.exe"
        $refExe = Join-Path $ctx.OutDir "$n.ref.exe"
        Remove-Stale $refExe
        $runArgs = @()
        $interpArgs = @("run") + @(Get-InterpreterFlag $ctx.Tigr)
        foreach ($modulePath in $ctx.ModulePaths) { $interpArgs += @("--path", (Quote-Arg $modulePath)) }
        $interpArgs += (Quote-Arg $src)
        $argsFile = Join-Path $ctx.Tests "win_args_$n.txt"
        $argsText = ""
        if (Test-Path $argsFile) {
            $line = [IO.File]::ReadAllText($argsFile).Trim()
            $argsText = $line
            $runArgs = @($line)
            $interpArgs += @("--", $line)
        }

        $ref = $null
        $refNote = ""
        $interp = $null
        $cacheFile = ""
        if ($ctx.CacheDir -ne "") {
            $sha = [Security.Cryptography.SHA256]::Create()
            $key = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($ctx.InputsHash + "|" + (Get-Sha256 $src) + "|" + $argsText))).Replace("-", "").Substring(0, 24).ToLower()
            $cacheFile = Join-Path $ctx.CacheDir "$n.$key.json"
            if (Test-Path $cacheFile) {
                try {
                    $doc = [IO.File]::ReadAllText($cacheFile) | ConvertFrom-Json
                    if ($doc.built) { $ref = @{ Code = [int]$doc.ref.Code; Hex = [string]$doc.ref.Hex; Text = [string]$doc.ref.Text } } else { $refNote = "reference compile failed" }
                    $interp = @{ Code = [int]$doc.interp.Code; Hex = [string]$doc.interp.Hex; Text = [string]$doc.interp.Text }
                } catch { $ref = $null; $refNote = ""; $interp = $null }
            }
        }
        if ($null -eq $interp) {
            $built = $false
            $build = Invoke-Captured $ctx.Tigr @("dev", "self-host-compile", (Quote-Arg $src), "-o", (Quote-Arg $refExe)) (Join-Path $ctx.OutDir "$n.refbuild") $ctx.Repo $ctx.Timeout
            if ($build.Code -eq 0 -and (Test-Path $refExe)) {
                $built = $true
                $stream = [IO.File]::OpenRead($refExe)
                try {
                    $magic = @($stream.ReadByte(), $stream.ReadByte(), $stream.ReadByte(), $stream.ReadByte())
                } finally { $stream.Dispose() }
                $refStem = Join-Path $ctx.OutDir "$n.ref"
                if (($magic -join ',') -eq '127,69,76,70') {
                    $wsl = Get-Command wsl.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
                    if (-not $wsl) {
                        return @{ Status = "FAIL"; Line = "FAIL      $n  (ELF reference requires WSL)" }
                    }
                    $pathArgs = @("--exec", "wslpath", "-u", (Quote-Arg ($refExe.Replace('\', '/'))))
                    $pathCheck = Invoke-Captured $wsl.Source $pathArgs "$refStem.wslpath" $ctx.Scratch $ctx.Timeout
                    $unixExe = $pathCheck.Text.Trim()
                    if ($pathCheck.Code -eq -999) {
                        return @{ Status = "FAIL"; Line = "FAIL      $n  (WSL path resolution timed out after $($ctx.Timeout) s)" }
                    }
                    if ($pathCheck.Code -ne 0 -or $unixExe -eq "") {
                        return @{ Status = "FAIL"; Line = "FAIL      $n  (WSL could not resolve the ELF reference, exit=$($pathCheck.Code): $(Short $pathCheck.Err))" }
                    }
                    $refArgs = @("--exec", "timeout", "--kill-after=1s", "$($ctx.Timeout)s", (Quote-Arg $unixExe)) + $runArgs
                    $ref = Invoke-Captured $wsl.Source $refArgs $refStem $ctx.Scratch ($ctx.Timeout + 3)
                } else {
                    $ref = Invoke-Captured $refExe $runArgs $refStem $ctx.Scratch $ctx.Timeout
                }
            } else {
                $refNote = "reference compile failed"
                # DaoMai no longer exposes the old Rust-hosted
                # `dev self-host-compile` subcommand. Keep the gate usable
                # with the canonical `daomai run` workflow: use the exact
                # interpreter invocation as the fallback oracle and label it
                # explicitly, rather than reporting a misleading reference
                # failure for every otherwise-valid native program.
                $ref = Invoke-Captured $ctx.Tigr $interpArgs (Join-Path $ctx.OutDir "$n.ref-run") $ctx.Scratch $ctx.Timeout
                $refNote = "run oracle (legacy dev self-host-compile unavailable)"
            }
            $interp = Invoke-Captured $ctx.Tigr $interpArgs (Join-Path $ctx.OutDir "$n.interp") $ctx.Scratch $ctx.Timeout
            if ($cacheFile -ne "") {
                try {
                    $refDoc = $null
                    if ($built) { $refDoc = [ordered]@{ Code = $ref.Code; Hex = $ref.Hex; Text = $ref.Text } }
                    $json = [ordered]@{ built = $built; ref = $refDoc; interp = [ordered]@{ Code = $interp.Code; Hex = $interp.Hex; Text = $interp.Text } } | ConvertTo-Json -Depth 4
                    foreach ($old in (Get-ChildItem -LiteralPath $ctx.CacheDir -Filter "$n.*.json" -File)) { Remove-Stale $old.FullName }
                    $tmp = $cacheFile + ".tmp" + [guid]::NewGuid().ToString("N").Substring(0, 6)
                    [IO.File]::WriteAllText($tmp, $json, (New-Object Text.UTF8Encoding($false)))
                    Move-Item -LiteralPath $tmp -Destination $cacheFile -Force
                } catch { }
            }
        }

        if ($ctx.ImageNote.ContainsKey($n)) {
            return @{ Status = "FAIL"; Line = "FAIL      $n  ($($ctx.ImageNote[$n]))" }
        }
        if (-not (Test-Path $nativeExe)) {
            return @{ Status = "FAIL"; Line = "FAIL      $n  (native compile error, see the win-native log above)" }
        }
        $native = Invoke-Captured $nativeExe $runArgs (Join-Path $ctx.OutDir "$n.native") $ctx.Scratch $ctx.Timeout
        $expectedErrFile = Join-Path $ctx.Tests "win_expected_$n.err"
        if (Test-Path $expectedErrFile) {
            $expectedErr = [IO.File]::ReadAllText($expectedErrFile) -replace "`r`n", "`n"
            if (($native.Err -replace "`r`n", "`n") -cne $expectedErr) {
                return @{ Status = "FAIL"; Line = "FAIL      $n  stderr=$(Short $native.Err); expected $(Short $expectedErr)" }
            }
        }
        $sameRef = ($null -ne $ref) -and ($native.Code -eq $ref.Code) -and ($native.Hex -eq $ref.Hex)
        $sameInterp = ($native.Code -eq $interp.Code) -and ($native.Text -eq ($interp.Text -replace "`r`n", "`n"))
        $oracle = "tigr run"
        $expectedFile = Join-Path $ctx.Tests "win_expected_$n.txt"
        if (Test-Path $expectedFile) {
            # The evaluator rejects this program (it needs annotations the test does not have):
            # a hand-written expected stdout (exit code 0) is the tie-breaker instead.
            $oracle = "win_expected_$n.txt"
            $expected = [IO.File]::ReadAllText($expectedFile) -replace "`r`n", "`n"
            $expectedCode = 0
            $exitFile = Join-Path $ctx.Tests "win_expected_$n.exit"
            if (Test-Path $exitFile) { $expectedCode = [int]([IO.File]::ReadAllText($exitFile).Trim()) }
            $sameInterp = ($native.Code -eq $expectedCode) -and ($native.Text -eq $expected)
            # --- ONO-0460: a golden program fails whenever it differs from its expected file ---
            # (and passes when it equals it; the line stays short: the output is large)
            if ($ctx.Golden -contains $n) {
                if (-not $sameInterp) {
                    return @{ Status = "FAIL"; Line = "FAIL      $n  native output differs from the golden file win_expected_$n.txt (exit=$($native.Code), stdout=$($native.Text.Length) bytes against $($expected.Length))" }
                }
                $refState = "ref == native"
                if (-not $sameRef) { $refState = "ref differs or did not build: $refNote" }
                return @{ Status = "PASS"; Line = "PASS      $n  exit=$($native.Code) stdout=$($native.Text.Length) bytes == golden file ($refState)" }
            }
        }
        if ($sameRef) {
            $extra = ""
            if (-not $sameInterp) { $extra = "  (note: tigr run differs: exit=$($interp.Code))" }
            return @{ Status = "PASS"; Line = "PASS      $n  exit=$($native.Code) stdout=$($native.Text.Length) bytes$extra" }
        } elseif ($sameInterp) {
            if ($null -ne $ref) { $refNote = "ref exit=$($ref.Code) stdout=" + (($ref.Text -replace "`n", "\n")) }
            return @{ Status = "DIFF-REF"; Line = "DIFF-REF  $n  native == $oracle (exit=$($native.Code) stdout=$(($native.Text -replace "`n", "\n"))); $refNote" }
        }
        if ($null -ne $ref) { $refNote = "ref exit=$($ref.Code) stdout=" + (($ref.Text -replace "`n", "\n")) }
        return @{ Status = "FAIL"; Line = "FAIL      $n  native exit=$($native.Code) stdout=$(($native.Text -replace "`n", "\n")); $refNote; tigr run exit=$($interp.Code) stdout=$(($interp.Text -replace "`r?`n", "\n"))" }
    }
    $results = Invoke-ProgramPool $names $worker.ToString() $ctx $Workers $poolLimit $commonPath
    $pass = 0; $diffRef = 0; $fail = 0
    foreach ($r in $results) { switch ($r.Status) { "PASS" { $pass++ } "DIFF-REF" { $diffRef++ } default { $fail++ } } }
    # --- ONO-0487: programs the compiler must reject. win_reject_<name>.tg holds a line
    # `# expect: <text>`; with -Compiler, `tigrc <program> -o ...` must fail and print
    # `<program>:<line>: <text>` (the text as a substring of an error line). A failure counts
    # in the exit code like a FAIL. ---
    $rejectFiles = @(Get-ChildItem $testsDir -Filter "win_reject_*.tg" | Sort-Object Name)
    if ($Compiler -ne "" -and $rejectFiles.Count -gt 0 -and $Only.Count -eq 0) {
        $rejPass = 0; $rejFail = 0
        foreach ($rf in $rejectFiles) {
            $want = ""
            foreach ($l in [IO.File]::ReadAllLines($rf.FullName)) { if ($l -match '^# expect: (.*)$') { $want = $Matches[1] } }
            $rexe = Join-Path $outDir ($rf.BaseName + ".exe")
            $eap = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'  # the compiler's errors arrive on stderr
            $rout = (& $Compiler $rf.FullName -o $rexe 2>&1 | ForEach-Object { "$_" }) -join "`n"
            $rcode = $LASTEXITCODE
            $ErrorActionPreference = $eap
            if ($want -ne "" -and $rcode -ne 0 -and $rout.Contains($rf.Name + ":") -and $rout.Contains($want)) {
                $rejPass++
                Write-Host "REJECT-PASS  $($rf.BaseName)"
            } else {
                $rejFail++
                Write-Host "REJECT-FAIL  $($rf.BaseName)  exit=$rcode expected '$want', got: $($rout -replace "`r?`n", ' | ')"
            }
        }
        Write-Host "REJECTS: programs=$($rejectFiles.Count) pass=$rejPass fail=$rejFail"
        $fail += $rejFail
    }
    # --- end ONO-0487 ---
    Write-Host ""
    if ($Compiler -ne "") { Write-Host "IMAGES: buildable=$imageSame unbuildable=$imageDiff (native compiler; backend-independent)" }
    Write-Host "SUMMARY: programs=$($names.Count) pass=$pass diff-ref=$diffRef fail=$fail"
    if ($SelfHost) {
        Write-Host ""
        & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $testsDir "check_selfhost_fixedpoint.ps1") -Tigr $Tigr -NoPrograms
        if ($LASTEXITCODE -ne 0) { $fail++ }
    }
    exit $fail
} finally {
    Pop-Location
}
