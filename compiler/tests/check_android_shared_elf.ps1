param(
    [Parameter(Mandatory = $true)][string]$Path,
    [string[]]$ExpectedExport = @(),
    [int]$ExpectedMachine = 183,
    [string]$ExpectedMachineName = "EM_AARCH64"
)

$bytes = [IO.File]::ReadAllBytes($Path)
function U16([int]$at) { return $bytes[$at] + ($bytes[$at + 1] -shl 8) }
function U32([int]$at) { return [uint64]$bytes[$at] + ([uint64]$bytes[$at + 1] -shl 8) + ([uint64]$bytes[$at + 2] -shl 16) + ([uint64]$bytes[$at + 3] -shl 24) }
function U64([int]$at) {
    $value = [uint64]0
    for($i = 0; $i -lt 8; $i++) { $value = $value -bor ([uint64]$bytes[$at + $i] -shl (8 * $i)) }
    return $value
}
function Require([bool]$condition, [string]$message) { if(-not $condition) { throw $message } }

Require ($bytes.Length -ge 64) "ELF is truncated"
Require (($bytes[0..3] -join ',') -eq '127,69,76,70') "missing ELF magic"
Require ($bytes[4] -eq 2 -and $bytes[5] -eq 1) "expected little-endian ELF64"
Require ((U16 16) -eq 3) "expected ET_DYN shared object"
Require ((U16 18) -eq $ExpectedMachine) ("expected " + $ExpectedMachineName)
Require ((U16 58) -eq 64) "expected ELF64 section header size"
$sectionOffset = [int](U64 40); $sectionCount = U16 60; $stringSection = U16 62
Require ($sectionOffset -gt 0 -and $sectionCount -ge 4 -and $stringSection -lt $sectionCount) "invalid ELF64 section header table"
$dynamicSection = $false
for($i = 0; $i -lt $sectionCount; $i++) {
    $sectionAt = $sectionOffset + $i * 64
    Require ($sectionAt + 64 -le $bytes.Length) "truncated ELF64 section header"
    if((U32 ($sectionAt + 4)) -eq 6) {
        $dynamicSection = $true
        $link = U32 ($sectionAt + 40)
        Require ($link -lt $sectionCount) "invalid ELF64 .dynamic link"
        Require ((U32 ($sectionOffset + [int]$link * 64 + 4)) -eq 3) "ELF64 .dynamic is not linked to .dynstr"
    }
}
Require $dynamicSection "missing ELF64 .dynamic section header"

$phoff = [int](U64 32); $phentsize = U16 54; $phnum = U16 56
Require ($phentsize -eq 56 -and $phoff -ge 64 -and $phoff + $phnum * $phentsize -le $bytes.Length) "invalid ELF64 program header table"
$pageSize = 16384
$previousMemoryEnd = 0
$previousFileEnd = 0
$loadPermissions = 0
$dynamicOffset = -1; $dynamicSize = 0
for($i = 0; $i -lt $phnum; $i++) {
    $at = $phoff + $i * $phentsize
    $type = U32 $at
    if($type -eq 1) {
        $flags = U32 ($at + 4)
        $offset = U64 ($at + 8)
        $address = U64 ($at + 16)
        $fileSize = U64 ($at + 32)
        $memorySize = U64 ($at + 40)
        $alignment = U64 ($at + 48)
        Require ($alignment -ge $pageSize -and ($alignment -band ($alignment - 1)) -eq 0) "PT_LOAD $i needs a power-of-two alignment of at least 16 KiB"
        Require (($offset % $alignment) -eq ($address % $alignment)) "PT_LOAD $i file offset and virtual address are incongruent"
        Require ($fileSize -le $memorySize -and $offset -le $bytes.Length -and $fileSize -le $bytes.Length - $offset) "PT_LOAD $i has an invalid file range"
        Require (($flags -band 3) -ne 3) "PT_LOAD $i is both writable and executable"
        Require ($address - ($address % $pageSize) -ge $previousMemoryEnd) "PT_LOAD $i shares a 16 KiB virtual page with an earlier segment"
        Require ($offset - ($offset % $pageSize) -ge $previousFileEnd) "PT_LOAD $i shares a 16 KiB file page with an earlier segment"
        $previousMemoryEnd = $address + $memorySize
        $previousFileEnd = $offset + $fileSize
        $loadPermissions = $loadPermissions -bor ($flags -band 3)
    } elseif($type -eq 2) {
        $dynamicOffset = [int](U64 ($at + 8))
        $dynamicSize = [int](U64 ($at + 32))
    }
}
Require ($loadPermissions -eq 3) "expected separate executable and writable PT_LOAD segments"
Require ($dynamicOffset -ge 0) "missing PT_DYNAMIC"

$tags = @{}
for($at = $dynamicOffset; $at -lt $dynamicOffset + $dynamicSize; $at += 16) {
    $tag = [int64](U64 $at); $value = U64 ($at + 8)
    if($tag -eq 0) { break }
    $tags[$tag] = $value
}
Require ($tags.ContainsKey([int64]4) -and $tags.ContainsKey([int64]5) -and $tags.ContainsKey([int64]6) -and $tags.ContainsKey([int64]10) -and $tags.ContainsKey([int64]11)) "incomplete dynamic symbol tables"
Require ($tags.ContainsKey([int64]12) -and $tags.ContainsKey([int64]13)) "missing DT_INIT/DT_FINI lifecycle hooks"

$strtab = [int]$tags[[int64]5]; $strsz = [int]$tags[[int64]10]; $symtab = [int]$tags[[int64]6]; $syment = [int]$tags[[int64]11]
$chainCount = [int](U32 ([int]$tags[[int64]4] + 4)); $exports = @{}
for($i = 0; $i -lt $chainCount; $i++) {
    $at = $symtab + $i * $syment; if($at + 24 -gt $bytes.Length) { break }
    $nameAt = $strtab + [int](U32 $at)
    if($nameAt -ge $strtab) {
        if($nameAt -ge ($strtab + $strsz)) { continue }
        $end = $nameAt; while($end -lt $strtab + $strsz -and $bytes[$end] -ne 0) { $end++ }
        $name = [Text.Encoding]::ASCII.GetString($bytes, $nameAt, $end - $nameAt)
        if(($name -ne '') -and ((U16 ($at + 6)) -eq 1)) { $exports[$name] = U64 ($at + 8) }
    }
}
foreach($name in $ExpectedExport) { Require ($exports.ContainsKey($name) -and $exports[$name] -ne 0) "missing exported symbol: $name" }
Write-Output ("ANDROID-SHARED-ELF OK type=ET_DYN machine=" + $ExpectedMachineName + " exports=" + ($exports.Keys -join ','))
