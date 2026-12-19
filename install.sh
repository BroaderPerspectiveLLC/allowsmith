#!/usr/bin/env bash
# Allowsmith (Muse Auto Approver) — macOS installer (local clone or one-liner)
# One-liner (after the repo is public):
#   curl -fsSL https://raw.githubusercontent.com/OWNER/allowsmith/main/install.sh | bash
set -euo pipefail

REPO_SLUG="${ALLOWSMITH_REPO:-${MUSE_AUTO_APPROVER_REPO:-OWNER/allowsmith}}"
BRANCH="${ALLOWSMITH_BRANCH:-${MUSE_AUTO_APPROVER_BRANCH:-main}}"
RAW_BASE="https://raw.githubusercontent.com/${REPO_SLUG}/${BRANCH}"

HS_DIR="${HOME}/.hammerspoon"
DEST="${HS_DIR}/allowsmith.lua"
LEGACY_DEST="${HS_DIR}/muse_watcher.lua"
INIT="${HS_DIR}/init.lua"
TMP_DIR=""
HS_TMP=""
HAMMERSPOON_FALLBACK_URL="https://github.com/Hammerspoon/hammerspoon/releases/download/1.1.1/Hammerspoon-1.1.1.zip"

cleanup() {
  if [[ -n "${TMP_DIR}" && -d "${TMP_DIR}" ]]; then
    rm -rf "${TMP_DIR}"
  fi
  if [[ -n "${HS_TMP}" && -d "${HS_TMP}" ]]; then
    rm -rf "${HS_TMP}"
  fi
}
trap cleanup EXIT

have_hammerspoon() {
  [[ -d /Applications/Hammerspoon.app || -d "${HOME}/Applications/Hammerspoon.app" ]] \
    || command -v hammerspoon >/dev/null 2>&1
}

hammerspoon_zip_url() {
  local api url
  api="$(curl -fsSL --max-time 20 https://api.github.com/repos/Hammerspoon/hammerspoon/releases/latest 2>/dev/null || true)"
  url="$(printf '%s' "$api" | tr ',' '\n' | sed -n 's/.*"browser_download_url": *"\(https:\/\/github.com\/Hammerspoon\/hammerspoon\/releases\/download\/[^"]*\.zip\)".*/\1/p' | head -1)"
  if [[ -n "$url" ]]; then
    printf '%s\n' "$url"
  else
    printf '%s\n' "$HAMMERSPOON_FALLBACK_URL"
  fi
}

install_official_hammerspoon() {
  local url app_src dest_dir
  if ! command -v curl >/dev/null 2>&1; then
    echo "curl is required to download Hammerspoon." >&2
    return 1
  fi

  HS_TMP="$(mktemp -d)"
  url="$(hammerspoon_zip_url)"
  echo "Hammerspoon not found — downloading the official release…"
  echo "  $url"
  if ! curl -fL --retry 3 --retry-delay 2 -o "${HS_TMP}/Hammerspoon.zip" "$url"; then
    echo "Could not download Hammerspoon." >&2
    return 1
  fi
  if ! ditto -x -k "${HS_TMP}/Hammerspoon.zip" "${HS_TMP}/unpacked"; then
    echo "Could not unpack Hammerspoon." >&2
    return 1
  fi

  app_src="${HS_TMP}/unpacked/Hammerspoon.app"
  if [[ ! -d "$app_src" ]]; then
    echo "Downloaded archive did not contain Hammerspoon.app." >&2
    return 1
  fi
  if [[ "$(defaults read "${app_src}/Contents/Info.plist" CFBundleIdentifier 2>/dev/null || true)" != "org.hammerspoon.Hammerspoon" ]]; then
    echo "Downloaded app is not official Hammerspoon." >&2
    return 1
  fi
  if ! codesign --verify --deep --strict "$app_src" >/dev/null 2>&1; then
    echo "Hammerspoon signature check failed." >&2
    return 1
  fi
  if ! spctl --assess --type execute "$app_src" >/dev/null 2>&1; then
    echo "macOS did not accept the Hammerspoon signature." >&2
    return 1
  fi

  dest_dir="/Applications"
  if [[ ! -w "$dest_dir" ]]; then
    dest_dir="${HOME}/Applications"
    mkdir -p "$dest_dir"
  fi
  if ! ditto "$app_src" "${dest_dir}/Hammerspoon.app"; then
    echo "Could not install Hammerspoon into ${dest_dir}." >&2
    return 1
  fi
  echo "Installed: ${dest_dir}/Hammerspoon.app"
}

resolve_source() {
  local here
  here="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || true)"
  if [[ -n "$here" && -f "${here}/hammerspoon/allowsmith.lua" ]]; then
    SRC="${here}/hammerspoon/allowsmith.lua"
    return 0
  fi

  if ! command -v curl >/dev/null 2>&1; then
    echo "error: curl is required for remote install" >&2
    exit 1
  fi

  if [[ "$REPO_SLUG" == "OWNER/allowsmith" ]]; then
    echo "error: set ALLOWSMITH_REPO=youruser/allowsmith before the one-liner," >&2
    echo "       or run ./install.sh from a local clone." >&2
    exit 1
  fi

  TMP_DIR="$(mktemp -d)"
  SRC="${TMP_DIR}/allowsmith.lua"
  echo "Downloading allowsmith.lua from ${REPO_SLUG}@${BRANCH}…"
  curl -fsSL "${RAW_BASE}/hammerspoon/allowsmith.lua" -o "$SRC"
}

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "error: Allowsmith is macOS-only (found $(uname -s))." >&2
  exit 1
fi

echo "==> Allowsmith (Muse Auto Approver) installer (macOS)"

if ! have_hammerspoon; then
  if ! install_official_hammerspoon; then
    if command -v brew >/dev/null 2>&1; then
      echo "Official download failed — installing Hammerspoon via Homebrew…"
      brew install --cask hammerspoon
    else
      echo "Hammerspoon could not be installed automatically."
      echo "Install Hammerspoon: https://www.hammerspoon.org/"
      exit 1
    fi
  fi
fi

if ! have_hammerspoon; then
  echo "Hammerspoon is still missing after install." >&2
  exit 1
fi

resolve_source
mkdir -p "$HS_DIR"
cp "$SRC" "$DEST"
echo "Installed: $DEST"

if [[ -f "$LEGACY_DEST" ]]; then
  rm -f "$LEGACY_DEST"
  echo "Removed legacy: $LEGACY_DEST"
fi

MARKER='require("allowsmith")'
LEGACY_MARKER='require("muse_watcher")'
SNIPPET=$'\n-- Allowsmith (Muse Auto Approver)\nhs.allowAppleScript(true)\npcall(require, "hs.ipc")\nrequire("allowsmith")\n'

if [[ ! -f "$INIT" ]]; then
  printf '%s' "$SNIPPET" > "$INIT"
  echo "Created: $INIT"
elif grep -Fq "$MARKER" "$INIT"; then
  echo "init.lua already loads allowsmith — left unchanged"
elif grep -Fq "$LEGACY_MARKER" "$INIT"; then
  # Portable in-place edit (macOS BSD sed + GNU sed)
  if sed --version >/dev/null 2>&1; then
    sed -i 's/require("muse_watcher")/require("allowsmith")/g; s/-- Muse Auto-Approver/-- Allowsmith (Muse Auto Approver)/g' "$INIT"
  else
    sed -i '' 's/require("muse_watcher")/require("allowsmith")/g; s/-- Muse Auto-Approver/-- Allowsmith (Muse Auto Approver)/g' "$INIT"
  fi
  echo "Migrated init.lua from muse_watcher → allowsmith"
else
  printf '%s' "$SNIPPET" >> "$INIT"
  echo "Appended allowsmith require to $INIT"
fi

# Launch / reload Hammerspoon if possible
open -a Hammerspoon 2>/dev/null || true
if command -v hs >/dev/null 2>&1; then
  sleep 2
  hs -c 'hs.reload()' >/dev/null 2>&1 || true
fi

# Offer Accessibility pane
open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility" 2>/dev/null \
  || open "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility" 2>/dev/null \
  || true

echo
echo "Done."
echo "  1. Enable Hammerspoon under System Settings → Privacy & Security → Accessibility"
echo "  2. Confirm the menu bar shows: Allowsmith: ON"
echo "  3. Click Allowsmith: ON for toggles (which buttons, notify, pause)"
echo "  4. Hotkey: Cmd + Alt + Shift + M"
echo
echo "Tip: set Hammerspoon → Preferences → Launch Hammerspoon at login for 24/7."
