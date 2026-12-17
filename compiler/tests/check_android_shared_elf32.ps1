param(
    [Parameter(Mandatory = $true)][string]$Path,
    [string[]]$ExpectedExport = @()
)

$bytes = [IO.File]::ReadAllBytes($Path)
function U16([int]$at) { return $bytes[$at] + ($bytes[$at + 1] -shl 8) }
function U32([int]$at) { return [uint64]$bytes[$at] + ([uint64]$bytes[$at + 1] -shl 8) + ([uint64]$bytes[$at + 2] -shl 16) + ([uint64]$bytes[$at + 3] -shl 24) }
function Require([bool]$condition, [string]$message) { if(-not $condition) { throw $message } }

Require ($bytes.Length -ge 52) "ELF is truncated"
Require (($bytes[0..3] -join ',') -eq '127,69,76,70') "missing ELF magic"
Require ($bytes[4] -eq 1 -and $bytes[5] -eq 1) "expected little-endian ELF32"
Require ((U16 16) -eq 3) "expected ET_DYN shared object"
Require ((U16 18) -eq 40) "expected EM_ARM"
Require ((U16 46) -eq 40) "expected ELF32 section header size"
$sectionOffset = [int](U32 32); $sectionCount = U16 48; $stringSection = U16 50
Require ($sectionOffset -gt 0 -and $sectionCount -ge 4 -and $stringSection -lt $sectionCount) "invalid ELF32 section header table"
$dynamicSection = $false
for($i = 0; $i -lt $sectionCount; $i++) {
    $sectionAt = $sectionOffset + $i * 40
    Require ($sectionAt + 40 -le $bytes.Length) "truncated ELF32 section header"
    if((U32 ($sectionAt + 4)) -eq 6) {
        $dynamicSection = $true
        $link = U32 ($sectionAt + 24)
        Require ($link -lt $sectionCount) "invalid ELF32 .dynamic link"
        Require ((U32 ($sectionOffset + [int]$link * 40 + 4)) -eq 3) "ELF32 .dynamic is not linked to .dynstr"
    }
}
Require $dynamicSection "missing ELF32 .dynamic section header"

$phoff = [int](U32 28); $phentsize = U16 42; $phnum = U16 44
$dynamicOffset = -1; $dynamicSize = 0
for($i = 0; $i -lt $phnum; $i++) {
    $at = $phoff + $i * $phentsize
    if((U32 $at) -eq 2) { $dynamicOffset = [int](U32 ($at + 4)); $dynamicSize = [int](U32 ($at + 16)); break }
}
Require ($dynamicOffset -ge 0) "missing PT_DYNAMIC"

$tags = @{}
for($at = $dynamicOffset; $at -lt $dynamicOffset + $dynamicSize; $at += 8) {
    $tag = [int64](U32 $at); $value = U32 ($at + 4)
    if($tag -eq 0) { break }
    $tags[$tag] = $value
}
Require ($tags.ContainsKey([int64]4) -and $tags.ContainsKey([int64]5) -and $tags.ContainsKey([int64]6) -and $tags.ContainsKey([int64]10) -and $tags.ContainsKey([int64]11)) "incomplete dynamic symbol tables"
Require ($tags.ContainsKey([int64]12) -and $tags.ContainsKey([int64]13)) "missing DT_INIT/DT_FINI lifecycle hooks"

$strtab = [int]$tags[[int64]5]; $strsz = [int]$tags[[int64]10]; $symtab = [int]$tags[[int64]6]; $syment = [int]$tags[[int64]11]
$chainCount = [int](U32 ([int]$tags[[int64]4] + 4)); $exports = @{}
for($i = 0; $i -lt $chainCount; $i++) {
    $at = $symtab + $i * $syment; if($at + 16 -gt $bytes.Length) { break }
    $nameAt = $strtab + [int](U32 $at)
    if($nameAt -ge $strtab -and $nameAt -lt ($strtab + $strsz)) {
        $end = $nameAt; while($end -lt $strtab + $strsz -and $bytes[$end] -ne 0) { $end++ }
        $name = [Text.Encoding]::ASCII.GetString($bytes, $nameAt, $end - $nameAt)
        if(($name -ne '') -and ($bytes[$at + 12] -eq 18) -and ((U16 ($at + 14)) -ne 0)) { $exports[$name] = U32 ($at + 4) }
    }
}
foreach($name in $ExpectedExport) { Require ($exports.ContainsKey($name) -and $exports[$name] -ne 0) "missing exported symbol: $name" }
Write-Output ("ANDROID-SHARED-ELF OK class=ELF32 type=ET_DYN machine=EM_ARM exports=" + ($exports.Keys -join ','))
