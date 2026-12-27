#requires -Version 5.1
<#
.SYNOPSIS
    Open Tactical Lab contributor bootstrap (Windows PowerShell / PowerShell 7).

.DESCRIPTION
    Makes sure the gdext_bridge native library for this platform is present in
    godot/bin/.

      1. If godot/bin/ already contains the library, prints "already installed" and exits 0.
      2. Otherwise tries to download the release asset
           gdext_bridge-<platform>-x64.zip
         from $env:OTL_RELEASE_URL (or the GitHub "latest release" URL) and extracts
         gdext_bridge.dll (Windows) or libgdext_bridge.so (Linux) into godot/bin/.
      3. If the download fails and cargo is available, runs
           cargo build --release -p gdext_bridge
         and copies the built library into godot/bin/.

.PARAMETER Platform
    "auto" (default, detect from the OS), "windows" or "linux".

.PARAMETER ReleaseUrl
    Base URL that hosts the release assets. Defaults to $env:OTL_RELEASE_URL, or
    https://github.com/open-tactical-lab/open-tactical-lab/releases/latest/download

.PARAMETER Force
    Re-install even if the library is already present.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tools/setup.ps1
#>
[CmdletBinding()]
param(
    [ValidateSet("auto", "windows", "linux")]
    [string]$Platform = "auto",

    [string]$ReleaseUrl = $env:OTL_RELEASE_URL,

    [switch]$Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$DefaultReleaseUrl = "https://github.com/open-tactical-lab/open-tactical-lab/releases/latest/download"

function Write-Status {
    param([string]$Message)
    Write-Host "[setup] $Message"
}

$RepoRoot = Split-Path -Parent $PSScriptRoot
$BinDir = Join-Path $RepoRoot "godot\bin"

# --- 1. Platform detection ---------------------------------------------------
if ($Platform -eq "auto") {
    if ($env:OS -eq "Windows_NT" -or $IsWindows) {
        $Platform = "windows"
    }
    elseif ($IsLinux) {
        $Platform = "linux"
    }
    else {
        Write-Status "ERROR: could not detect a supported platform (Windows or Linux)."
        Write-Status "Pass -Platform windows or -Platform linux, or build the library manually:"
        Write-Status "  cargo build --release -p gdext_bridge   (then copy the cdylib into godot/bin/)"
        exit 1
    }
}

if ($Platform -eq "windows") {
    $LibName = "gdext_bridge.dll"
}
else {
    $LibName = "libgdext_bridge.so"
}

$DestPath = Join-Path $BinDir $LibName

# --- 2. Already installed? ---------------------------------------------------
if ((Test-Path -LiteralPath $DestPath -PathType Leaf) -and -not $Force) {
    Write-Status "gdext_bridge ($Platform) is already installed: godot/bin/$LibName"
    Write-Status "Nothing to do. Use -Force to re-download or rebuild."
    exit 0
}

if ($null -eq $ReleaseUrl -or $ReleaseUrl.Trim() -eq "") {
    $ReleaseUrl = $DefaultReleaseUrl
}
$ReleaseUrl = $ReleaseUrl.Trim().TrimEnd("/")
$AssetName = "gdext_bridge-$Platform-x64.zip"
$AssetUrl = "$ReleaseUrl/$AssetName"

New-Item -ItemType Directory -Force -Path $BinDir | Out-Null

$TempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("otl-setup-" + [System.Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Force -Path $TempRoot | Out-Null

$installed = $false

try {
    # --- 3. Try the prebuilt release asset -----------------------------------
    Write-Status "Downloading $AssetUrl"
    $zipPath = Join-Path $TempRoot $AssetName
    $extractDir = Join-Path $TempRoot "extract"

    try {
        # Windows PowerShell 5.1 defaults to TLS 1.0/1.1 on some machines.
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        }
        catch {
            # Newer runtimes ignore or reject the setter; HTTPS still works.
        }
        $ProgressPreference = "SilentlyContinue"
        Invoke-WebRequest -Uri $AssetUrl -OutFile $zipPath -UseBasicParsing
        if (-not (Test-Path -LiteralPath $zipPath -PathType Leaf)) {
            throw "download produced no file"
        }
        Expand-Archive -LiteralPath $zipPath -DestinationPath $extractDir -Force
        $found = Get-ChildItem -LiteralPath $extractDir -Recurse -File -Filter $LibName | Select-Object -First 1
        if ($null -eq $found) {
            throw "the archive did not contain $LibName"
        }
        Copy-Item -LiteralPath $found.FullName -Destination $DestPath -Force
        $installed = $true
        Write-Status "Installed release library -> godot/bin/$LibName"
    }
    catch {
        Write-Status "Release download unavailable ($($_.Exception.Message))."
    }

    # --- 4. Fallback: build from source with cargo ---------------------------
    if (-not $installed) {
        $cargo = Get-Command cargo -ErrorAction SilentlyContinue
        if ($null -eq $cargo) {
            Write-Status "ERROR: could not install gdext_bridge."
            Write-Status "  * The release asset $AssetName could not be downloaded from:"
            Write-Status "      $AssetUrl"
            Write-Status "  * cargo was not found on PATH, so a local build is not possible either."
            Write-Status "Install Rust from https://rustup.rs (or download a release zip manually) and re-run this script."
            exit 1
        }

        Write-Status "Building from source: cargo build --release -p gdext_bridge"
        Push-Location -LiteralPath $RepoRoot
        try {
            & cargo build --release -p gdext_bridge
            $buildExit = $LASTEXITCODE
        }
        finally {
            Pop-Location
        }
        if ($buildExit -ne 0) {
            Write-Status "ERROR: cargo build --release -p gdext_bridge failed (exit code $buildExit)."
            exit 1
        }

        $built = Join-Path $RepoRoot ("target\release\" + $LibName)
        if (-not (Test-Path -LiteralPath $built -PathType Leaf)) {
            # Git Bash / MSYS cargo may place the artifact in the repo root target dir
            # with the same layout; anything else needs a manual copy.
            Write-Status "ERROR: expected build output at $built, but it was not found."
            exit 1
        }
        Copy-Item -LiteralPath $built -Destination $DestPath -Force
        $installed = $true
        Write-Status "Installed locally built library -> godot/bin/$LibName"
    }
}
finally {
    if (Test-Path -LiteralPath $TempRoot) {
        Remove-Item -LiteralPath $TempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

if ($installed -and (Test-Path -LiteralPath $DestPath -PathType Leaf)) {
    Write-Status "Done. Bridge library ready: godot/bin/$LibName ($Platform)"
    exit 0
}

Write-Status "ERROR: gdext_bridge was not installed."
exit 1
