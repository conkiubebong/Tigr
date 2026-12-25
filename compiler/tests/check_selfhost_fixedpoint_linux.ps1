# Cross-build compiler/main.tg with a Windows DaoMai seed, then build it
# twice with the resulting Linux compiler under WSL. Require stages 2 and 3
# to match byte-for-byte. A Windows seed may produce a different stage 1.
# The optional corpus compares Windows interpreter and Linux native behavior.
# -NoWsl reports a compile-only result. -OutputDirectory selects the parent
# directory for the run's executables and logs.

param(
    [Alias("Tigr")][string]$Compiler = "",
    [string]$OutputDirectory = "",
    [string]$Wsl = "",
    [switch]$NoCorpus,
    [switch]$NoWsl
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot "check_common.ps1")
$testsDir = $PSScriptRoot
$selfHosting = Split-Path $testsDir -Parent
$repo = Split-Path $selfHosting -Parent
if ($Compiler -eq "") { $Compiler = (Get-Command daomai.exe -ErrorAction Stop).Source }
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
if ($OutputDirectory -eq "") { $OutputDirectory = Join-Path $repo ".scratch/linux-native" }
$work = Join-Path $OutputDirectory ("fixedpoint-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Force -Path $work | Out-Null
$work = (Resolve-Path -LiteralPath $work).Path
Write-Host "Linux self-host logs: $work"

$modulePaths = @(
    "cli", "compiler", "compiler/native", 
    "compiler/wasm/lib", "compiler/runtime", "compiler/modules/tigr_pe",
    "compiler/modules/tigr_bytesutil", "compiler/modules/tigr_sha256", "compiler/modules/tigr_checksums"
) | ForEach-Object { Join-Path $repo $_ }
$source = Join-Path $selfHosting "main.tg"
$windowsModules = foreach ($path in $modulePaths) { "--path"; $path }

function Quote-ProcessArg([string]$value) {
    if ($value -match '\s') { return '"' + $value + '"' }
    return $value
}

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

function Invoke-WslElf([string]$winElfPath, [string]$workingDirectory, [string[]]$progArgs) {
    $wslPath = ToWslPath $winElfPath
    & wsl.exe -d $wslDistro -- chmod +x $wslPath
    if ($LASTEXITCODE -ne 0) { throw "Could not make the ELF executable: $winElfPath" }
    $stdoutFile = "$winElfPath.stdout"
    $stderrFile = "$winElfPath.stderr"
    $allArgs = @('-d', $wslDistro, '--cd', (ToWslPath $workingDirectory), '--', $wslPath) + $progArgs
    $quoted = $allArgs | ForEach-Object { Quote-ProcessArg $_ }
    $proc = Start-Process -FilePath 'wsl.exe' -ArgumentList $quoted -RedirectStandardOutput $stdoutFile -RedirectStandardError $stderrFile -NoNewWindow -Wait -PassThru
    $stdout = [IO.File]::ReadAllText($stdoutFile)
    $stderr = [IO.File]::ReadAllText($stderrFile)
    return @{ Code = $proc.ExitCode; Text = ($stdout + $stderr) }
}

Write-Host "stage 1: build compiler/main.tg for Linux x64 with the Windows seed"
$exe1 = Join-Path $work "daomai1"
$stage1Args = @("build", $source, "--target=linux-x64", "--strict", "--release", "--no-cache", "-o", $exe1) + $windowsModules
$sw = [Diagnostics.Stopwatch]::StartNew()
$oldLocation = Get-Location
try {
    Set-Location $work
    & $Compiler @stage1Args > (Join-Path $work "stage1.out") 2> (Join-Path $work "stage1.err")
    $stage1Code = $LASTEXITCODE
} finally {
    Set-Location $oldLocation
}
$stage1Seconds = $sw.Elapsed.TotalSeconds
$stage1Text = ([IO.File]::ReadAllText((Join-Path $work "stage1.out")) + [IO.File]::ReadAllText((Join-Path $work "stage1.err"))).Trim()
$stage1Ok = ($stage1Code -eq 0 -and (Test-Path $exe1))
Write-Host ("stage 1: exit={0} in {1:N1} s" -f $stage1Code, $stage1Seconds)
if (-not $stage1Ok) {
    Write-Host ("stage 1 did not produce daomai1: " + ($stage1Text -replace "`r?`n", " | "))
}

$stages = "stage 1 failed, stages 2/3 not attempted"
$stageFailure = if ($stage1Ok) { "" } else { $stages }
if ($stage1Ok -and $wslOk) {
    $linuxSource = ToWslPath $source
    $linuxWork = ToWslPath $work
    $linuxModules = foreach ($path in $modulePaths) { "--path"; (ToWslPath $path) }
    $previous = $exe1
    foreach ($stage in 2, 3) {
        $leaf = "daomai$stage"
        $output = Join-Path $work $leaf
        $buildArgs = @("build", $linuxSource, "--target=linux-x64", "--strict", "--release", "--no-cache", "-o", "$linuxWork/$leaf") + $linuxModules
        $result = Invoke-WslElf -winElfPath $previous -workingDirectory $work -progArgs $buildArgs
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
        $h2 = (Get-FileHash -LiteralPath (Join-Path $work "daomai2") -Algorithm SHA256).Hash.ToLower()
        $h3 = (Get-FileHash -LiteralPath $previous -Algorithm SHA256).Hash.ToLower()
        if ($h2 -ne $h3) {
            $stageFailure = "stage 2 and stage 3 hashes differ"
        } elseif ($h1 -ne $h2) {
            $stages = "stage2 == stage3, but stage1 DIFFERS"
        } else {
            $stages = "stage1 == stage2 == stage3"
        }
    }
    if ($stageFailure -eq "") {
        $probe = ToWslPath (Join-Path $testsDir "mir_interp_pop_nested_list.tg")
        $result = Invoke-WslElf -winElfPath $previous -workingDirectory $work -progArgs @(
            "run", "--no-cache", "--mem-stats", "--mem-debug", $probe
        )
        if ($result.Code -ne 0 -or $result.Text -notmatch '(?m)^pop ownership: PASS\r?$') {
            $stageFailure = "stage 3 interpreter failed, exit=$($result.Code): $($result.Text.Trim())"
        } else {
            Write-Host "stage 3 interpreter: pop ownership PASS"
        }
    }
    if ($stageFailure -ne "") { $stages = $stageFailure }
} elseif ($stage1Ok) {
    $stages = "stage 1 produced daomai1, but stages 2/3 need WSL2"
}

# --------------------------------------------------------------------- corpus: real-execution
# verification against the Windows interpreter.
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
    $nativeCorpus = Join-Path $work "native-corpus"
    New-Item -ItemType Directory -Path $nativeCorpus | Out-Null
    $verdicts = @()
    foreach ($name in $programs.Keys) {
        $srcFile = Join-Path $corpusDir "$name.tg"
        Set-Content -Path $srcFile -Value $programs[$name] -Encoding ascii -NoNewline
        $elfFile = Join-Path $corpusDir "$name.elf"

        # Reference: run the same source with the Windows seed interpreter.
        $refOut = Join-Path $corpusDir "$name.ref.out"
        $pr = Start-Process -FilePath $Compiler -ArgumentList (@("run") + @(Get-InterpreterFlag $Compiler) + @("--no-cache", (Quote-ProcessArg $srcFile))) -WorkingDirectory $corpusDir -NoNewWindow -Wait -PassThru -RedirectStandardOutput $refOut -RedirectStandardError "$refOut.err"
        $refText = ([IO.File]::ReadAllText($refOut) + [IO.File]::ReadAllText("$refOut.err")).TrimEnd("`r", "`n")
        $refCode = $pr.ExitCode

        $compOut = Join-Path $corpusDir "$name.comp.out"
        $compArgs = @("build", $srcFile, "--target=linux-x64", "--release", "--no-cache", "-o", $elfFile) + $windowsModules
        & $Compiler @compArgs > $compOut 2> "$compOut.err"
        $compCode = $LASTEXITCODE
        $compText = ([IO.File]::ReadAllText($compOut) + [IO.File]::ReadAllText("$compOut.err")).Trim()
        if ($compCode -ne 0 -or -not (Test-Path $elfFile)) {
            $verdicts += "FAIL $name  compile: $compText"
            $corpusOk = $false
            continue
        }

        if (-not $wslOk) {
            $verdicts += "SKIP $name  compiled OK ($compText), no WSL2 to execute"
            continue
        }
        $run = Invoke-WslElf -winElfPath $elfFile -workingDirectory $nativeCorpus -progArgs @()
        $runText = $run.Text.TrimEnd("`r", "`n")
        if (($runText -replace "`r`n", "`n") -ceq ($refText -replace "`r`n", "`n") -and $run.Code -eq $refCode) {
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
}

$line = "$stages; $corpusResult"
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
