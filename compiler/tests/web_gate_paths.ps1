function Get-WebModuleArgs([string[]]$DefaultRoots) {
    $roots = $DefaultRoots
    if ($env:TIGR_WEB_LOCK_ROOTS) {
        $roots = foreach ($root in $env:TIGR_WEB_LOCK_ROOTS.Split([IO.Path]::PathSeparator)) {
            (Resolve-Path -LiteralPath $root -ErrorAction Stop).Path
        }
    }
    foreach ($root in $roots) {
        '--path'
        $root
    }
}

function Get-WebFixturePath([string]$ModuleRoot, [string]$Name) {
    $root = $ModuleRoot
    if ($env:TIGR_WEB_FIXTURES) {
        $root = $env:TIGR_WEB_FIXTURES
    }
    Join-Path $root $Name
}
