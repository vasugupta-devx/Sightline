<#
.SYNOPSIS
    Builds the Sightline Windows installer (dist\Sightline-Setup-v<Version>.exe) with Inno Setup 6.

.DESCRIPTION
    Requires Inno Setup 6 (ISCC.exe). Install it with:  winget install JRSoftware.InnoSetup
    The payload must already be exported to dist\windows (Sightline.exe, Sightline.pck,
    gdext_bridge.dll and content\) - see docs\RELEASE_NOTES_v1.0.0-rc1.md.

.PARAMETER Version
    Installer / product version written into the file name and version resources. Default 1.0.0.

.PARAMETER Iscc
    Optional explicit path to ISCC.exe when it is not in a standard location or on PATH.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tools\build_installer.ps1
#>
[CmdletBinding()]
param(
    [string]$Version = "1.0.0",
    [string]$Iscc = ""
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$iss = Join-Path $root "installer\sightline.iss"

if (-not (Test-Path $iss)) { throw "Installer script not found: $iss" }

if (-not $Iscc) {
    $progX86 = [Environment]::GetFolderPath("ProgramFilesX86")
    $candidates = @(
        (Join-Path $env:LOCALAPPDATA "Programs\Inno Setup 6\ISCC.exe"),
        (Join-Path $progX86 "Inno Setup 6\ISCC.exe"),
        (Join-Path $env:ProgramFiles "Inno Setup 6\ISCC.exe")
    )
    foreach ($c in $candidates) {
        if ($c -and (Test-Path $c)) { $Iscc = $c; break }
    }
    if (-not $Iscc) {
        $cmd = Get-Command "ISCC.exe" -ErrorAction SilentlyContinue
        if ($cmd) { $Iscc = $cmd.Source }
    }
}
if (-not $Iscc -or -not (Test-Path $Iscc)) {
    throw "ISCC.exe (Inno Setup 6) was not found. Install it with: winget install JRSoftware.InnoSetup"
}

$payload = @("Sightline.exe", "Sightline.pck", "gdext_bridge.dll", "content")
foreach ($name in $payload) {
    $path = Join-Path $root ("dist\windows\" + $name)
    if (-not (Test-Path $path)) { throw "Missing export file: $path (export the Windows build first)." }
}

Write-Host ("ISCC:  " + $Iscc)
Write-Host ("Script: " + $iss)
& $Iscc ("/DAppVersion=" + $Version) $iss
if ($LASTEXITCODE -ne 0) { throw ("ISCC failed with exit code " + $LASTEXITCODE) }

$out = Join-Path $root ("dist\Sightline-Setup-v" + $Version + ".exe")
if (-not (Test-Path $out)) { throw ("Expected installer was not produced: " + $out) }
$item = Get-Item $out
$hash = (Get-FileHash $out -Algorithm SHA256).Hash
$size = "{0:N0} bytes ({1:N2} MiB)" -f $item.Length, ($item.Length / 1MB)
Write-Host ("Built:   " + $item.FullName)
Write-Host ("Size:    " + $size)
Write-Host ("SHA-256: " + $hash)
