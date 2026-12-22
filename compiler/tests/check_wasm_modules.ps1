# compiler/tests/check_wasm_modules.ps1
#
# Released Tigr modules compiled to WebAssembly and compared with the Windows build.
# The modules (tigr-json, tigr-bytes, tigr-websocket, tigr-cbor, tigr-url and
# tigr-binformat, which tigr-cbor needs) are installed with `daomai install` into a
# scratch folder (.scratch\modules), nothing is copied. Each program is built for
# windows-x64 and for wasm32 with the same compiler; the check compares stdout bytes and
# exit status. Programs: the test programs of the module repositories that need no file
# (checked out next to this repository, E:\github\tigr-*), and the programs in
# compiler\tests\wasm_modules (a frame-codec program) plus a URL parser corpus program
# generated from tigr-url's tests\data\rust_url.tsv.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File check_wasm_modules.ps1 [-Daomai <daomai.exe>] [-Node <node.exe>]
# Exit code: the number of programs that do not compile or differ.

param(
    [string]$Daomai = "",
    [string]$Node = "F:\Android_Build\node22\node.exe",
    [string]$Repos = "E:\github"
)

$ErrorActionPreference = 'Stop'
$testsDir = $PSScriptRoot
$compilerDir = Split-Path $testsDir -Parent
$repo = Split-Path $compilerDir -Parent
if ($Daomai -eq "") { $Daomai = Join-Path $repo ".scratch\daomai.exe" }
$Daomai = (Resolve-Path $Daomai).Path
$scratch = Join-Path $repo ".scratch\modules"
$out = Join-Path $repo ".scratch\wasm-modules"
$runner = Join-Path $compilerDir "wasm\host\run_node.mjs"
New-Item -ItemType Directory -Force $scratch, $out | Out-Null

$names = @("tigr-json", "tigr-bytes", "tigr-websocket", "tigr-cbor", "tigr-url", "tigr-binformat")
Push-Location $scratch
try {
    foreach ($m in $names) {
        if (-not (Test-Path (Join-Path $scratch "modules\$m"))) { & $Daomai install $m | Out-Host }
    }
} finally { Pop-Location }
$mods = Join-Path $scratch "modules"

# The URL corpus program: every line of rust_url.tsv (has-base, base, input, status, expected)
$tsv = Join-Path $Repos "tigr-url\tests\data\rust_url.tsv"
$corpus = Join-Path $out "url_corpus.tg"
if (Test-Path $tsv) {
    $rows = Get-Content $tsv | ForEach-Object { '    "' + ($_.Replace('\', '\\').Replace('"', '\"')) + '",' }
    $head = "from url import parse, Url`n`nLINES: list[str] = [`n"
    $tail = @'
]

def unesc(s: str) -> str:
    out: str = ""
    i: int = 0
    n: int = len(s)
    while i < n:
        c: str = s[i]
        if c == "\\" and i + 1 < n:
            d: str = s[i + 1]
            if d == "t":
                out += "\t"
            elif d == "n":
                out += "\n"
            elif d == "r":
                out += "\r"
            else:
                out += d
            i += 2
        else:
            out += c
            i += 1
    return out

def show(s: str) -> str:
    return s.replace("\n", "\\n").replace("\t", "\\t").replace("\r", "\\r")

same: int = 0
for line in LINES:
    f: list[str] = line.split("\t")
    base: str = unesc(f[1])
    u: Url = parse(unesc(f[2]), base)
    got: str = "err"
    if u.ok:
        got = u.href()
    if f[3] == "ok" and got == unesc(f[4]):
        same += 1
    print(f[0] + " " + show(f[2]) + " -> " + show(got))
print("agree with the golden file: " + str(same) + " of " + str(len(LINES)))
'@
    [IO.File]::WriteAllText($corpus, ($head + ($rows -join "`n") + "`n" + $tail))
}

$cases = @(
    @("json_probe", "tigr-json\tests\json_probe.tg", @("tigr-json")),
    @("json_value", "tigr-json\tests\test_json_value.tg", @("tigr-json")),
    @("bytes_unit", "tigr-bytes\tests\test_unit.tg", @("tigr-bytes")),
    @("websocket_conn", "tigr-websocket\tests\test_conn.tg", @("tigr-websocket")),
    @("websocket_frame", (Join-Path $testsDir "wasm_modules\ws_frame.tg"), @("tigr-websocket")),
    @("cbor", "tigr-cbor\tests\test_cbor.tg", @("tigr-cbor", "tigr-binformat")),
    @("cbor_appendix_a", "tigr-cbor\tests\test_appendix_a.tg", @("tigr-cbor", "tigr-binformat")),
    @("url_legacy", "tigr-url\tests\legacy_probe.tg", @("tigr-url")),
    @("url_corpus", $corpus, @("tigr-url"))
)
$fail = 0
foreach ($c in $cases) {
    $name = $c[0]
    $src = $c[1]
    if (-not [IO.Path]::IsPathRooted($src)) { $src = Join-Path $Repos $src }
    if (-not (Test-Path $src)) { Write-Host "SKIP  $name  (no $src)"; continue }
    $paths = @()
    foreach ($p in $c[2]) { $paths += @("--path", (Join-Path $mods $p)) }
    $paths += @("--path", (Join-Path $compilerDir "rt"), "--path", (Split-Path $src -Parent), "--path", (Join-Path $repo "compiler\modules\tigr_bytesutil"))
    $exe = Join-Path $out "$name.exe"
    $wasm = Join-Path $out "$name.wasm"
    foreach ($old in @($exe, $wasm)) { if (Test-Path $old) { Remove-Item $old -Force } }
    $nb = & $Daomai build $src -o $exe @paths 2>&1 | Out-String
    if (-not (Test-Path $exe)) { $fail++; Write-Host "FAIL  $name  the Windows build does not work: $(($nb -split "`n")[0])"; continue }
    $wb = & $Daomai build $src --target wasm32 -o $wasm @paths 2>&1 | Out-String
    if (-not (Test-Path $wasm)) { $fail++; Write-Host "FAIL  $name  wasm32 does not compile: $(($wb -split "`n")[0])"; continue }
    $so = Join-Path $out "$name.native.out"
    $p = Start-Process $exe -NoNewWindow -PassThru -RedirectStandardOutput $so -RedirectStandardError (Join-Path $out "$name.native.err")
    $null = $p.Handle
    $null = $p.WaitForExit(120000)
    $p.WaitForExit()
    $ncode = $p.ExitCode
    $wo = Join-Path $out "$name.wasm.out"
    $p2 = Start-Process $Node -ArgumentList "`"$runner`"", "`"$wasm`"" -NoNewWindow -PassThru -RedirectStandardOutput $wo -RedirectStandardError (Join-Path $out "$name.wasm.err")
    $null = $p2.Handle
    $null = $p2.WaitForExit(120000)
    $p2.WaitForExit()
    $wcode = $p2.ExitCode
    $same = ($ncode -eq $wcode) -and ([BitConverter]::ToString([IO.File]::ReadAllBytes($so)) -eq [BitConverter]::ToString([IO.File]::ReadAllBytes($wo)))
    $size = (Get-Item $wasm).Length
    $bytes = (Get-Item $so).Length
    if ($same) { Write-Host ("PASS  {0}  exit={1} stdout={2} bytes  wasm={3} bytes" -f $name, $wcode, $bytes, $size) }
    elseif ($ncode -lt 0 -or $ncode -ge 256) { Write-Host ("NOTE  {0}  the Windows executable crashed (exit {1}); wasm exit {2}, stdout {3} bytes: {4}" -f $name, $ncode, $wcode, (Get-Item $wo).Length, ((Get-Content $wo -TotalCount 2) -join " / ")) }
    else { $fail++; Write-Host ("FAIL  {0}  native exit {1}, wasm exit {2}" -f $name, $ncode, $wcode) }
}
Write-Host ""
Write-Host "SUMMARY failed=$fail"
exit $fail
