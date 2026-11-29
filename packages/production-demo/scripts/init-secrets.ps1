$ErrorActionPreference = 'Stop'

$demoDirectory = Split-Path -Parent $PSScriptRoot
$secretDirectory = Join-Path $demoDirectory 'secrets'
$environmentFile = Join-Path $demoDirectory '.env'
$environmentExample = Join-Path $demoDirectory '.env.example'
$secretNames = @(
    'laravel_app_key',
    'mkap_master_key',
    'mkap_export_wrapping_key',
    'mysql_root_password',
    'mysql_bootstrap_password',
    'mysql_runtime_password',
    'redis_password'
)

New-Item -ItemType Directory -Force -Path $secretDirectory | Out-Null
$existing = @($secretNames | Where-Object { Test-Path (Join-Path $secretDirectory $_) })
if ($existing.Count -gt 0 -and $existing.Count -ne $secretNames.Count) {
    throw 'The secrets directory is incomplete. Restore the missing secret files or move this directory aside before initializing.'
}

if ($existing.Count -eq 0) {
    foreach ($name in $secretNames) {
        $bytes = New-Object byte[] 32
        $generator = [Security.Cryptography.RandomNumberGenerator]::Create()
        try {
            $generator.GetBytes($bytes)
        }
        finally {
            $generator.Dispose()
        }

        if ($name -eq 'laravel_app_key') {
            $value = 'base64:' + [Convert]::ToBase64String($bytes)
        }
        else {
            $value = ([BitConverter]::ToString($bytes)).Replace('-', '').ToLowerInvariant()
        }

        $path = Join-Path $secretDirectory $name
        [IO.File]::WriteAllText($path, $value + "`n", [Text.Encoding]::ASCII)
    }

    $identity = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    & icacls.exe $secretDirectory /inheritance:r /grant:r "$($identity):(OI)(CI)F" | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw 'Could not restrict access to the generated secrets directory.'
    }
    foreach ($name in $secretNames) {
        & icacls.exe (Join-Path $secretDirectory $name) /inheritance:r /grant:r "$($identity):F" | Out-Null
        if ($LASTEXITCODE -ne 0) {
            throw 'Could not restrict access to a generated secret file.'
        }
    }

    Write-Output 'Generated local-only secrets. Back them up securely; do not commit them.'
}
else {
    Write-Output 'Complete secret set already exists; left unchanged.'
}

if (-not (Test-Path $environmentFile)) {
    Copy-Item -LiteralPath $environmentExample -Destination $environmentFile
    Write-Output 'Created the non-secret .env configuration from .env.example.'
}
