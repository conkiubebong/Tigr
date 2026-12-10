param([Parameter(Mandatory = $true)][string]$Compiler)

$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'check_common.ps1')
Initialize-Tmp
$Compiler = (Resolve-Path -LiteralPath $Compiler).Path
$repo = Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent
$out = Join-Path $repo '.scratch\tco-tests'
New-Item -ItemType Directory -Path $out -Force | Out-Null

function Test-TcoImage(
    [string]$Fixture, [string]$Function, [bool]$Disabled, [bool]$ExpectCall,
    [int]$ExitCode, [string]$OutputPattern
) {
    $source = Join-Path $PSScriptRoot "$Fixture.tg"
    $exe = Join-Path $out "$Function-$Disabled.exe"
    $argsList = @((Quote-Arg $source), '-o', (Quote-Arg $exe), '--backend=ssa', "--ssa-dump=$Function")
    if ($Disabled) { $argsList += '--ssa-no-tco' }
    $build = Invoke-Proc -Exe $Compiler -Arguments $argsList
    $built = [regex]::Match($build.Text, "(?ms)^ssa ${Function} \(as built\):(.*?)^ssa ${Function} \(optimised\):")
    if ($build.Code -ne 0 -or -not $built.Success -or $build.Text -match "(?m)^ssa ${Function}: left to the stack back end") {
        throw "$Function did not compile through SSA: $($build.Text)"
    }
    $hasCall = $built.Groups[1].Value -match "(?m)^\s+v\d+:[^\r\n]+ = call ${Function}\("
    if ($hasCall -ne $ExpectCall) { throw "Unexpected recursive call state in the SSA for $Function" }
    $run = Invoke-Proc -Exe $exe -TimeoutSeconds 60
    if ($run.Code -ne $ExitCode -or $run.Text.Trim() -notmatch $OutputPattern) {
        throw "$Function (TCO disabled=$Disabled) exited $($run.Code): $($run.Text)"
    }
    Write-Output "$Function disabled=$Disabled call=$hasCall exit=$($run.Code)"
    Write-Output $run.Text.Trim()
}

Test-TcoImage deep sum_to $false $false 0 '^2000001000000\r?\n7$'
Test-TcoImage deep countdown $false $false 0 '^2000001000000\r?\n7$'
Test-TcoImage deep sum_to $true $true 70 '(?i)(stack|recursion)'
$cleanup = '^base\r?\ndrop 1\r?\ndrop 2\r?\ndrop 3\r?\n42\r?\nfinally 1\r?\nfinally 2\r?\nfinally 3\r?\n13$'
Test-TcoImage cleanup drop_on_return $false $true 0 $cleanup
Test-TcoImage cleanup finally_on_return $false $true 0 $cleanup
Write-Output 'TCO: PASS (5 cases)'
