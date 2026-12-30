<#
.SYNOPSIS
Deploys or updates both Serverless Functions replicas of the guestbook API.

.DESCRIPTION
Packages backend/app.py and backend/requirements.txt into a ZIP archive and
creates a new version for each function. Replica A and replica B are separate
functions behind the API Gateway canary release. The YDB endpoint, database,
replica ID and backend version are passed through environment variables.
#>
param(
    [string]$FunctionA = "guestbook-api-a",
    [string]$FunctionB = "guestbook-api-b",
    [string]$ReplicaAVersion = "1.0.0",
    [string]$ReplicaBVersion = "1.0.1",
    [string]$YdbDatabaseName = "guestbook-db",
    [string]$ServiceAccountName = "guestbook-sa",
    [string]$Runtime = "python312"
)

$ErrorActionPreference = "Continue"
if ($env:FUNCTION_A) { $FunctionA = $env:FUNCTION_A }
if ($env:FUNCTION_B) { $FunctionB = $env:FUNCTION_B }
if ($env:BACKEND_VERSION_A) { $ReplicaAVersion = $env:BACKEND_VERSION_A }
if ($env:BACKEND_VERSION_B) { $ReplicaBVersion = $env:BACKEND_VERSION_B }
if ($env:YDB_DATABASE_NAME) { $YdbDatabaseName = $env:YDB_DATABASE_NAME }
if ($env:SERVICE_ACCOUNT_NAME) { $ServiceAccountName = $env:SERVICE_ACCOUNT_NAME }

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
$build = Join-Path $root "build"
New-Item -ItemType Directory -Force -Path $build | Out-Null

$dbJson = (Invoke-Yc @("ydb", "database", "get", $YdbDatabaseName, "--format", "json")) | ConvertFrom-Json
$fullEndpoint = [string]$dbJson.endpoint
$marker = "/?database="
$index = $fullEndpoint.IndexOf($marker)
if ($index -lt 0) { throw "Unexpected YDB endpoint format: $fullEndpoint" }
$ydbEndpoint = $fullEndpoint.Substring(0, $index)
$ydbDatabase = $fullEndpoint.Substring($index + $marker.Length)

$saJson = (Invoke-Yc @("iam", "service-account", "get", "--name", $ServiceAccountName, "--format", "json")) | ConvertFrom-Json
$saId = [string]$saJson.id

$zipPath = Join-Path $build "guestbook-function.zip"
if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
Compress-Archive -Path (Join-Path $backend "app.py"), (Join-Path $backend "requirements.txt") -DestinationPath $zipPath -Force

$functionsJson = (Invoke-Yc @("serverless", "function", "list", "--format", "json")) | ConvertFrom-Json
$existingNames = @($functionsJson | ForEach-Object { $_.name })

$replicas = @(
    @{ Name = $FunctionA; Replica = "replica-a"; Version = $ReplicaAVersion },
    @{ Name = $FunctionB; Replica = "replica-b"; Version = $ReplicaBVersion }
)

foreach ($replica in $replicas) {
    if ($existingNames -notcontains $replica.Name) {
        Invoke-Yc @("serverless", "function", "create", "--name", $replica.Name, "--description", "Guestbook backend $($replica.Replica)") | Out-Null
        Write-Host "Created function $($replica.Name)"
    }

    $environment = "YDB_ENDPOINT=$ydbEndpoint,YDB_DATABASE=$ydbDatabase,REPLICA_ID=$($replica.Replica),BACKEND_VERSION=$($replica.Version)"
    Invoke-Yc @(
        "serverless", "function", "version", "create",
        "--function-name", $replica.Name,
        "--runtime", $Runtime,
        "--entrypoint", "app.handler",
        "--memory", "256m",
        "--execution-timeout", "15s",
        "--source-path", $zipPath,
        "--service-account-id", $saId,
        "--environment", $environment
    ) | Out-Null
    Write-Host "Updated $($replica.Name): $($replica.Replica) v$($replica.Version)"
}

Write-Host "Functions are up to date."
