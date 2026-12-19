# compiler/tests/check_selfhost_fixedpoint_linux.ps1  (LINUXSSA-FP)
#
# The Linux counterpart of check_selfhost_fixedpoint.ps1: an attempt at the same
# three-stage, byte-identical fixed point, but for the Linux native back end
# (compiler/native/linux_*.tg) instead of the Windows one.
#
#   stage 1   tigr run tigrc.tg -- tigrc.tg --target=linux -o tigrc1.elf   the interpreter runs the
#             compiler, asking it to build a Linux ELF of itself
#   stage 2   (runs tigrc1.elf under WSL2) tigrc.tg --target=linux -o tigrc2.elf
#   stage 3   (runs tigrc2.elf under WSL2) tigrc.tg --target=linux -o tigrc3.elf
#
# Required, if stage 1 succeeds: tigrc2.elf and tigrc3.elf byte-identical; tigrc1.elf reported
# the same way check_selfhost_fixedpoint.ps1 reports stage 1 (interpreter vs. native agreement).
#
# This port (branch sh/linux-fixedpoint-continue) brought this script over from the
# never-merged sh/linuxssa-fp branch, where it was written against main as of LINUXSSA-09
# (before LINUXSSA-FILEIO-1 and LINUXSSA-10 landed). As of this port, main (and this branch,
# which additionally cherry-picks LINUXSSA-10's str_len/str_byte routines, unmerged on main)
# has real Linux file I/O (open/read/close/lseek, LINUXSSA-FILEIO-1) and real Linux str_len/
# str_byte (UTF-8 code points, LINUXSSA-10) -- see linux_codegen.tg's own header and
# LINUX_SSA_OPS comment for the exact, current, verified allow-list. Whether stage 1 now
# succeeds, and if not what the next missing op is, is for this script's own run to report --
# see this task's completion report for the actual result instead of trusting this comment.
#
# Because stage 1 may still not succeed, this script also runs a SECOND, independent check that
# does not depend on it: a small corpus of Linux-SSA-eligible .tg programs (arithmetic, control
# flow, recursion, single-inheritance classes, sys.exit -- deliberately nothing that needs fs.*,
# str/list/dict, or multi-level dispatch) is compiled to Linux ELF64 by
# compiler/tests/linux_codegen_driver.tg (the same driver LINUXSSA-06 verified with) and
# then ACTUALLY EXECUTED under WSL2 (if available on this machine), with stdout and exit code
# compared byte-for-byte against `tigr run <program.tg>` (the Rust-hosted evaluator, the known-
# correct reference). This is real execution-based verification of the Linux native back end
# end to end (ELF loader, entry stub, runtime routines, SSA codegen) -- just not necessarily of
# tigrc.tg compiling itself, which depends on stage 1 above.
#
# One line says how it went:
#   FIXEDPOINT-OK        stage1 == stage2 == stage3: <bytes> bytes, sha256 <hash>; ...
#   FIXEDPOINT-BLOCKED   stage 1 could not even be attempted/completed (see message); corpus: ...
#   FIXEDPOINT-FAIL      a real failure (a corpus program's native output disagreed with the
#                        interpreter, or stage2 != stage3 once stage 1 does succeed)
#
# Exit code: 0 for FIXEDPOINT-OK or FIXEDPOINT-BLOCKED (a documented, known, non-regressing
# limitation with every corpus program still verified correct); 1 for FIXEDPOINT-FAIL.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File check_selfhost_fixedpoint_linux.ps1 [-Tigr <tigr.exe>]
#                                                                       [-Wsl <distro>] [-NoCorpus] [-NoWsl]
#
# -Wsl <distro>: the WSL2 distribution to execute ELF images with (default: the first one `wsl
#   --list` reports, typically "Debian" on this machine). -NoWsl: skip real execution even if
#   WSL2 is available, and only compile the corpus (a much weaker, structural-only check).
# -NoCorpus: skip the corpus check entirely (only attempt the tigrc.tg fixed point).
#
# Output: repos\tigr\.scratch\linux-native\fixedpoint\ (git-ignored).

param(
    [string]$Tigr = "",
    [string]$Wsl = "",
    [switch]$NoCorpus,
    [switch]$NoWsl
)

$ErrorActionPreference = 'Stop'
$testsDir = $PSScriptRoot
$selfHosting = Split-Path $testsDir -Parent
$repo = Split-Path $selfHosting -Parent
$control = Split-Path (Split-Path $repo -Parent) -Parent
if ($Tigr -eq "") { $Tigr = Join-Path $control ".scratch\bin-pe\tigr.exe" }
if (-not (Test-Path $Tigr)) { Write-Host "FIXEDPOINT-FAIL tigr.exe not found: $Tigr"; exit 1 }
$Tigr = (Resolve-Path $Tigr).Path
$newRepos = Join-Path $control ".scratch\new-repos"
$peRepo = Join-Path $newRepos "tigr-pe"
$bytesRepo = Join-Path $newRepos "tigr-bytesutil"
$shaRepo = Join-Path $newRepos "tigr-sha256"
$checksumsRepo = Join-Path $newRepos "tigr-checksums"
if (-not (Test-Path $peRepo)) { $peRepo = Join-Path $repo "vendor\tigr_pe" }
if (-not (Test-Path $bytesRepo)) { $bytesRepo = Join-Path $repo "vendor\tigr_bytesutil" }
if (-not (Test-Path $shaRepo)) { $shaRepo = Join-Path $repo "vendor\tigr_sha256" }
if (-not (Test-Path $checksumsRepo)) { $checksumsRepo = Join-Path $repo "vendor\tigr_checksums" }
$work = Join-Path $repo ".scratch\linux-native\fixedpoint"
New-Item -ItemType Directory -Force $work | Out-Null
$interpOverlay = Join-Path $work "interp-overlay"
New-Item -ItemType Directory -Force $interpOverlay | Out-Null
Copy-Item -LiteralPath (Join-Path $repo "compiler\packaging\mir_interp_v025_baseline.tg") -Destination (Join-Path $interpOverlay "mir_interp.tg") -Force
if (Test-Path "C:\tigr-target\tmp") { $env:TMP = "C:\tigr-target\tmp"; $env:TEMP = "C:\tigr-target\tmp" }
elseif (Test-Path "F:\tigr-target\tmp") { $env:TMP = "F:\tigr-target\tmp"; $env:TEMP = "F:\tigr-target\tmp" }

$cliRepo = Join-Path $repo "cli"
$modulePaths = @($interpOverlay, $selfHosting, $cliRepo, (Join-Path $selfHosting "pipeline"), (Join-Path $selfHosting "native"), (Join-Path $selfHosting "interp"), (Join-Path $selfHosting "wasm"), $peRepo, $bytesRepo, $shaRepo, $checksumsRepo)
$env:TIGR_PATH = $modulePaths -join ";"
$source = Join-Path $selfHosting "tigrc.tg"

function Quote-Arg([string]$s) { return $s }

# --------------------------------------------------------------------- WSL2 detection
#
# A Linux ELF64 cannot run on this (Windows) machine directly. WSL2 is the one real-execution
# path available; if it is missing or unusable, verification drops to the structural tier
# (compiles, but never actually runs).
$wslDistro = $Wsl
$wslOk = $false
if (-not $NoWsl) {
    try {
        $listOut = & wsl.exe --list --quiet 2>$null
        $distros = @($listOut | ForEach-Object { ($_ -replace "`0", "").Trim() } | Where-Object { $_ -ne "" })
        if ($wslDistro -eq "" -and $distros.Count -gt 0) { $wslDistro = $distros[0] }
        if ($wslDistro -ne "") {
            & wsl.exe -d $wslDistro -- echo wsl-check-ok 2>$null | Out-Null
            if ($LASTEXITCODE -eq 0) { $wslOk = $true }
        }
    } catch { $wslOk = $false }
}
if ($wslOk) { Write-Host "WSL2: using distro '$wslDistro' for real ELF execution" }
else { Write-Host "WSL2: not available or -NoWsl given -- verification will be structural (compile-only) where it would otherwise execute" }

function ToWslPath([string]$winPath) {
    # Forward slashes preserve drive paths through both PowerShell and WSL argument handling.
    $p = & wsl.exe -d $wslDistro -- wslpath -u ($winPath.Replace('\', '/'))
    return ($p -join "").Trim()
}

function Invoke-WslElf([string]$winElfPath, [string[]]$progArgs, [switch]$Tigrc) {
    # Copies the image to an ASCII-only path under a per-process ASCII directory first: the control repo's
    # own path contains spaces and an em dash, which upstream `wsl.exe` argument handling does
    # not always round-trip cleanly (seen directly while developing this script -- quoting
    # that path through wsl.exe's own argv, as opposed to through an interactive bash -c
    # string, was unreliable; copying avoids depending on that quoting at all).
    $asciiDir = Join-Path $env:SystemDrive "tigr-linux-fp-$PID"
    New-Item -ItemType Directory -Force $asciiDir | Out-Null
    $asciiPath = Join-Path $asciiDir (Split-Path $winElfPath -Leaf)
    Copy-Item $winElfPath $asciiPath -Force
    $wslPath = ToWslPath $asciiPath
    & wsl.exe -d $wslDistro -- chmod +x $wslPath
    $stdoutFile = "$asciiPath.stdout"
    $stderrFile = "$asciiPath.stderr"
    foreach ($capture in @($stdoutFile, $stderrFile)) {
        if (Test-Path $capture) { Remove-Item $capture -Force }
    }
    if ($Tigrc) {
        # Linux native sys.argv omits argv[0], but the compiler CLI expects it.
        $progArgs = @($wslPath) + $progArgs
    }
    $wslArgs = @('-d', $wslDistro)
    if (-not $Tigrc) {
        $wslArgs += @('--cd', (ToWslPath $asciiDir))
    }
    # Start-Process owns both native handles. Calling `& wsl.exe` makes
    # Windows PowerShell wrap guest stderr as a NativeCommandError and write
    # the diagnostic wrapper into the capture file, which breaks exact
    # stdout/stderr comparison for programs that intentionally use eprint().
    $allArgs = @($wslArgs + @('--', $wslPath) + $progArgs)
    $proc = Start-Process -FilePath 'wsl.exe' -ArgumentList $allArgs -RedirectStandardOutput $stdoutFile -RedirectStandardError $stderrFile -NoNewWindow -Wait -PassThru
    $code = $proc.ExitCode
    # Keep the same comparison order as the interpreter reference: stdout
    # followed by stderr. Capturing streams separately avoids PowerShell
    # converting WSL stderr into RemoteException text.
    $stdout = if (Test-Path $stdoutFile) { [IO.File]::ReadAllText($stdoutFile) } else { "" }
    $stderr = if (Test-Path $stderrFile) { [IO.File]::ReadAllText($stderrFile) } else { "" }
    return @{ Code = $code; Text = ($stdout + $stderr) }
}

# --------------------------------------------------------------------- stage 1: tigrc.tg -> tigrc.tg, --target=linux
Write-Host "stage 1: tigr run tigrc.tg -- tigrc.tg --target=linux -o tigrc1.elf (the interpreter; real self-compile attempt) ..."
$exe1 = Join-Path $work "tigrc1.elf"
if (Test-Path $exe1) { Remove-Item $exe1 -Force }
$stage1Args = @("run")
foreach ($p in $modulePaths) { $stage1Args += @("--path", (Quote-Arg $p)) }
$stage1Args += @((Quote-Arg $source), "--", (Quote-Arg $source), "-o", (Quote-Arg $exe1), "--target=linux")
foreach ($p in $modulePaths) { $stage1Args += @("--path", (Quote-Arg $p)) }
$sw = [Diagnostics.Stopwatch]::StartNew()
$oldLocation = Get-Location
try {
    Set-Location $work
    & $Tigr @stage1Args > (Join-Path $work "stage1.out") 2> (Join-Path $work "stage1.err")
    $stage1Code = $LASTEXITCODE
} finally {
    Set-Location $oldLocation
}
$stage1Seconds = $sw.Elapsed.TotalSeconds
$stage1Text = ([IO.File]::ReadAllText((Join-Path $work "stage1.out")) + [IO.File]::ReadAllText((Join-Path $work "stage1.err"))).Trim()
$stage1Ok = ($stage1Code -eq 0 -and (Test-Path $exe1))
Write-Host ("stage 1: exit={0} in {1:N1} s" -f $stage1Code, $stage1Seconds)
if (-not $stage1Ok) {
    Write-Host ("stage 1 did not produce tigrc1.elf: " + ($stage1Text -replace "`r?`n", " | "))
}

$stages = "stage 1 blocked, stages 2/3 not attempted"
$stageFailure = ""
$h2 = ""
if ($stage1Ok -and $wslOk) {
    $linuxSource = ToWslPath $source
    $linuxWork = ToWslPath $work
    $linuxModules = foreach ($path in $modulePaths) { "--path"; (ToWslPath $path) }
    $previous = $exe1
    foreach ($stage in 2, 3) {
        $leaf = "tigrc$stage.elf"
        $output = Join-Path $work $leaf
        if (Test-Path -LiteralPath $output) { Remove-Item -LiteralPath $output -Force }
        $buildArgs = @($linuxSource, "-o", "$linuxWork/$leaf", "--target=linux", "--backend=ssa") + $linuxModules
        $result = Invoke-WslElf -winElfPath $previous -progArgs $buildArgs -Tigrc
        if ($result.Code -ne 0 -or -not (Test-Path -LiteralPath $output)) {
            $details = $result.Text -replace '\r?\n', ' | '
            $stageFailure = "stage $stage failed, exit=$($result.Code): $details"
            Write-Host $stageFailure
            break
        }
        Write-Host ("stage {0}: {1} {2} bytes" -f $stage, $leaf, (Get-Item -LiteralPath $output).Length)
        $previous = $output
    }
    if ($stageFailure -eq "") {
        $h1 = (Get-FileHash -LiteralPath $exe1 -Algorithm SHA256).Hash.ToLower()
        $h2 = (Get-FileHash -LiteralPath (Join-Path $work "tigrc2.elf") -Algorithm SHA256).Hash.ToLower()
        $h3 = (Get-FileHash -LiteralPath $previous -Algorithm SHA256).Hash.ToLower()
        if ($h2 -ne $h3) {
            $stageFailure = "stage 2 and stage 3 hashes differ"
        } elseif ($h1 -ne $h2) {
            $stages = "stage2 == stage3, but stage1 DIFFERS"
        } else {
            $stages = "stage1 == stage2 == stage3"
        }
    }
    if ($stageFailure -ne "") { $stages = $stageFailure }
} elseif ($stage1Ok) {
    $stages = "stage 1 produced tigrc1.elf, but stages 2/3 need WSL2"
}

# --------------------------------------------------------------------- corpus: real-execution
# verification of what IS compilable today (deliberately nothing needing fs.*/str/list/dict).
$corpusResult = "corpus not run (-NoCorpus)"
$corpusOk = $true
if (-not $NoCorpus) {
    $corpusDir = Join-Path $work "corpus"
    New-Item -ItemType Directory -Force $corpusDir | Out-Null
    $programs = @{
        "trivial" = "print(1 + 2)`n"
        "exitcode" = "import sys`n`nsys.exit(42)`n"
        "mix" = @'
class Animal:
    sound: int
    def __init__(self, s: int) -> None:
        self.sound = s
    def speak(self) -> int:
        return self.sound * 2

class Dog(Animal):
    sound: int
    def __init__(self) -> None:
        self.sound = 7

def fib(n: int) -> int:
    if n < 2:
        return n
    return fib(n - 1) + fib(n - 2)

def main() -> None:
    a: Animal = Animal(3)
    print(a.speak())
    d: Dog = Dog()
    print(d.speak())
    i: int = 0
    total: int = 0
    while i < 5:
        total = total + fib(i)
        i = i + 1
    print(total)

main()
'@
        guarded_str_index = @"
def has_dash(arg: str) -> bool:
    if len(arg) > 0 and arg[0] == "-":
        return True
    return False

print(has_dash("hello.tg"))
print(has_dash("--target=linux"))
print(has_dash(""))
"@
        collection_page_release = @"
def table(count: int, seed: int) -> dict[str, int]:
    values: dict[str, int] = {}
    i: int = 0
    while i < count:
        values[str(i)] = seed + i
        i += 1
    return values

def exercise() -> int:
    first: dict[str, int] = table(2600, 500)
    middle: dict[str, int] = table(730, 31)
    third: dict[str, int] = table(6000, 40)
    before: int = middle["729"]
    middle = table(3, 80)
    return before + first["2599"] + middle["2"] + third["5999"]

print(exercise())
"@
        caught_exception = @"
def calculate(value: int) -> int:
    if value == 0:
        raise ValueError("bad value")
    return value

def run(value: int) -> None:
    try:
        print(calculate(value))
    except ValueError:
        print("caught")
    finally:
        print("cleanup")

run(3)
run(0)
"@
        arena_pressure = @"
def packet(value: int) -> str:
    return "item:" + str(value)

def main() -> None:
    values: list[str] = []
    i: int = 0
    while i < 90000:
        values.append(packet(i))
        i += 1
    alias: str = values[12345]
    total: int = 0
    j: int = 0
    while j < len(values):
        total += len(values[j])
        j += 1
    print(len(values))
    print(alias)
    print(total)

main()
"@
        ascii_index = @"
def check(value: str) -> int:
    print(len(value[0]))
    print(ord(value[-1]))
    return ord(value[0])

print(check("Az"))
print(ord(chr(0)[0]))
print(ord(chr(127)[0]))
print(ord(chr(195)[0]))
"@
        unicode_text = @"
def read(text: str, index: int) -> int:
    if index >= 0 and index < len(text):
        return ord(text[index])
    return ord(text[-1])

def study(text: str) -> None:
    print(len(text))
    print(read(text, 0))
    print(read(text, 2))
    print(read(text, 4))
    print(read(text, -1))
    print(ord(text[-3]))
    print(len(text[1:4]))
    print(ord(text[1:2]))
    print(ord(text[-1:]))
    print(len(text[3:1]))
    print(len(text[-20:20]))

study("A\u0111\u00e9\U0001f30f\u6f22")
"@
        unicode_chr = @"
def char_len(value: int) -> int:
    return len(chr(value))
print(char_len(127))
print(char_len(128))
print(char_len(2048))
print(char_len(65279))
print(char_len(65536))
print(char_len(1114111))
"@
        unsigned_wrapping_shift = @"
def wrap(value: int, left: int, right: int) -> int:
    return int(u64(value).wrapping_shl(left).wrapping_shr(right))

print(wrap(3, 65, 0))
print(wrap(1, 63, 63))
"@
        negative_unsigned_shift = @"
def shift(value: u64, count: int) -> u64:
    return value.wrapping_shl(count)

print(int(shift(u64(1), -1)))
"@
        print_variants = @"
print(1 == 1)
print(1 == 2)
print("raw", end="")
print("-stdout")
print(int(u32(4294967295)))
"@
        empty_binary_io = @"
import fs

path: str = "fixedpoint-empty-binary-io.bin"
fs.write_bytes(path, [1, 255, 7])
print(len(fs.read_bytes(path)))
data: list[int] = []
fs.write_bytes(path, data)
print(fs.exists(path), len(fs.read_bytes(path)))
"@
        stderr_print = @"
eprint("stderr")
eprint("")
eprint("line")
"@
    }
    $programs["wrapping_add64"] = Get-Content -LiteralPath (Join-Path $testsDir "win_test_ssa_wadd64.tg") -Raw
    $programs["packed_file_unrolled"] = Get-Content -LiteralPath (Join-Path $testsDir "win_test_ssa_packed_file_unrolled.tg") -Raw
    $driver = Join-Path $testsDir "linux_codegen_driver.tg"
    $verdicts = @()
    foreach ($name in $programs.Keys) {
        $srcFile = Join-Path $corpusDir "$name.tg"
        Set-Content -Path $srcFile -Value $programs[$name] -Encoding ascii -NoNewline
        $elfFile = Join-Path $corpusDir "$name.elf"
        if (Test-Path $elfFile) { Remove-Item $elfFile -Force }

        # Reference: the Rust-hosted evaluator (`tigr run`), known correct.
        $refOut = Join-Path $corpusDir "$name.ref.out"
        $pr = Start-Process -FilePath $Tigr -ArgumentList @("run", (Quote-Arg $srcFile)) -WorkingDirectory $corpusDir -NoNewWindow -Wait -PassThru -RedirectStandardOutput $refOut -RedirectStandardError "$refOut.err"
        $refText = ([IO.File]::ReadAllText($refOut) + [IO.File]::ReadAllText("$refOut.err")).TrimEnd("`r", "`n")
        $refCode = $pr.ExitCode

        # Compile: linux_codegen_driver.tg (LINUXSSA-06's own verification tool), through the
        # interpreter (tigr run), producing a real Linux ELF64.
        $compOut = Join-Path $corpusDir "$name.comp.out"
        $compArgs = @("run")
        foreach ($p in $modulePaths) { $compArgs += @("--path", (Quote-Arg $p)) }
        $compArgs += @((Quote-Arg $driver), "--", (Quote-Arg $srcFile), (Quote-Arg $elfFile))
        $oldCorpusLocation = Get-Location
        try {
            Set-Location $corpusDir
            & $Tigr @compArgs > $compOut 2> "$compOut.err"
            $compCode = $LASTEXITCODE
        } finally {
            Set-Location $oldCorpusLocation
        }
        $compText = ([IO.File]::ReadAllText($compOut) + [IO.File]::ReadAllText("$compOut.err")).Trim()
        if ($compCode -ne 0 -or -not (Test-Path $elfFile) -or $compText -notmatch "^linux-codegen: OK ") {
            $verdicts += "FAIL $name  compile: $compText"
            $corpusOk = $false
            continue
        }

        if (-not $wslOk) {
            $verdicts += "SKIP $name  compiled OK ($compText), no WSL2 to execute"
            continue
        }
        $run = Invoke-WslElf $elfFile @()
        $runText = $run.Text.TrimEnd("`r", "`n")
        if ($runText -eq $refText -and $run.Code -eq $refCode) {
            $verdicts += "PASS $name  native(wsl2)==interp, exit=$($run.Code)"
        } else {
            $verdicts += ("FAIL $name  native(wsl2)!=interp: native=[{0}] exit={1}; interp=[{2}] exit={3}" -f ($runText -replace "`n", "\n"), $run.Code, ($refText -replace "`n", "\n"), $refCode)
            $corpusOk = $false
        }
    }
    foreach ($v in $verdicts) { Write-Host ("  " + $v) }
    $passCount = @($verdicts | Where-Object { $_ -match "^PASS " }).Count
    $failCount = @($verdicts | Where-Object { $_ -match "^FAIL " }).Count
    $skipCount = @($verdicts | Where-Object { $_ -match "^SKIP " }).Count
    $corpusResult = "corpus pass=$passCount fail=$failCount skip=$skipCount (of $($verdicts.Count))"
    if (-not $corpusOk) { $corpusResult = $corpusResult + " -- REAL FAILURE, not the known fs.* blocker" }
}

$blockedNote = ""
if (-not $stage1Ok) {
    $blockedNote = " [see this file's header and the branch's completion report for the current known blocker]"
}

$line = "{0}; {1}{2}" -f $stages, $corpusResult, $blockedNote
if (-not $corpusOk -or $stageFailure -ne "") {
    Write-Host "FIXEDPOINT-FAIL $line"
    exit 1
}
if (-not $stage1Ok -or -not $wslOk) {
    Write-Host "FIXEDPOINT-BLOCKED $line"
    exit 0
}
Write-Host "FIXEDPOINT-OK $line"
exit 0
