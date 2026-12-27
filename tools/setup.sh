#!/usr/bin/env bash
# Open Tactical Lab contributor bootstrap (Linux, macOS terminals and Git Bash on Windows).
#
# Makes sure the gdext_bridge native library for this platform is present in godot/bin/.
#   1. Already present            -> prints "already installed" and exits 0.
#   2. Else downloads the release asset
#        gdext_bridge-<platform>-x64.zip
#      from $OTL_RELEASE_URL (default: GitHub "latest release") and extracts
#      gdext_bridge.dll (Windows) or libgdext_bridge.so (Linux) into godot/bin/.
#   3. If the download fails and cargo is available:
#        cargo build --release -p gdext_bridge
#      and the built library is copied into godot/bin/.
#
# Usage:
#   tools/setup.sh [--platform auto|windows|linux] [--release-url URL] [--force]
#   OTL_RELEASE_URL=https://example.com/downloads tools/setup.sh
set -euo pipefail

DEFAULT_RELEASE_URL="https://github.com/open-tactical-lab/open-tactical-lab/releases/latest/download"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
BIN_DIR="$REPO_ROOT/godot/bin"

PLATFORM="auto"
RELEASE_URL="${OTL_RELEASE_URL:-$DEFAULT_RELEASE_URL}"
FORCE=0

log() {
	printf '[setup] %s\n' "$*"
}

usage() {
	sed -n '2,18p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

while [ "$#" -gt 0 ]; do
	case "$1" in
		--platform)
			[ "$#" -ge 2 ] || { log "ERROR: --platform needs a value (auto|windows|linux)"; exit 2; }
			PLATFORM="$2"
			shift 2
			;;
		--platform=*)
			PLATFORM="${1#*=}"
			shift
			;;
		--release-url)
			[ "$#" -ge 2 ] || { log "ERROR: --release-url needs a value"; exit 2; }
			RELEASE_URL="$2"
			shift 2
			;;
		--release-url=*)
			RELEASE_URL="${1#*=}"
			shift
			;;
		--force)
			FORCE=1
			shift
			;;
		-h|--help)
			usage
			exit 0
			;;
		*)
			log "ERROR: unknown argument: $1 (try --help)"
			exit 2
			;;
	esac
done

# --- 1. Platform detection ---------------------------------------------------
if [ "$PLATFORM" = "auto" ]; then
	case "$(uname -s)" in
		MINGW*|MSYS*|CYGWIN*)
			PLATFORM="windows"
			;;
		Linux)
			PLATFORM="linux"
			;;
		*)
			log "ERROR: unsupported platform '$(uname -s)'. Supported: windows, linux."
			log "Pass --platform windows|linux, or build manually:"
			log "  cargo build --release -p gdext_bridge  (then copy the cdylib into godot/bin/)"
			exit 1
			;;
	esac
fi

case "$PLATFORM" in
	windows) LIB_NAME="gdext_bridge.dll" ;;
	linux) LIB_NAME="libgdext_bridge.so" ;;
	*)
		log "ERROR: unknown platform '$PLATFORM' (expected auto, windows or linux)"
		exit 2
		;;
esac

DEST_PATH="$BIN_DIR/$LIB_NAME"

# --- 2. Already installed? ---------------------------------------------------
if [ -f "$DEST_PATH" ] && [ "$FORCE" -ne 1 ]; then
	log "gdext_bridge ($PLATFORM) is already installed: godot/bin/$LIB_NAME"
	log "Nothing to do. Use --force to re-download or rebuild."
	exit 0
fi

RELEASE_URL="${RELEASE_URL%/}"
ASSET_NAME="gdext_bridge-${PLATFORM}-x64.zip"
ASSET_URL="$RELEASE_URL/$ASSET_NAME"

mkdir -p "$BIN_DIR"

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/otl-setup-XXXXXX")"
cleanup() {
	rm -rf "$TMP_DIR"
}
trap cleanup EXIT

INSTALLED=0

# --- 3. Try the prebuilt release asset ---------------------------------------
log "Downloading $ASSET_URL"
ZIP_PATH="$TMP_DIR/$ASSET_NAME"
EXTRACT_DIR="$TMP_DIR/extract"
mkdir -p "$EXTRACT_DIR"

CURL_BIN="$(command -v curl 2>/dev/null || command -v curl.exe 2>/dev/null || true)"
WGET_BIN="$(command -v wget 2>/dev/null || true)"
PY_BIN="$(command -v python3 2>/dev/null || command -v python 2>/dev/null || true)"
UNZIP_BIN="$(command -v unzip 2>/dev/null || true)"

DOWNLOAD_OK=0
if [ -n "$CURL_BIN" ]; then
	if "$CURL_BIN" -fsSL --retry 2 -o "$ZIP_PATH" "$ASSET_URL" 2>/dev/null; then
		DOWNLOAD_OK=1
	fi
elif [ -n "$WGET_BIN" ]; then
	if "$WGET_BIN" -q -O "$ZIP_PATH" "$ASSET_URL"; then
		DOWNLOAD_OK=1
	fi
elif [ -n "$PY_BIN" ]; then
	if "$PY_BIN" - "$ASSET_URL" "$ZIP_PATH" <<'PY'
import sys, urllib.request
try:
    with urllib.request.urlopen(sys.argv[1], timeout=60) as resp, open(sys.argv[2], "wb") as out:
        out.write(resp.read())
except Exception as exc:  # noqa: BLE001
    print(exc, file=sys.stderr)
    sys.exit(1)
PY
	then
		DOWNLOAD_OK=1
	fi
fi

if [ "$DOWNLOAD_OK" -eq 1 ] && [ -s "$ZIP_PATH" ]; then
	EXTRACTED=0
	if [ -n "$UNZIP_BIN" ]; then
		if "$UNZIP_BIN" -q -o "$ZIP_PATH" -d "$EXTRACT_DIR"; then
			EXTRACTED=1
		fi
	elif [ -n "$PY_BIN" ]; then
		if "$PY_BIN" -m zipfile -e "$ZIP_PATH" "$EXTRACT_DIR"; then
			EXTRACTED=1
		fi
	fi

	if [ "$EXTRACTED" -eq 1 ]; then
		FOUND_LIB="$(find "$EXTRACT_DIR" -type f -name "$LIB_NAME" | head -n 1 || true)"
		if [ -n "$FOUND_LIB" ] && [ -f "$FOUND_LIB" ]; then
			cp -f "$FOUND_LIB" "$DEST_PATH"
			INSTALLED=1
			log "Installed release library -> godot/bin/$LIB_NAME"
		else
			log "Downloaded archive did not contain $LIB_NAME."
		fi
	else
		log "Could not extract the downloaded archive (need unzip or python3)."
	fi
else
	log "Release download unavailable."
fi

# --- 4. Fallback: build from source with cargo -------------------------------
if [ "$INSTALLED" -ne 1 ]; then
	if ! command -v cargo >/dev/null 2>&1; then
		log "ERROR: could not install gdext_bridge."
		log "  * The release asset $ASSET_NAME could not be downloaded from:"
		log "      $ASSET_URL"
		log "  * cargo was not found on PATH, so a local build is not possible either."
		log "Install Rust from https://rustup.rs (or download a release zip manually) and re-run this script."
		exit 1
	fi

	log "Building from source: cargo build --release -p gdext_bridge"
	if ! (cd "$REPO_ROOT" && cargo build --release -p gdext_bridge); then
		log "ERROR: cargo build --release -p gdext_bridge failed."
		exit 1
	fi

	BUILT_LIB="$REPO_ROOT/target/release/$LIB_NAME"
	if [ ! -f "$BUILT_LIB" ]; then
		log "ERROR: expected build output at $BUILT_LIB, but it was not found."
		exit 1
	fi
	cp -f "$BUILT_LIB" "$DEST_PATH"
	INSTALLED=1
	log "Installed locally built library -> godot/bin/$LIB_NAME"
fi

if [ "$INSTALLED" -eq 1 ] && [ -f "$DEST_PATH" ]; then
	log "Done. Bridge library ready: godot/bin/$LIB_NAME ($PLATFORM)"
	exit 0
fi

log "ERROR: gdext_bridge was not installed."
exit 1
