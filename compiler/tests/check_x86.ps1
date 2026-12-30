# Differential check of the unfinished i686 backend against the ARMv7 backend.
# Both lower the same MIR through the same runtime, so a program that the ARMv7
# image runs must behave identically as i686. Images are static Linux builds run
# in WSL: i686 natively, ARMv7 under qemu-arm-static.
#
#   powershell -ExecutionPolicy Bypass -File compiler\tests\check_x86.ps1 -Daomai <daomai.exe> -Work <empty dir>
param(
    [string]$Daomai = "daomai",
    [Parameter(Mandatory = $true)][string]$Work,
    [string]$Filter = "*",
    [int]$Jobs = 16
)
$ErrorActionPreference = "Stop"
$root = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$tests = $PSScriptRoot
New-Item -ItemType Directory -Force $Work | Out-Null
$Work = (Resolve-Path $Work).Path

$folders = "compiler", "compiler/native", "compiler/pipeline", "compiler/interp", "compiler/runtime",
    "compiler/modules/tigr_pe", "compiler/modules/tigr_bytesutil", "compiler/modules/tigr_sha256"
$paths = @()
foreach ($folder in $folders) { $paths += "--path"; $paths += (Join-Path $root $folder) }
foreach ($driver in "x86_driver", "armv7_ssa_driver") {
    & $Daomai build (Join-Path $tests "$driver.tg") @paths -o (Join-Path $Work "$driver.exe")
    if ($LASTEXITCODE -ne 0) { throw "cannot build $driver" }
}

$programs = @(Get-ChildItem $tests -Filter *.tg |
    Where-Object { ($_.Name -like "win_test_*" -or $_.Name -like "arm*_probe.tg") -and $_.BaseName -like $Filter })
$build = {
    param($files, $work, $compiler)
    foreach ($file in $files) {
        $name = [IO.Path]::GetFileNameWithoutExtension($file)
        $x86 = & "$work\x86_driver.exe" "--path=$compiler" $file "$work\$name.x86" linux
        if ($LASTEXITCODE -ne 0) { "SKIP $name $($x86 | Select-Object -Last 1)"; continue }
        $arm = & "$work\armv7_ssa_driver.exe" "--path=$compiler" $file "$work\$name.arm" linux
        if ($LASTEXITCODE -ne 0) { "SKIP $name (ARMv7) $($arm | Select-Object -Last 1)"; continue }
        "BUILT $name"
    }
}
$running = @()
for ($j = 0; $j -lt $Jobs; $j++) {
    $slice = @()
    for ($i = $j; $i -lt $programs.Count; $i += $Jobs) { $slice += $programs[$i].FullName }
    $running += Start-Job -ScriptBlock $build -ArgumentList $slice, $Work, (Join-Path $root "compiler")
}
$results = @($running | Wait-Job | Receive-Job)
$running | Remove-Job
$built = @($results | Where-Object { $_ -like "BUILT *" } | ForEach-Object { $_.Substring(6) } | Sort-Object)
$skipped = @($results | Where-Object { $_ -like "SKIP *" })
Set-Content -Encoding ascii (Join-Path $Work "skipped.txt") ($skipped | Sort-Object)

# Each image runs in its own empty directory so file probes cannot collide.
$script = @'
cd "$1"
while read -r name; do
    for arch in x86 arm; do
        rm -rf "run/$arch"; mkdir -p "run/$arch"
        if [ "$arch" = arm ]; then runner=qemu-arm-static; else runner=; fi
        (cd "run/$arch" && timeout 20 $runner "../../$name.$arch" one "two words" >"../../$name.$arch.out" 2>"../../$name.$arch.err"; echo $? >"../../$name.$arch.rc") </dev/null
    done
    # qemu and timeout report a crashing guest on stderr themselves.
    sed -i '/^qemu: /d;/^timeout: /d' "$name.x86.err" "$name.arm.err"
    if [ "$(cat "$name.arm.rc")" = 124 ]; then
        echo "UNCHECKED $name x86=$(cat "$name.x86.rc") (qemu exceeded the time limit)"
    elif cmp -s "$name.x86.rc" "$name.arm.rc" && cmp -s "$name.x86.out" "$name.arm.out" && cmp -s "$name.x86.err" "$name.arm.err"; then
        echo "SAME $name $(cat "$name.x86.rc")"
    else
        echo "DIFFERENT $name x86=$(cat "$name.x86.rc") arm=$(cat "$name.arm.rc")"
    fi
done <built.txt
'@
[IO.File]::WriteAllText((Join-Path $Work "run.sh"), $script.Replace("`r`n", "`n"))
[IO.File]::WriteAllText((Join-Path $Work "built.txt"), (($built -join "`n") + "`n"))
$unix = "/mnt/" + $Work.Substring(0, 1).ToLower() + $Work.Substring(2).Replace("\", "/")
$runs = @(wsl -e bash "$unix/run.sh" "$unix")
$different = @($runs | Where-Object { $_ -like "DIFFERENT *" })
$unchecked = @($runs | Where-Object { $_ -like "UNCHECKED *" })
$unchecked
$different
"programs $($programs.Count), built $($built.Count), skipped $($skipped.Count), same $($runs.Count - $different.Count - $unchecked.Count), different $($different.Count), unchecked $($unchecked.Count)"
if ($different.Count -ne 0 -or $built.Count -eq 0) { exit 1 }
