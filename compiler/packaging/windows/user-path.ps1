param([Parameter(Mandatory)][ValidateSet('Add', 'Remove')][string] $Mode)

$ErrorActionPreference = 'Stop'
$key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
if (-not $key) { throw 'The user Environment registry key is missing.' }

try {
    $options = [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames
    $raw = [string] $key.GetValue('Path', '', $options)
    $kind = [Microsoft.Win32.RegistryValueKind]::ExpandString
    if ($key.GetValueNames() -contains 'Path') { $kind = $key.GetValueKind('Path') }
    $dir = [IO.Path]::GetFullPath($PSScriptRoot).TrimEnd('\')
    $marker = Join-Path $dir '.path-owned'
    $parts = [Collections.Generic.List[string]]::new()
    if ($raw -ne '') { $parts.AddRange($raw.Split(';')) }

    $position = -1
    for ($i = 0; $i -lt $parts.Count; $i++) {
        if ($parts[$i].Trim().Trim('"').TrimEnd('\') -ieq $dir) {
            $position = $i
            break
        }
    }

    if ($Mode -eq 'Add' -and $position -lt 0) {
        [IO.File]::WriteAllText($marker, $dir)
        try {
            $parts.Add($dir)
            $key.SetValue('Path', ($parts -join ';'), $kind)
        } catch {
            [IO.File]::Delete($marker)
            throw
        }
    }
    if ($Mode -eq 'Remove' -and [IO.File]::Exists($marker) -and [IO.File]::ReadAllText($marker) -ieq $dir) {
        if ($position -ge 0) {
            $parts.RemoveAt($position)
            $key.SetValue('Path', ($parts -join ';'), $kind)
        }
        [IO.File]::Delete($marker)
    }
} finally {
    $key.Dispose()
}
