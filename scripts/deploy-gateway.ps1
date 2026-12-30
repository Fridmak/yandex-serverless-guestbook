<#
.SYNOPSIS
Creates or updates the API Gateway that serves the frontend and backend API.

.DESCRIPTION
Renders infra/api-gateway.yaml.template with the real bucket, service account
and function IDs, then configures a canary release with 50% of requests routed
to replica B. The canonical branch always routes to replica A.
#>
param(
    [string]$GatewayName = "guestbook-gateway",
    [string]$BucketName = "guestbook-frontend-b1g3s2vskfgfocba7pcd",
    [string]$FunctionA = "guestbook-api-a",
    [string]$FunctionB = "guestbook-api-b",
    [string]$ServiceAccountName = "guestbook-sa",
    [int]$CanaryWeight = 50
)

$ErrorActionPreference = "Continue"
if ($env:GATEWAY_NAME) { $GatewayName = $env:GATEWAY_NAME }
if ($env:BUCKET_NAME) { $BucketName = $env:BUCKET_NAME }
if ($env:FUNCTION_A) { $FunctionA = $env:FUNCTION_A }
if ($env:FUNCTION_B) { $FunctionB = $env:FUNCTION_B }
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
$build = Join-Path $root "build"
New-Item -ItemType Directory -Force -Path $build | Out-Null

$saId = [string]((Invoke-Yc @("iam", "service-account", "get", "--name", $ServiceAccountName, "--format", "json")) | ConvertFrom-Json).id
$functionAId = [string]((Invoke-Yc @("serverless", "function", "get", "--name", $FunctionA, "--format", "json")) | ConvertFrom-Json).id
$functionBId = [string]((Invoke-Yc @("serverless", "function", "get", "--name", $FunctionB, "--format", "json")) | ConvertFrom-Json).id

$templatePath = Join-Path $root "infra\api-gateway.yaml.template"
$specPath = Join-Path $build "api-gateway.yaml"
$spec = Get-Content $templatePath -Raw -Encoding UTF8
$spec = $spec.Replace("__SERVICE_ACCOUNT_ID__", $saId)
$spec = $spec.Replace("__BUCKET__", $BucketName)
$spec = $spec.Replace("__FUNCTION_ID_A__", $functionAId)
$spec = $spec.Replace("__FUNCTION_ID_B__", $functionBId)
Set-Content -Path $specPath -Value $spec -Encoding UTF8 -NoNewline

$gateways = (Invoke-Yc @("serverless", "api-gateway", "list", "--format", "json")) | ConvertFrom-Json
$existing = @($gateways) | Where-Object { $_.name -eq $GatewayName } | Select-Object -First 1
$canaryVars = "function_id=$functionBId"

if ($existing) {
    Invoke-Yc @(
        "serverless", "api-gateway", "update",
        "--id", $existing.id,
        "--spec", $specPath,
        "--canary-weight", "$CanaryWeight",
        "--canary-variables", $canaryVars
    ) | Out-Null
    $gatewayId = $existing.id
    Write-Host "Updated API Gateway $GatewayName ($gatewayId)"
} else {
    Invoke-Yc @(
        "serverless", "api-gateway", "create",
        "--name", $GatewayName,
        "--spec", $specPath,
        "--canary-weight", "$CanaryWeight",
        "--canary-variables", $canaryVars
    ) | Out-Null
    $gatewayId = [string]((Invoke-Yc @("serverless", "api-gateway", "get", "--name", $GatewayName, "--format", "json")) | ConvertFrom-Json).id
    Write-Host "Created API Gateway $GatewayName ($gatewayId)"
}

$domain = [string]((Invoke-Yc @("serverless", "api-gateway", "get", "--id", $gatewayId, "--format", "json")) | ConvertFrom-Json).domain
Write-Host "Public URL: https://$domain"
