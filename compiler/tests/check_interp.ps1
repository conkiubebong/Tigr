# compiler/tests/check_interp.ps1  (ONO-0425)
#
# Compare stdout bytes, stderr text and exit status between a native executable
# and a run of the same fixture with the same DaoMai's interpreter.
#
#   powershell -NoProfile -File check_interp.ps1 -Scratch <directory> [-Compiler <daomai.exe>]
#       [-Only <name>[,<name>]] [-Workers <n>] [-RunTimeoutSeconds <n>]
#
# -Compiler selects a self-hosted DaoMai. Without it, -Tigr can select a compatible
# self-hosted executable, or the script uses daomai.exe on PATH.
# -Scratch (or TIGR_INTERP_SCRATCH for callers forwarding fewer options) selects
# the directory for logs, executables and temporary files.
# -Workers defaults to half the logical processors. Results stay in fixture order.
# Last line: SUMMARY programs=N pass=N fail=N. Exit code: number of FAIL verdicts.

param(
    [int]$RunTimeoutSeconds = 60,
    [string]$Tigr = "",
    [string[]]$Only = @(),
    [string]$Compiler = "",
    [int]$Workers = 0,
    [string]$Scratch = $env:TIGR_INTERP_SCRATCH
)

$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($Scratch)) {
    Write-Host "check_interp: give -Scratch <directory> or set TIGR_INTERP_SCRATCH"
    exit 99
}

$compilerName = if ($Compiler -ne "") { $Compiler } elseif ($Tigr -ne "") { $Tigr } else { "daomai.exe" }
if (Test-Path -LiteralPath $compilerName -PathType Leaf) {
    $Compiler = (Resolve-Path -LiteralPath $compilerName).Path
} else {
    $Compiler = (Get-Command -Name $compilerName -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
}
if (-not $Compiler) {
    Write-Host "check_interp: compiler not found: $compilerName (give -Compiler <daomai.exe>)"
    exit 99
}

$testsDir = $PSScriptRoot
$selfHosting = Split-Path $testsDir -Parent
$common = Join-Path $testsDir "check_common.ps1"
$scratch = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Scratch)
$outDir = Join-Path $scratch "out"
$tmp = Join-Path $scratch "tmp"
[void][IO.Directory]::CreateDirectory($outDir)
[void][IO.Directory]::CreateDirectory($tmp)

# The compiler root exposes bundled runtime imports. Adding compiler/runtime
# itself to --path would shadow reserved stdlib modules such as fs and time.
$modulePaths = @((Join-Path $selfHosting "pipeline"), (Join-Path $selfHosting "native"), (Join-Path $selfHosting "interp"), $selfHosting)
foreach ($name in "tigr_pe", "tigr_bytesutil", "tigr_sha256", "tigr_checksums") {
    $dependency = Join-Path $selfHosting "modules/$name"
    if (Test-Path -LiteralPath $dependency -PathType Container) { $modulePaths += $dependency }
}

$worker = {
    param($ctx, $n)
    $src = Join-Path $ctx.Tests "$n.tg"
    $exe = Join-Path $ctx.OutDir "$n.exe"
    Remove-Stale $exe
    $build = Invoke-Captured $ctx.Compiler (@("build", "--no-cache", (Quote-Arg $src), "-o", (Quote-Arg $exe)) + $ctx.PathArgs) (Join-Path $ctx.OutDir "$n.build") $ctx.Scratch $ctx.Timeout
    if ($build.Code -ne 0 -or -not (Test-Path $exe)) {
        return @{ Status = "FAIL"; Line = "FAIL      $n  (the native compiler failed: exit=$($build.Code) $(($build.Text -replace "`r?`n", ' | ')))" }
    }
    $runArgs = @()
    $interpArgs = @("run", "--interpret", "--no-cache") + $ctx.PathArgs + @((Quote-Arg $src))
    $argsFile = Join-Path $ctx.Tests "win_args_$n.txt"
    if (Test-Path $argsFile) {
        $line = [IO.File]::ReadAllText($argsFile).Trim()
        $runArgs = @($line)
        $interpArgs += @("--", $line)
    }
    $native = Invoke-Captured $exe $runArgs (Join-Path $ctx.OutDir "$n.native") $ctx.Scratch $ctx.Timeout
    $interp = Invoke-Captured $ctx.Compiler $interpArgs (Join-Path $ctx.OutDir "$n.interp") $ctx.Scratch $ctx.Timeout
    $sameOut = ($native.Hex -eq $interp.Hex)
    $sameCode = ($native.Code -eq $interp.Code)
    $sameErr = ($native.Err -eq $interp.Err)
    if ($sameOut -and $sameCode -and $sameErr) {
        return @{ Status = "PASS"; Line = ("PASS      {0}  exit={1} stdout={2} bytes stderr={3} bytes  (interp {4:N2} s, native {5:N2} s)" -f $n, $native.Code, $native.Text.Length, $native.Err.Length, $interp.Seconds, $native.Seconds) }
    }
    return @{ Status = "FAIL"; Line = "FAIL      $n  native exit=$($native.Code) stdout=$(($native.Text -replace "`n", '\n')) stderr=$(($native.Err -replace "`r?`n", '\n')); interp exit=$($interp.Code) stdout=$(($interp.Text -replace "`n", '\n')) stderr=$(($interp.Err -replace "`r?`n", '\n'))" }
}

$previousTmp = @{}
try {
    foreach ($name in "TMP", "TEMP", "TMPDIR") {
        $previousTmp[$name] = [Environment]::GetEnvironmentVariable($name)
        [Environment]::SetEnvironmentVariable($name, $tmp)
    }

    . $common
    $help = Invoke-Captured $Compiler @("run", "--help") (Join-Path $outDir "compiler-help") $scratch $RunTimeoutSeconds
    if (($help.Text + $help.Err) -notmatch '--interpret') {
        Write-Host "check_interp: compiler must support run --interpret (give -Compiler <daomai.exe>)"
        exit 99
    }

    if ($Workers -lt 1) { $Workers = if ($Workers -eq 0) { Get-DefaultWorkers } else { 1 } }
    $Only = @($Only | ForEach-Object { $_ -split "," } | Where-Object { $_ -ne "" })
    $pathArgs = @()
    foreach ($p in $modulePaths) { $pathArgs += @("--path", (Quote-Arg $p)) }

    # The same program list as check_native_win.ps1.
    $names = Get-ProgramNames $testsDir $Only
    # The packed UTF-8 and UTF-16 fixture exercises the VM's Windows FFI adapters.
    # Keep the remaining FFI cases outside this parity gate until verified individually.
    # ONO-0459: the stdmods programs that reach the operating system through runtime/time.tg, runtime/fs.tg or the clock seed of runtime/random.tg.
    $stdmodsC = @("win_test_stdmods_fs", "win_test_stdmods_fs_trap_list", "win_test_stdmods_fs_trap_remove", "win_test_stdmods_import", "win_test_stdmods_time", "win_test_stdmods_random_unseeded", "win_test_stdmods_net")
    $stdmodsC += @("win_test_floatgaps_mem")  # ONO-0489: mem.alloc / mem.read_f32 ...
    $stdmodsC += @("win_test_tigr_db_readonly")  # TDB-2: tigr_db_os.tg's positioned file I/O is @extern (kernel32)
    $ffiOnly = @($names | Where-Object {
        ($_ -like "win_test_ffi_*" -and $_ -ne "win_test_ffi_u8u16") -or $stdmodsC -contains $_
    })
    $names = @($names | Where-Object { $ffiOnly -notcontains $_ })
    foreach ($s in $ffiOnly) { Write-Host "SKIP      $s  (outside the interpreter FFI parity gate)" }
    # This program reads runtime hash internals with a process-specific seed. check_native_win.ps1 runs it.
    $names = @($names | Where-Object { $_ -ne "win_test_dict_hash_probe" })
    if (-not $Only -or $Only -contains "win_test_dict_hash_probe") { Write-Host "SKIP      win_test_dict_hash_probe  (reads this runtime's hash internals)" }
    # --- end ONO-0422 ---

    $ctx = @{ Tests = $testsDir; OutDir = $outDir; Scratch = $scratch; Compiler = $Compiler; PathArgs = $pathArgs; Timeout = $RunTimeoutSeconds }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $results = Invoke-ProgramPool $names $worker.ToString() $ctx $Workers (4 * $RunTimeoutSeconds + 120) $common
} finally {
    foreach ($name in $previousTmp.Keys) { [Environment]::SetEnvironmentVariable($name, $previousTmp[$name]) }
}

$pass = 0; $fail = 0
foreach ($r in $results) { if ($r.Status -eq "PASS") { $pass++ } else { $fail++ } }
Write-Host ("{0:N1} s in total" -f $sw.Elapsed.TotalSeconds)
Write-Host "SUMMARY programs=$($names.Count) pass=$pass fail=$fail"
exit $fail
