# Build the release ZIP of a Tigr module, byte for byte the same on every machine.
#
#   pwsh pack-module.ps1 -Repo <folder> [-Rev HEAD] [-Out file.zip] [-Tag vX.Y.Z] [-CheckOnly]
#
# The ZIP holds the files that are committed at <Rev> except tests, plans and update.json, stored without
# compression, sorted by name, with a fixed timestamp. Contents are read from the committed blobs, so
# line-ending settings and the commit time do not change the result.
#
# With -Tag it also checks that update.json at that revision describes exactly this ZIP (name, latest, url,
# sha256) and that README, license, tests and every declared import are present. -CheckOnly runs the layout
# checks without a tag. The SHA-256 of the ZIP is printed last as `sha256=<hex>`. Exit status 1 on any failure.

param([string]$Repo = '.', [string]$Rev = 'HEAD', [string]$Out = '', [string]$Tag = '', [switch]$CheckOnly, [string]$Git = 'git')

$ErrorActionPreference = 'Stop'
# Root-level docs (README.md, MODULE_MAP.md, LICENSE*) are for GitHub only and must NOT go
# into the ZIP: when multiple modules are installed they all extract to the same modules/ folder
# and identical root filenames overwrite each other. Each module keeps its LICENSE and
# MODULE_MAP.md *inside* the import subfolder (e.g. tigr_example/LICENSE).
$Skip = '^(tests/|planning/|work/)|^(update\.json|\.gitignore|\.gitattributes|MODULE_MAP\.md)$|^\.github/'
$Utf8 = New-Object Text.UTF8Encoding $false

function Fail([string]$Message) { [Console]::Error.WriteLine("module check failed: $Message"); exit 1 }

if (-not ('TigrZip' -as [type])) {
    Add-Type -Language CSharp -TypeDefinition @'
using System; using System.IO; using System.Text;
public static class TigrZip {
    static readonly uint[] Table = Make();
    static uint[] Make() { var t = new uint[256]; for (uint i = 0; i < 256; i++) { uint c = i; for (int k = 0; k < 8; k++) c = (c & 1) != 0 ? 0xEDB88320u ^ (c >> 1) : c >> 1; t[i] = c; } return t; }
    public static uint Crc(byte[] d) { uint c = 0xFFFFFFFFu; foreach (var b in d) c = Table[(c ^ b) & 0xFF] ^ (c >> 8); return c ^ 0xFFFFFFFFu; }
    public static byte[] Build(string[] names, byte[][] data) {
        var ms = new MemoryStream(); var w = new BinaryWriter(ms);
        var offsets = new long[names.Length]; var crcs = new uint[names.Length]; var raw = new byte[names.Length][];
        for (int i = 0; i < names.Length; i++) {
            raw[i] = Encoding.UTF8.GetBytes(names[i]); offsets[i] = ms.Position; crcs[i] = Crc(data[i]);
            w.Write(0x04034b50u); w.Write((ushort)20); w.Write((ushort)0x0800); w.Write((ushort)0); w.Write((ushort)0); w.Write((ushort)0x21);
            w.Write(crcs[i]); w.Write((uint)data[i].Length); w.Write((uint)data[i].Length); w.Write((ushort)raw[i].Length); w.Write((ushort)0);
            w.Write(raw[i]); w.Write(data[i]);
        }
        long cd = ms.Position;
        for (int i = 0; i < names.Length; i++) {
            w.Write(0x02014b50u); w.Write((ushort)0x031E); w.Write((ushort)20); w.Write((ushort)0x0800); w.Write((ushort)0); w.Write((ushort)0); w.Write((ushort)0x21);
            w.Write(crcs[i]); w.Write((uint)data[i].Length); w.Write((uint)data[i].Length); w.Write((ushort)raw[i].Length);
            w.Write((ushort)0); w.Write((ushort)0); w.Write((ushort)0); w.Write((ushort)0); w.Write(0x81A40000u); w.Write((uint)offsets[i]); w.Write(raw[i]);
        }
        long size = ms.Position - cd;
        w.Write(0x06054b50u); w.Write((ushort)0); w.Write((ushort)0); w.Write((ushort)names.Length); w.Write((ushort)names.Length); w.Write((uint)size); w.Write((uint)cd); w.Write((ushort)0);
        return ms.ToArray();
    }
}
'@
}

function Invoke-GitBytes([string[]]$Arguments) {
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = $Git
    $info.Arguments = (@('-C', "`"$Repo`"", '-c', 'core.autocrlf=false') + ($Arguments | ForEach-Object { if ($_ -match '[\s"]') { '"' + $_.Replace('"', '\"') + '"' } else { $_ } })) -join ' '
    $info.UseShellExecute = $false; $info.RedirectStandardOutput = $true; $info.RedirectStandardError = $true
    $process = [Diagnostics.Process]::Start($info)
    $buffer = New-Object IO.MemoryStream
    $errors = $process.StandardError.ReadToEndAsync()
    $process.StandardOutput.BaseStream.CopyTo($buffer)
    $process.WaitForExit()
    if ($process.ExitCode -ne 0) { Fail ("git $($Arguments[0]) failed: " + $errors.Result.Trim()) }
    return , $buffer.ToArray()
}
function Get-GitText([string[]]$Arguments) { $Utf8.GetString((Invoke-GitBytes $Arguments)) }

$Repo = (Resolve-Path $Repo).Path
$name = if ($env:GITHUB_REPOSITORY) { $env:GITHUB_REPOSITORY.Split('/')[1] } else { Split-Path $Repo -Leaf }
$tracked = @((Get-GitText @('ls-tree', '-r', '--name-only', $Rev)) -split "`n" | Where-Object { $_ })
$files = [string[]]@($tracked | Where-Object { $_ -notmatch $Skip })
[Array]::Sort($files, [StringComparer]::Ordinal)

# Layout checks that hold for every module
if ($tracked -notcontains 'README.md') { Fail 'README.md is not committed' }
# MODULE_MAP.md must exist either at root (legacy) or inside the import subfolder
if ($tracked -notcontains 'MODULE_MAP.md' -and -not ($tracked | Where-Object { $_ -like '*/MODULE_MAP.md' })) { Fail 'MODULE_MAP.md is not committed (at root or in import subfolder)' }
# LICENSE must exist either at root (legacy) or inside the import subfolder
if (-not ($tracked | Where-Object { $_ -like 'LICENSE*' -or $_ -like '*/LICENSE*' })) { Fail 'no LICENSE file is committed (at root or in import subfolder)' }
if (-not ($tracked | Where-Object { $_ -like 'tests/*' -and $_ -notlike '*.gitkeep' })) { Fail 'tests/ has no test file' }
if ($tracked -notcontains 'update.json') { Fail 'update.json is not committed' }
$update = Get-GitText @('show', "${Rev}:update.json") | ConvertFrom-Json
if ($update.name -ne $name) { Fail "update.json name is '$($update.name)', the repository is '$name'" }
$primaryImport = @($update.imports)[0]
foreach ($import in @($update.imports)) {
    # Accept: <import>.tg at root, <import>/__init__.tg, or <primary>/<import>.tg (new multi-import layout)
    if ($files -notcontains "$import.tg" -and $files -notcontains "$import/__init__.tg" -and $files -notcontains "$primaryImport/$import.tg") {
        Fail "import '$import' has neither $import.tg nor $import/__init__.tg nor $primaryImport/$import.tg"
    }
}
if (@($update.imports).Count -eq 0) { Fail 'update.json has no imports' }
foreach ($file in $tracked) {
    if ($file -match '(?i)\.(jks|pass|key|pem|pfx|keystore|p12)$|(^|/)\.env') { Fail "$file looks like a secret" }
}
if ($CheckOnly) { 'layout ok'; exit 0 }

$blobs = New-Object 'byte[][]' $files.Count
for ($i = 0; $i -lt $files.Count; $i++) { $blobs[$i] = Invoke-GitBytes @('cat-file', 'blob', "${Rev}:$($files[$i])") }

# If no root-level LICENSE file is committed, inject a copy from the import subfolder
# so that daomai's root-license check passes. The subfolder copy remains for per-module
# attribution after installation.
if (-not ($files | Where-Object { $_ -like 'LICENSE*' -and $_ -notlike '*/*' })) {
    $subLicense = $files | Where-Object { $_ -like '*/LICENSE*' } | Select-Object -First 1
    if ($subLicense) {
        $rootName = [IO.Path]::GetFileName($subLicense)
        if ($files -notcontains $rootName) {
            $srcIdx = [Array]::IndexOf($files, $subLicense)
            $insertIdx = [Array]::BinarySearch($files, $rootName, [StringComparer]::Ordinal)
            if ($insertIdx -lt 0) { $insertIdx = -($insertIdx + 1) }
            $filesList = [System.Collections.Generic.List[string]]$files
            $blobsList = [System.Collections.Generic.List[byte[]]]$blobs
            $filesList.Insert($insertIdx, $rootName)
            $blobsList.Insert($insertIdx, $blobs[$srcIdx])
            $files = $filesList.ToArray()
            $blobs = $blobsList.ToArray()
        }
    }
}
$bytes = [TigrZip]::Build($files, $blobs)
$digest = ([BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($bytes)) -replace '-', '').ToLower()
if ($Out) { [IO.File]::WriteAllBytes($Out, $bytes) }

if ($Tag) {
    if ($Tag -notmatch '^v\d+\.\d+\.\d+$') { Fail "tag '$Tag' is not vX.Y.Z" }
    if ($update.latest -ne $Tag) { Fail "update.json latest is '$($update.latest)', the tag is $Tag" }
    $entry = $update.versions.$Tag
    if (-not $entry) { Fail "update.json has no entry for $Tag" }
    $url = "https://github.com/$($env:GITHUB_REPOSITORY)/releases/download/$Tag/$name-$Tag.zip"
    if ($env:GITHUB_REPOSITORY -and $entry.url -ne $url) { Fail "update.json url is '$($entry.url)', expected $url" }
    if ($entry.sha256 -ne $digest) { Fail "update.json sha256 is $($entry.sha256) but the ZIP built from this tag is $digest. Run the release tool again so update.json is generated from the same files." }
    if (@($update.verified_targets).Count -eq 0) { Fail 'verified_targets is empty' }
    if ($null -eq $entry.dependencies) { Fail "$Tag has no dependencies object" }
}
"files=$($files.Count) bytes=$($bytes.Length)"
"sha256=$digest"
exit 0
