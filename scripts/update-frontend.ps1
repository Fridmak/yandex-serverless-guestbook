<#
.SYNOPSIS
Uploads the static frontend files to the Yandex Object Storage bucket.

.DESCRIPTION
Uploads index.html, app.js, styles.css and the local Manrope font files with
explicit Content-Type headers. The bucket stays private; API Gateway reads
objects through its service account.
#>
param(
    [string]$BucketName = "guestbook-frontend-b1g3s2vskfgfocba7pcd"
)

$ErrorActionPreference = "Continue"
if ($env:BUCKET_NAME) { $BucketName = $env:BUCKET_NAME }

$root = Split-Path -Parent $PSScriptRoot
$frontend = Join-Path $root "frontend"
$files = @(
    @{ Key = "index.html"; ContentType = "text/html; charset=utf-8" },
    @{ Key = "app.js"; ContentType = "application/javascript; charset=utf-8" },
    @{ Key = "styles.css"; ContentType = "text/css; charset=utf-8" },
    @{ Key = "assets/fonts/manrope-lat.woff2"; ContentType = "font/woff2" },
    @{ Key = "assets/fonts/manrope-cyr.woff2"; ContentType = "font/woff2" },
    @{ Key = "assets/fonts/manrope-cyr-ext.woff2"; ContentType = "font/woff2" }
)

foreach ($file in $files) {
    $path = Join-Path $frontend $file.Key
    if (-not (Test-Path $path)) { throw "Frontend file not found: $path" }
    $output = & yc storage s3api put-object `
        --bucket $BucketName `
        --key $file.Key `
        --body $path `
        --content-type $file.ContentType 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to upload $($file.Key): $(($output | Out-String).Trim())"
    }
    Write-Host "Uploaded $($file.Key) to $BucketName"
}
