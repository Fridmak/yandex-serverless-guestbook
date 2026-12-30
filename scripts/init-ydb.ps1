<#
.SYNOPSIS
Creates the guestbook schema in Yandex Managed Service for YDB.

.DESCRIPTION
Uses the Yandex Cloud CLI to resolve the database endpoint and an IAM token,
then runs init_ydb.py with the YDB Python SDK. The ydb package is installed into
.tools/pydeps on first run when it is not already importable.
#>
param(
    [string]$DatabaseName = "guestbook-db"
)

$ErrorActionPreference = "Continue"
if ($env:YDB_DATABASE_NAME) { $DatabaseName = $env:YDB_DATABASE_NAME }

function Invoke-Checked {
    param([string]$Command, [string[]]$Arguments)
    & $Command @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "Command failed ($LASTEXITCODE): $Command $($Arguments -join ' ')"
    }
}

$root = Split-Path -Parent $PSScriptRoot

if (-not $env:YDB_ENDPOINT -or -not $env:YDB_DATABASE) {
    $dbJson = yc ydb database get $DatabaseName --format json
    if ($LASTEXITCODE -ne 0 -or -not $dbJson) { throw "Unable to read YDB database '$DatabaseName' via yc." }
    $db = $dbJson | ConvertFrom-Json
    $fullEndpoint = [string]$db.endpoint
    $marker = "/?database="
    $index = $fullEndpoint.IndexOf($marker)
    if ($index -lt 0) { throw "Unexpected YDB endpoint format: $fullEndpoint" }
    if (-not $env:YDB_ENDPOINT) { $env:YDB_ENDPOINT = $fullEndpoint.Substring(0, $index) }
    if (-not $env:YDB_DATABASE) { $env:YDB_DATABASE = $fullEndpoint.Substring($index + $marker.Length) }
}

if (-not $env:YDB_TOKEN) {
    $token = (yc iam create-token) -join ""
    if ($LASTEXITCODE -ne 0 -or -not $token) { throw "Failed to obtain an IAM token via yc iam create-token." }
    $env:YDB_TOKEN = $token.Trim()
}

$python = if ($env:PYTHON) { $env:PYTHON } else { "python" }
$deps = Join-Path $root ".tools\pydeps"
if (Test-Path $deps) {
    if ($env:PYTHONPATH) { $env:PYTHONPATH = "$deps;$env:PYTHONPATH" } else { $env:PYTHONPATH = $deps }
}
& $python -c "import ydb" 2>$null
if ($LASTEXITCODE -ne 0) {
    Write-Host "Installing ydb SDK into .tools/pydeps..."
    New-Item -ItemType Directory -Force -Path $deps | Out-Null
    & $python -m pip install --quiet --target $deps "ydb==3.40.1"
    if ($LASTEXITCODE -ne 0) { throw "Failed to install ydb SDK via pip." }
    $env:PYTHONPATH = if ($env:PYTHONPATH) { "$deps;$env:PYTHONPATH" } else { $deps }
}

Write-Host "Initializing YDB schema in $($env:YDB_DATABASE)..."
& $python (Join-Path $PSScriptRoot "init_ydb.py")
exit $LASTEXITCODE
