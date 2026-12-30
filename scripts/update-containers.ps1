<#
.SYNOPSIS
Builds the backend image and deploys both Serverless Containers replicas.

.DESCRIPTION
Pushes the backend image to Yandex Container Registry and creates a new
revision for guestbook-api-a and guestbook-api-b. This is an alternative to
Cloud Functions for running the same backend; both replicas share the image and
differ by REPLICA_ID and BACKEND_VERSION environment variables.
#>
param(
    [string]$RegistryName = "guestbook-registry",
    [string]$ContainerA = "guestbook-api-a",
    [string]$ContainerB = "guestbook-api-b",
    [string]$ReplicaAVersion = "1.0.0",
    [string]$ReplicaBVersion = "1.0.1",
    [string]$ImageTag = "latest",
    [string]$YdbDatabaseName = "guestbook-db",
    [string]$ServiceAccountName = "guestbook-sa",
    [string]$NetworkId = ""
)

$ErrorActionPreference = "Continue"
if ($env:REGISTRY_NAME) { $RegistryName = $env:REGISTRY_NAME }
if ($env:CONTAINER_A) { $ContainerA = $env:CONTAINER_A }
if ($env:CONTAINER_B) { $ContainerB = $env:CONTAINER_B }
if ($env:BACKEND_VERSION_A) { $ReplicaAVersion = $env:BACKEND_VERSION_A }
if ($env:BACKEND_VERSION_B) { $ReplicaBVersion = $env:BACKEND_VERSION_B }
if ($env:IMAGE_TAG) { $ImageTag = $env:IMAGE_TAG }
if ($env:YDB_DATABASE_NAME) { $YdbDatabaseName = $env:YDB_DATABASE_NAME }
if ($env:SERVICE_ACCOUNT_NAME) { $ServiceAccountName = $env:SERVICE_ACCOUNT_NAME }
if ($env:NETWORK_ID) { $NetworkId = $env:NETWORK_ID }

function Invoke-Yc {
    param([string[]]$Arguments)
    $output = & yc @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) {
        $text = ($output | Out-String).Trim()
        throw "yc $($Arguments -join ' ') failed ($LASTEXITCODE): $text"
    }
    return ($output | Out-String)
}

$root = Split-Path -Parent $PSScriptRoot
$backend = Join-Path $root "backend"

$dbJson = (Invoke-Yc @("ydb", "database", "get", $YdbDatabaseName, "--format", "json")) | ConvertFrom-Json
$fullEndpoint = [string]$dbJson.endpoint
$marker = "/?database="
$index = $fullEndpoint.IndexOf($marker)
if ($index -lt 0) { throw "Unexpected YDB endpoint format: $fullEndpoint" }
$ydbEndpoint = $fullEndpoint.Substring(0, $index)
$ydbDatabase = $fullEndpoint.Substring($index + $marker.Length)

$saId = [string]((Invoke-Yc @("iam", "service-account", "get", "--name", $ServiceAccountName, "--format", "json")) | ConvertFrom-Json).id

$registries = (Invoke-Yc @("container", "registry", "list", "--format", "json")) | ConvertFrom-Json
$registry = @($registries) | Where-Object { $_.name -eq $RegistryName } | Select-Object -First 1
if (-not $registry) {
    Invoke-Yc @("container", "registry", "create", $RegistryName) | Out-Null
    $registry = (Invoke-Yc @("container", "registry", "get", "--name", $RegistryName, "--format", "json")) | ConvertFrom-Json
    Write-Host "Created registry $RegistryName"
}
$registryId = [string]$registry.id
$imageRef = "cr.yandex/$registryId/guestbook-api`:$ImageTag"

Invoke-Yc @("container", "registry", "configure-docker") | Out-Null

& docker build --provenance=false --sbom=false -t $imageRef $backend
if ($LASTEXITCODE -ne 0) { throw "docker build failed ($LASTEXITCODE)." }
& docker push $imageRef
if ($LASTEXITCODE -ne 0) { throw "docker push failed ($LASTEXITCODE)." }
Write-Host "Pushed $imageRef"

$containers = (Invoke-Yc @("serverless", "container", "list", "--format", "json")) | ConvertFrom-Json
$existingNames = @($containers | ForEach-Object { $_.name })
$replicas = @(
    @{ Name = $ContainerA; Replica = "replica-a"; Version = $ReplicaAVersion },
    @{ Name = $ContainerB; Replica = "replica-b"; Version = $ReplicaBVersion }
)

foreach ($replica in $replicas) {
    if ($existingNames -notcontains $replica.Name) {
        Invoke-Yc @("serverless", "container", "create", "--name", $replica.Name, "--description", "Guestbook container $($replica.Replica)") | Out-Null
        Write-Host "Created container $($replica.Name)"
    }

    $environment = "YDB_ENDPOINT=$ydbEndpoint,YDB_DATABASE=$ydbDatabase,REPLICA_ID=$($replica.Replica),BACKEND_VERSION=$($replica.Version)"
    $arguments = @(
        "serverless", "container", "revision", "deploy",
        "--container-name", $replica.Name,
        "--image", $imageRef,
        "--service-account-id", $saId,
        "--memory", "256MB",
        "--execution-timeout", "15s",
        "--concurrency", "4",
        "--runtime", "http",
        "--environment", $environment
    )
    if ($NetworkId) { $arguments += @("--network-id", $NetworkId) }
    Invoke-Yc $arguments | Out-Null
    Write-Host "Updated container $($replica.Name): $($replica.Replica) v$($replica.Version)"
}

Write-Host "Containers are up to date."
