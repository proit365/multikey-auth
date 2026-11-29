param(
    [switch]$SkipBuild
)

$ErrorActionPreference = 'Stop'

$demoDirectory = Split-Path -Parent $PSScriptRoot
$composeFile = Join-Path $demoDirectory 'compose.yaml'
$multiComposeFile = Join-Path $demoDirectory 'compose.multi.yaml'
$environmentFile = Join-Path $demoDirectory '.env'
$secretDirectory = Join-Path $demoDirectory 'secrets'
$projectName = 'mkap-validation-' + [Guid]::NewGuid().ToString('N').Substring(0, 10)
$projectStarted = $false

if (-not (Test-Path $environmentFile)) {
    throw 'Missing .env. Run .\scripts\init-secrets.ps1 first.'
}
if (-not (Test-Path (Join-Path $secretDirectory 'mkap_master_key'))) {
    throw 'Missing generated secret files. Run .\scripts\init-secrets.ps1 first.'
}

function Invoke-Compose {
    param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Arguments)

    $previousErrorActionPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = & docker compose --project-name $projectName --env-file $environmentFile -f $composeFile @Arguments 2>&1
        $exitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousErrorActionPreference
    }
    $output | ForEach-Object { Write-Output $_ }
    if ($exitCode -ne 0) {
        throw "Docker Compose command failed: docker compose $($Arguments -join ' ')"
    }
}

function Get-ComposeOutput {
    param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Arguments)

    $previousErrorActionPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = & docker compose --project-name $projectName --env-file $environmentFile -f $composeFile @Arguments 2>&1
        $exitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousErrorActionPreference
    }
    if ($exitCode -ne 0) {
        throw "Docker Compose command failed: docker compose $($Arguments -join ' ')"
    }
    return $output
}

function Invoke-MultiCompose {
    param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Arguments)

    $previousErrorActionPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = & docker compose --project-name $projectName --env-file $environmentFile -f $composeFile -f $multiComposeFile @Arguments 2>&1
        $exitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousErrorActionPreference
    }
    $output | ForEach-Object { Write-Output $_ }
    if ($exitCode -ne 0) {
        throw "Docker Compose multi-instance command failed: docker compose $($Arguments -join ' ')"
    }
}

function Wait-ServiceHealthy {
    param([string]$ServiceName, [int]$TimeoutSeconds = 120)

    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    do {
        $ids = @(Get-ComposeOutput ps -q $ServiceName | Where-Object { $_ })
        if ($ids.Count -gt 0) {
            $allHealthy = $true
            foreach ($id in $ids) {
                $status = & docker inspect --format '{{.State.Health.Status}}' $id
                if ($LASTEXITCODE -ne 0 -or $status.Trim() -ne 'healthy') {
                    $allHealthy = $false
                    break
                }
            }
            if ($allHealthy) {
                return
            }
        }
        Start-Sleep -Seconds 2
    } while ((Get-Date) -lt $deadline)

    throw "Service '$ServiceName' did not become healthy in time."
}

function Invoke-ClientPhase {
    param([string]$Phase)
    Invoke-Compose exec -T client node validate.js $Phase
}

function Read-ClientState {
    $json = Get-ComposeOutput exec -T client node --eval "process.stdout.write(require('fs').readFileSync(process.env.MKAP_VALIDATION_STATE,'utf8'))"
    return ($json -join "`n" | ConvertFrom-Json)
}

try {
    $upArguments = @('up', '-d')
    if (-not $SkipBuild) {
        $upArguments += '--build'
    }
    $projectStarted = $true
    Invoke-Compose @upArguments
    Wait-ServiceHealthy database
    Wait-ServiceHealthy redis
    Wait-ServiceHealthy app
    Wait-ServiceHealthy nginx
    Wait-ServiceHealthy proxy

    $nonRootUsers = @(
        @{ Service = 'database'; Expected = '999' },
        @{ Service = 'redis'; Expected = '999' },
        @{ Service = 'app'; Expected = '33' },
        @{ Service = 'nginx'; Expected = '101' },
        @{ Service = 'proxy'; Expected = '1000' },
        @{ Service = 'client'; Expected = '33' }
    )
    foreach ($entry in $nonRootUsers) {
        $uid = (Get-ComposeOutput exec -T $entry.Service id -u | Out-String).Trim()
        if ($uid -ne $entry.Expected) {
            throw "Service '$($entry.Service)' is not running with its expected non-root UID."
        }
    }
    $httpBinding = (Get-ComposeOutput port proxy 8080 | Out-String).Trim()
    $httpsBinding = (Get-ComposeOutput port proxy 8443 | Out-String).Trim()
    if ($httpBinding -notmatch '^127\.0\.0\.1:8080$' -or $httpsBinding -notmatch '^127\.0\.0\.1:8443$') {
        throw 'Caddy ports are not restricted to loopback.'
    }
    foreach ($service in @('database', 'redis', 'app', 'nginx')) {
        $serviceId = (Get-ComposeOutput ps -q $service | Select-Object -First 1).Trim()
        $bindings = (& docker inspect --format '{{json .HostConfig.PortBindings}}' $serviceId).Trim()
        if ($LASTEXITCODE -ne 0 -or ($bindings -ne 'null' -and $bindings -ne '{}')) {
            throw "Service '$service' unexpectedly publishes a host port."
        }
    }
    $runtimeUser = (Get-ComposeOutput exec -T database printenv MYSQL_RUNTIME_USERNAME | Out-String).Trim()
    if ($runtimeUser -notmatch '^[a-zA-Z0-9_]+$') {
        throw 'Configured MySQL runtime username contains unsupported characters.'
    }
    $showGrants = "SHOW GRANTS FOR '$runtimeUser'@'%'"
    $showGrantsBase64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($showGrants))
    $grantCommand = 'MYSQL_PWD=$(cat /run/secrets/mysql_root_password); export MYSQL_PWD; printf "%s" "' + $showGrantsBase64 + '" | base64 -d | mysql --protocol=socket -uroot --batch --skip-column-names'
    $grants = (Get-ComposeOutput exec -T database sh -ec $grantCommand | Out-String)
    if ($grants -notmatch 'GRANT SELECT, INSERT, UPDATE, DELETE' -or $grants -match 'ALL PRIVILEGES') {
        throw 'MySQL runtime account does not have the expected scoped data-only grants.'
    }
    Write-Output 'PASS application services run as non-root users and the runtime DB role is DML-only.'
    Write-Output 'PASS only loopback proxy ports are published.'

    Invoke-ClientPhase 'before'

    Invoke-Compose restart app
    Wait-ServiceHealthy app
    Invoke-ClientPhase 'replay-after-restart'
    Invoke-Compose exec -T app sh -ec 'test -s /var/lib/mkap-exports/client-export.protected.json'
    Write-Output 'PASS protected export remained on the persistent shared volume after app restart.'

    $previousErrorActionPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $scaleOutput = & docker compose --project-name $projectName --env-file $environmentFile -f $composeFile -f $multiComposeFile up --detach app 2>&1
        $scaleExitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousErrorActionPreference
    }
    $scaleOutput | ForEach-Object { Write-Output $_ }
    if ($scaleExitCode -ne 0) {
        throw 'Docker Compose multi-instance scale-up failed.'
    }
    Wait-ServiceHealthy app
    $appIds = @(Get-ComposeOutput ps -q app | Where-Object { $_ })
    if ($appIds.Count -ne 2) {
        throw "Expected two app containers after scaling; found $($appIds.Count)."
    }
    Start-Sleep -Seconds 6
    $clearRateKey = 'REDISCLI_AUTH=$(cat /run/secrets/redis_password); export REDISCLI_AUTH; redis-cli FLUSHDB'
    Get-ComposeOutput exec -T redis sh -ec $clearRateKey | Out-Null
    Invoke-ClientPhase 'multi-instance'

    $appNetworkAddresses = @()
    foreach ($id in $appIds) {
        $inspectionOutput = & docker inspect $id
        if ($LASTEXITCODE -ne 0) {
            throw 'Could not inspect a multi-instance app container.'
        }
        $inspection = ($inspectionOutput -join "`n" | ConvertFrom-Json)[0]
        $appNetwork = $inspection.NetworkSettings.Networks.PSObject.Properties |
            Where-Object { $_.Name -match '_app$' } |
            Select-Object -First 1
        if (-not $appNetwork) {
            throw 'Could not find the shared application network for an app container.'
        }
        $appNetworkAddresses += [string]$appNetwork.Value.IPAddress
    }
    $appNetworkAddresses = @($appNetworkAddresses | Sort-Object -Unique)
    if ($appNetworkAddresses.Count -ne 2) {
        throw 'The two app instances do not have distinct application-network addresses.'
    }
    $nginxLogs = (Get-ComposeOutput logs --no-color nginx | Out-String)
    $unobservedAddresses = @(
        $appNetworkAddresses | Where-Object {
            $nginxLogs -notmatch [regex]::Escape($_ + ':9000')
        }
    )
    if ($unobservedAddresses.Count -gt 0) {
        throw "Nginx did not route requests to both app instances; not observed: $($unobservedAddresses -join ', ')."
    }
    Write-Output 'PASS Nginx routed requests to both app instances.'

    $state = Read-ClientState
    $sourceInstance = [string]$state.successInstance
    $sourceContainer = $null
    foreach ($id in $appIds) {
        $hostname = (& docker inspect --format '{{.Config.Hostname}}' $id).Trim()
        if ($hostname -eq $sourceInstance) {
            $sourceContainer = $id
            break
        }
    }
    if (-not $sourceContainer) {
        throw 'Could not map the authenticated response to a server container.'
    }

    & docker stop $sourceContainer | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw 'Could not stop the source app container for the cross-instance replay check.'
    }
    Start-Sleep -Seconds 7
    try {
        Invoke-ClientPhase 'cross-instance-replay'
    }
    finally {
        & docker start $sourceContainer | Out-Null
        if ($LASTEXITCODE -ne 0) {
            throw 'Could not restart the app container after the cross-instance replay check.'
        }
        Wait-ServiceHealthy app
    }

    $clearRateKey = 'REDISCLI_AUTH=$(cat /run/secrets/redis_password); export REDISCLI_AUTH; redis-cli FLUSHDB'
    Get-ComposeOutput exec -T redis sh -ec $clearRateKey | Out-Null
    Invoke-ClientPhase 'rate-limit'
    Invoke-Compose restart redis
    Wait-ServiceHealthy redis
    Invoke-ClientPhase 'rate-limit-after-redis-restart'
    Get-ComposeOutput exec -T redis sh -ec $clearRateKey | Out-Null

    Invoke-Compose stop database
    Invoke-ClientPhase 'database-down'
    Invoke-Compose start database
    Wait-ServiceHealthy database
    Invoke-ClientPhase 'database-restored'
    Invoke-Compose restart database
    Wait-ServiceHealthy database
    Invoke-ClientPhase 'database-restored'

    Invoke-Compose stop redis
    Invoke-ClientPhase 'redis-down'
    Invoke-Compose start redis
    Wait-ServiceHealthy redis
    Invoke-ClientPhase 'redis-restored'

    $logLines = Get-ComposeOutput logs --no-color app nginx proxy database redis client
    $logs = $logLines -join "`n"
    foreach ($file in Get-ChildItem -LiteralPath $secretDirectory -File) {
        $secretValue = (Get-Content -LiteralPath $file.FullName -Raw).Trim()
        if ($secretValue.Length -gt 0 -and $logs.Contains($secretValue)) {
            throw 'A generated secret was found in container logs; its value has been redacted.'
        }
    }
    $sensitiveJson = Get-ComposeOutput exec -T client node --eval "process.stdout.write(JSON.stringify(require(process.env.MKAP_VALIDATION_STATE).sensitiveValues))"
    $sensitiveValues = ($sensitiveJson -join "`n" | ConvertFrom-Json)
    foreach ($value in $sensitiveValues) {
        if ($value -and $logs.Contains([string]$value)) {
            throw 'A challenge, proof, or client secret was found in container logs; its value has been redacted.'
        }
    }
    Write-Output 'PASS application, proxy, database, Redis, and client logs contain no tested secret/proof/challenge values.'
    $imageIds = @(Get-ComposeOutput images -q | Where-Object { $_ } | Sort-Object -Unique)
    foreach ($imageId in $imageIds) {
        $history = (& docker history --no-trunc --format '{{.CreatedBy}}' $imageId | Out-String)
        if ($LASTEXITCODE -ne 0) {
            throw 'Could not inspect a built image history for secret leakage.'
        }
        foreach ($file in Get-ChildItem -LiteralPath $secretDirectory -File) {
            $secretValue = (Get-Content -LiteralPath $file.FullName -Raw).Trim()
            if ($secretValue.Length -gt 0 -and $history.Contains($secretValue)) {
                throw 'A generated secret was found in an image history; its value has been redacted.'
            }
        }
    }
    Write-Output 'PASS built image histories contain none of the generated secrets.'
    Write-Output 'PASS all deployed-container checks completed.'
}
finally {
    if ($projectStarted) {
        $previousErrorActionPreference = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $cleanupOutput = & docker compose --project-name $projectName --env-file $environmentFile -f $composeFile down --volumes --remove-orphans 2>&1
            $cleanupExitCode = $LASTEXITCODE
        }
        finally {
            $ErrorActionPreference = $previousErrorActionPreference
        }
        $cleanupOutput | ForEach-Object { Write-Output $_ }
        if ($cleanupExitCode -ne 0) {
            Write-Warning "Could not fully remove validation project '$projectName'."
        }
    }
}
