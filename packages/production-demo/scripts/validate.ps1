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
$validationFailure = $null
$cleanupFailure = $null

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

function Get-ImageEffectiveUid {
    param([string]$ImageId, [string]$UserSpec)

    $uidOutput = & docker run --rm --network none --user $UserSpec --entrypoint id $ImageId -u 2>&1
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) {
        throw "Could not resolve effective UID for configured container user '$UserSpec'."
    }

    $uidText = ($uidOutput | Out-String).Trim()
    if ($uidText -notmatch '^\d+$') {
        throw "Effective UID resolution returned an invalid result for configured container user '$UserSpec'."
    }

    return [int]$uidText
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

function Assert-NetworkIsolation {
    $composeJson = & docker compose --project-name $projectName --env-file $environmentFile -f $composeFile -f $multiComposeFile config --format json
    $composeExitCode = $LASTEXITCODE
    if ($composeExitCode -ne 0) {
        throw 'Could not read the resolved multi-instance Compose configuration.'
    }
    $composeConfig = ($composeJson -join "`n") | ConvertFrom-Json
    $composeNetworkMembers = @{}
    foreach ($networkName in $composeConfig.networks.PSObject.Properties.Name) {
        $composeNetworkMembers[$networkName] = @()
    }

    foreach ($service in $composeConfig.services.PSObject.Properties) {
        $serviceNetworks = $service.Value.networks
        if ($null -eq $serviceNetworks) {
            continue
        }
        foreach ($networkName in $serviceNetworks.PSObject.Properties.Name) {
            if (-not $composeNetworkMembers.ContainsKey($networkName)) {
                throw "Service '$($service.Name)' references an unknown Compose network."
            }
            $composeNetworkMembers[$networkName] += $service.Name
        }
    }

    $networkPolicy = @{
        app = @('app', 'nginx', 'proxy')
        database = @('app', 'bootstrap', 'database')
        cache = @('app', 'bootstrap', 'redis')
        edge = @('client', 'proxy')
    }
    foreach ($networkName in $networkPolicy.Keys) {
        if (-not $composeNetworkMembers.ContainsKey($networkName)) {
            throw "Compose configuration is missing network '$networkName'."
        }
        $configuredMembers = @($composeNetworkMembers[$networkName] | Sort-Object -Unique)
        $allowedMembers = @($networkPolicy[$networkName] | Sort-Object -Unique)
        if (Compare-Object -ReferenceObject $allowedMembers -DifferenceObject $configuredMembers) {
            throw "Compose network '$networkName' has unexpected service membership."
        }
    }

    foreach ($serviceName in @('proxy', 'client')) {
        $serviceConfig = $composeConfig.services.PSObject.Properties |
            Where-Object { $_.Name -eq $serviceName } |
            Select-Object -First 1
        if (-not $serviceConfig) {
            throw "Compose configuration is missing service '$serviceName'."
        }
        $configuredNetworks = @($serviceConfig.Value.networks.PSObject.Properties.Name | Sort-Object -Unique)
        $allowedNetworks = if ($serviceName -eq 'proxy') {
            @('app', 'edge')
        } else {
            @('edge')
        }
        if (Compare-Object -ReferenceObject $allowedNetworks -DifferenceObject $configuredNetworks) {
            throw "Compose service '$serviceName' has unexpected network connections."
        }
    }

    $projectContainerIds = @(
        & docker ps -aq --filter "label=com.docker.compose.project=$projectName"
    )
    if ($LASTEXITCODE -ne 0 -or $projectContainerIds.Count -eq 0) {
        throw 'Could not enumerate validation containers for network inspection.'
    }

    $projectContainers = @()
    $projectServiceNames = @()
    foreach ($containerId in $projectContainerIds) {
        $inspectionOutput = & docker inspect $containerId
        if ($LASTEXITCODE -ne 0) {
            throw 'Could not inspect a validation container network attachment.'
        }
        $inspection = ($inspectionOutput -join "`n" | ConvertFrom-Json)[0]
        $serviceName = [string]$inspection.Config.Labels.'com.docker.compose.service'
        if (-not $serviceName) {
            throw 'A validation container is missing its Compose service label.'
        }
        $serviceDefinition = $composeConfig.services.PSObject.Properties |
            Where-Object { $_.Name -eq $serviceName } |
            Select-Object -First 1
        if (-not $serviceDefinition) {
            throw "Container '$serviceName' is missing from the resolved Compose configuration."
        }
        $networkMode = [string]$serviceDefinition.Value.network_mode
        $networkNames = @()
        foreach ($actualNetworkName in $inspection.NetworkSettings.Networks.PSObject.Properties.Name) {
            if ($networkMode -eq 'none') {
                if ($actualNetworkName -ne 'none') {
                    throw "Container '$serviceName' uses network_mode none but is attached to '$actualNetworkName'."
                }
                continue
            }
            $prefix = $projectName + '_'
            if (-not $actualNetworkName.StartsWith($prefix)) {
                throw "Container '$serviceName' is attached to unexpected network '$actualNetworkName'."
            }
            $networkNames += $actualNetworkName.Substring($prefix.Length)
        }
        $projectContainers += [pscustomobject]@{
            Service = $serviceName
            Networks = @($networkNames | Sort-Object -Unique)
        }
        $projectServiceNames += $serviceName
    }
    $projectServiceNames = @($projectServiceNames | Sort-Object -Unique)

    foreach ($networkName in $networkPolicy.Keys) {
        $expectedProjectMembers = @(
            $composeNetworkMembers[$networkName] |
                Where-Object { $projectServiceNames -contains $_ } |
                Sort-Object -Unique
        )
        $actualProjectMembers = @(
            $projectContainers |
                Where-Object { $_.Networks -contains $networkName } |
                ForEach-Object { $_.Service } |
                Sort-Object -Unique
        )
        if (Compare-Object -ReferenceObject $expectedProjectMembers -DifferenceObject $actualProjectMembers) {
            throw "Runtime membership for network '$networkName' differs from the Compose configuration."
        }
        $networkNameWithProject = $projectName + '_' + $networkName
        $isInternal = (& docker network inspect --format '{{.Internal}}' $networkNameWithProject).Trim()
        if ($LASTEXITCODE -ne 0) {
            throw "Could not inspect Docker network '$networkNameWithProject'."
        }
        if ($networkName -in @('app', 'database', 'cache') -and $isInternal -ne 'true') {
            throw "Docker network '$networkNameWithProject' is not internal."
        }
        Write-Output "PASS network '$networkName' runtime membership matches Compose."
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

    $bootstrapId = (Get-ComposeOutput ps --all -q bootstrap | Select-Object -First 1).Trim()
    $identityTestImage = (& docker inspect --format '{{.Image}}' $bootstrapId).Trim()
    if ($LASTEXITCODE -ne 0 -or -not $identityTestImage) {
        throw 'Could not find the bootstrap image for container-user identity tests.'
    }
    $identityCases = @(
        @{ UserSpec = '33:33'; ExpectedUid = 33 },
        @{ UserSpec = 'www-data'; ExpectedUid = 33 },
        @{ UserSpec = '0:1000'; ExpectedUid = 0 },
        @{ UserSpec = 'root:1000'; ExpectedUid = 0 },
        @{ UserSpec = 'root'; ExpectedUid = 0 },
        @{ UserSpec = '0'; ExpectedUid = 0 }
    )
    foreach ($case in $identityCases) {
        $effectiveUid = Get-ImageEffectiveUid $identityTestImage $case.UserSpec
        if ($effectiveUid -ne $case.ExpectedUid) {
            throw "Container-user identity test returned an unexpected UID for '$($case.UserSpec)'."
        }
    }
    Write-Output 'PASS numeric, named, and group-qualified root/non-root identities resolved by effective UID.'

    foreach ($service in @('bootstrap', 'export-ca')) {
        $serviceId = (Get-ComposeOutput ps --all -q $service | Select-Object -First 1).Trim()
        if (-not $serviceId) {
            throw "Could not find the completed '$service' container."
        }
        $containerState = (& docker inspect --format '{{.State.Status}}:{{.State.ExitCode}}' $serviceId).Trim()
        $configuredUser = (& docker inspect --format '{{.Config.User}}' $serviceId).Trim()
        if ($LASTEXITCODE -ne 0 -or $containerState -ne 'exited:0') {
            throw "One-shot service '$service' did not complete successfully."
        }
        $imageId = (& docker inspect --format '{{.Image}}' $serviceId).Trim()
        if ($LASTEXITCODE -ne 0 -or -not $configuredUser -or -not $imageId) {
            throw "Could not inspect the configured user for one-shot service '$service'."
        }
        if ((Get-ImageEffectiveUid $imageId $configuredUser) -eq 0) {
            throw "One-shot service '$service' is configured to run as root."
        }
    }
    $httpBinding = (Get-ComposeOutput port proxy 8080 | Out-String).Trim()
    $httpsBinding = (Get-ComposeOutput port proxy 8443 | Out-String).Trim()
    if ($httpBinding -notmatch '^127\.0\.0\.1:8080$' -or $httpsBinding -notmatch '^127\.0\.0\.1:8443$') {
        throw 'Caddy ports are not restricted to loopback.'
    }
    foreach ($service in @('database', 'redis', 'bootstrap', 'app', 'nginx', 'export-ca', 'client')) {
        $serviceId = (Get-ComposeOutput ps --all -q $service | Select-Object -First 1).Trim()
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
    Write-Output 'PASS application and one-shot services run non-root; runtime DB role is DML-only.'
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
    Assert-NetworkIsolation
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
    $rateLimitStarted = (Get-Date).ToUniversalTime().ToString('o')
    Invoke-ClientPhase 'rate-limit'
    $rateLimitLogs = (Get-ComposeOutput logs --no-color --since $rateLimitStarted nginx | Out-String)
    $rateLimitObservedAddresses = @(
        $appNetworkAddresses | Where-Object {
            $rateLimitLogs -match [regex]::Escape($_ + ':9000')
        }
    )
    if ($rateLimitObservedAddresses.Count -ne 2) {
        throw 'Shared rate-limit requests were not observed reaching both app instances.'
    }
    Write-Output 'PASS rate-limit challenge requests reached both app instances.'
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

    $logLines = Get-ComposeOutput logs --no-color app nginx proxy database redis bootstrap export-ca client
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
    Write-Output 'PASS all service logs contain no tested secret/proof/challenge values.'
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
catch {
    $validationFailure = $_
}
finally {
    if ($projectStarted) {
        $previousErrorActionPreference = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        $cleanupExitCode = $null
        try {
            $cleanupOutput = & docker compose --project-name $projectName --env-file $environmentFile -f $composeFile down --volumes --remove-orphans 2>&1
            $cleanupExitCode = $LASTEXITCODE
        }
        catch {
            $cleanupFailure = $_.Exception.Message
        }
        finally {
            $ErrorActionPreference = $previousErrorActionPreference
        }
        $cleanupOutput | ForEach-Object { Write-Output $_ }
        if ($null -ne $cleanupExitCode -and $cleanupExitCode -ne 0) {
            $cleanupFailure = "Docker Compose teardown for validation project '$projectName' failed with exit code $cleanupExitCode."
        }
    }
}

if ($validationFailure) {
    if ($cleanupFailure) {
        Write-Warning "Cleanup also failed: $cleanupFailure The original validation failure will be returned."
    }
    throw $validationFailure
}
if ($cleanupFailure) {
    throw $cleanupFailure
}
