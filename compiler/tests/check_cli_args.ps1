param(
    [Parameter(Mandatory = $true)][string]$Compiler,
    [string]$LinuxCompiler = ""
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot "check_common.ps1")
$repo = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
$work = Join-Path $repo ".scratch\cli-args\windows"
New-Item -ItemType Directory -Force (Join-Path $work "Tigr-Graph") | Out-Null
Copy-Item -LiteralPath (Join-Path $PSScriptRoot "cli_args_probe.tg") -Destination (Join-Path $work "app.tg") -Force
$want = "ARG first argument`nARG second.tg"
function Check-Output([string]$exe, [string[]]$arguments) {
    $quoted = @($arguments | ForEach-Object { Quote-Arg $_ })
    $result = Invoke-Proc -Exe $exe -Arguments $quoted -WorkingDirectory $work -TimeoutSeconds 120
    if ($result.Code -ne 0 -or $result.Text.Replace("`r`n", "`n") -cne $want) {
        throw "application argument mismatch: exit=$($result.Code), output=$($result.Text)"
    }
}
Check-Output $Compiler @("run", "app.tg", "first argument", "second.tg")
Check-Output $Compiler @("app.tg", "first argument", "second.tg")
$build = Invoke-Proc -Exe $Compiler -Arguments @("build", "app.tg", "--no-cache", "-o", "app.exe") -WorkingDirectory $work
if ($build.Code -ne 0) { throw "CLI build failed: $($build.Text)" }
Check-Output (Join-Path $work "app.exe") @("first argument", "second.tg")
$graph = Invoke-Proc -Exe $Compiler -Arguments @("graph", "app.tg") -WorkingDirectory $work
if ($graph.Code -ne 0) { throw "CLI graph failed: $($graph.Text)" }
foreach ($name in @("nodes.bin", "edges.bin", "strings.bin", "graph.md")) {
    if ((Get-Item -LiteralPath (Join-Path $work "Tigr-Graph\$name")).Length -eq 0) { throw "empty graph artifact: $name" }
}
$module = Invoke-Proc -Exe $Compiler -Arguments @("module", "app.tg") -WorkingDirectory $work
if ($module.Code -ne 2 -or $module.Text -notmatch 'expected a version suffix' -or $module.Text -match 'ARG ') {
    throw "module source argument became shorthand: exit=$($module.Code), output=$($module.Text)"
}
Write-Host "CLI-ARGS-OK Windows"
if ($LinuxCompiler -ne "") {
    function Wsl-Path([string]$path) { return (& wsl.exe -e wslpath -u $path.Replace('\', '/')).Trim() }
    $linux = Wsl-Path (Resolve-Path -LiteralPath $LinuxCompiler).Path
    $script = Wsl-Path (Join-Path $PSScriptRoot "check_cli_args.sh")
    $fixture = Wsl-Path (Join-Path $PSScriptRoot "cli_args_probe.tg")
    $linuxWork = Wsl-Path (Join-Path $repo ".scratch\cli-args\linux")
    & wsl.exe -e sh $script $linux $fixture $linuxWork
    if ($LASTEXITCODE -ne 0) { throw "Linux CLI arguments failed: exit=$LASTEXITCODE" }
}
