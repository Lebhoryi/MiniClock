#Requires -Version 5.1
<#
.SYNOPSIS
    Package the Windows build of MiniClock into a release zip.

.DESCRIPTION
    Creates windows/dist/MiniClock-win64-v<Version>.zip containing:
      - MiniClock.exe  (from windows/dist/MiniClock.exe)
      - README.md      (copy of windows/README.md)
      - LICENSE        (repo root LICENSE, if present)

    Prints the zip size and SHA256.

.PARAMETER Version
    Release version, default 1.1.0.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File windows\package.ps1
    powershell -ExecutionPolicy Bypass -File windows\package.ps1 -Version 1.2.0
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidatePattern('^[0-9A-Za-z][0-9A-Za-z._-]*$')]
    [string]$Version = '1.1.0'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot  = Split-Path -Parent $scriptDir
$distDir   = Join-Path $scriptDir 'dist'
$exePath   = Join-Path $distDir 'MiniClock.exe'

if (-not (Test-Path -LiteralPath $exePath -PathType Leaf)) {
    throw "Missing build output: $exePath. Build first with 'bash windows/build.sh' or 'windows\build.cmd'."
}

$readmeSrc = Join-Path $scriptDir 'README.md'
if (-not (Test-Path -LiteralPath $readmeSrc -PathType Leaf)) {
    throw "Missing Windows README: $readmeSrc."
}

$zipName = "MiniClock-win64-v$Version.zip"
$zipPath = Join-Path $distDir $zipName

$stageDir = Join-Path ([System.IO.Path]::GetTempPath()) ('miniclock-package-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $stageDir -Force | Out-Null

try {
    Copy-Item -LiteralPath $exePath -Destination (Join-Path $stageDir 'MiniClock.exe') -Force
    Copy-Item -LiteralPath $readmeSrc -Destination (Join-Path $stageDir 'README.md') -Force

    $licenseSrc = Join-Path $repoRoot 'LICENSE'
    if (Test-Path -LiteralPath $licenseSrc -PathType Leaf) {
        Copy-Item -LiteralPath $licenseSrc -Destination (Join-Path $stageDir 'LICENSE') -Force
    }

    # Security software may briefly scan the freshly copied exe, making it
    # locked while Compress-Archive reads it. Retry a few times.
    $maxAttempts = 5
    $packaged = $false
    $lastError = $null
    for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
        if (Test-Path -LiteralPath $zipPath -PathType Leaf) {
            Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue
        }
        try {
            Compress-Archive -Path (Join-Path $stageDir '*') -DestinationPath $zipPath -CompressionLevel Optimal -Force
            $packaged = $true
            break
        }
        catch {
            $lastError = $_
            if ($attempt -lt $maxAttempts) {
                Write-Warning ("Compress-Archive attempt {0}/{1} failed ({2}); retrying in 500 ms." -f $attempt, $maxAttempts, $_.Exception.Message)
                Start-Sleep -Milliseconds 500
            }
        }
    }
    if (-not $packaged) {
        throw "Compress-Archive failed after $maxAttempts attempts: $($lastError.Exception.Message)"
    }
}
finally {
    if (Test-Path -LiteralPath $stageDir) {
        Remove-Item -LiteralPath $stageDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

if (-not (Test-Path -LiteralPath $zipPath -PathType Leaf)) {
    throw "Packaging failed: $zipPath was not created."
}

$zipFile = Get-Item -LiteralPath $zipPath
$sha256  = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash
$sizeKB  = [math]::Round($zipFile.Length / 1KB, 1)

Write-Host "Package: $zipPath"
Write-Host ("Size: {0} bytes ({1} KB)" -f $zipFile.Length, $sizeKB)
Write-Host "SHA256: $sha256"
