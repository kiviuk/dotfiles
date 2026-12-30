#!/usr/bin/env bash
# Connect the KeePassXC-Browser extension in the Helium automation profile to
# the KeePassXC vault through native messaging.
#
# How the connection works
# ------------------------
# Helium (Chromium) reads native messaging host manifests from the user data
# directory:
#   <user-data-dir>/NativeMessagingHosts/
# The automation profile uses:
#   /home/mobe/.config/helium-automation
# So the manifest for this profile must be:
#   /home/mobe/.config/helium-automation/NativeMessagingHosts/org.keepassxc.keepassxc_browser.json
#
# The normal Helium profile reads the same file name from:
#   /home/mobe/.config/net.imput.helium/NativeMessagingHosts/
# A manifest in one user data directory is not visible to another user data
# directory. This was the missing part for the automation profile.
#
# Manifest fields:
#   name:            org.keepassxc.keepassxc_browser
#   path:            /usr/bin/keepassxc-proxy
#   type:            stdio
#   allowed_origins: chrome-extension://oboonakemofpalcgghocfoadofidjkkk/
#                    chrome-extension://pdffhmdngciaglkoonimfcmckehcpafo/
#
# KeePassXC requirements:
# - Enable browser integration in KeePassXC:
#   Settings > Browser Integration > Enable browser integration.
#   This writes [Browser] Enabled=true in ~/.config/keepassxc/keepassxc.ini.
# - KeePassXC must run and the vault must be unlocked when the extension
#   connects.
#
# Extension requirements:
# - Install KeePassXC-Browser in the automation profile.
#   The extension ID is oboonakemofpalcgghocfoadofidjkkk.
#
# Steps to connect
# ----------------
# 1. Run this script. It writes the manifest and checks the local state.
# 2. Close every Helium window that uses the automation profile.
# 3. Start Helium with the automation profile, for example:
#    python3 /home/mobe/bin/helium-automation/run-helium-automation-profile.py
# 4. Open the KeePassXC-Browser popup and click Connect.
# 5. Give the connection a name and approve it in the KeePassXC window.
# 6. Check the proxy process:
#    pgrep -a keepassxc-proxy
#    Each connected browser profile has one keepassxc-proxy process with the
#    argument chrome-extension://oboonakemofpalcgghocfoadofidjkkk/.
#
# The script is safe to run again.

set -euo pipefail

PROFILE_DIR="${HELIUM_AUTOMATION_PROFILE:-/home/mobe/.config/helium-automation}"
DEFAULT_HELIUM_DIR="${HELIUM_DEFAULT_PROFILE:-/home/mobe/.config/net.imput.helium}"
CHROMIUM_DIR="${CHROMIUM_PROFILE:-/home/mobe/.config/chromium}"
KEEPASSXC_INI="${KEEPASSXC_CONFIG:-/home/mobe/.config/keepassxc/keepassxc.ini}"
PROXY_PATH="${KEEPASSXC_PROXY:-/usr/bin/keepassxc-proxy}"
HOST_NAME="org.keepassxc.keepassxc_browser"
EXTENSION_ID="oboonakemofpalcgghocfoadofidjkkk"
LEGACY_EXTENSION_ID="pdffhmdngciaglkoonimfcmckehcpafo"
HOSTS_DIR="$PROFILE_DIR/NativeMessagingHosts"
MANIFEST="$HOSTS_DIR/$HOST_NAME.json"

info() { printf 'ok: %s\n' "$1"; }
warn() { printf 'warn: %s\n' "$1" >&2; }
fail() { printf 'fail: %s\n' "$1" >&2; exit 1; }

install_manifest() {
  mkdir -p "$HOSTS_DIR"

  local source_manifest=""
  local candidate
  for candidate in \
    "$DEFAULT_HELIUM_DIR/NativeMessagingHosts/$HOST_NAME.json" \
    "$CHROMIUM_DIR/NativeMessagingHosts/$HOST_NAME.json"; do
    if [[ -f "$candidate" ]]; then
      source_manifest="$candidate"
      break
    fi
  done

  if [[ -n "$source_manifest" ]]; then
    cp "$source_manifest" "$MANIFEST"
    info "copied $source_manifest to $MANIFEST"
  else
    cat > "$MANIFEST" <<EOF
{
    "allowed_origins": [
        "chrome-extension://$LEGACY_EXTENSION_ID/",
        "chrome-extension://$EXTENSION_ID/"
    ],
    "description": "KeePassXC integration with native messaging support",
    "name": "$HOST_NAME",
    "path": "$PROXY_PATH",
    "type": "stdio"
}
EOF
    info "wrote $MANIFEST"
  fi
}

check_manifest() {
  if [[ ! -x "$PROXY_PATH" ]]; then
    fail "proxy is missing or not executable: $PROXY_PATH"
  fi
  info "proxy exists: $PROXY_PATH"

  if ! grep -q "\"name\": \"$HOST_NAME\"" "$MANIFEST"; then
    fail "manifest has the wrong name: $MANIFEST"
  fi

  if ! grep -q "chrome-extension://$EXTENSION_ID/" "$MANIFEST"; then
    fail "manifest does not allow extension $EXTENSION_ID"
  fi
  info "manifest allows extension $EXTENSION_ID"
}

check_extension() {
  if [[ -d "$PROFILE_DIR/Default/Extensions/$EXTENSION_ID" ]]; then
    info "extension $EXTENSION_ID is installed in $PROFILE_DIR"
  else
    warn "extension $EXTENSION_ID is not in $PROFILE_DIR/Default/Extensions"
    warn "Install KeePassXC-Browser in the automation profile."
  fi
}

check_keepassxc_config() {
  if [[ ! -f "$KEEPASSXC_INI" ]]; then
    warn "KeePassXC config not found: $KEEPASSXC_INI"
    return
  fi
  if sed -n '/^\[Browser\]/,/^\[/p' "$KEEPASSXC_INI" | grep -q '^Enabled=true$'; then
    info "KeePassXC browser integration is enabled"
  else
    warn "KeePassXC browser integration is not enabled in $KEEPASSXC_INI"
    warn "Enable it in KeePassXC: Settings > Browser Integration."
  fi
}

check_processes() {
  if pgrep -x keepassxc >/dev/null 2>&1; then
    info "KeePassXC is running"
  else
    warn "KeePassXC is not running. Start it and unlock the vault."
  fi

  local count
  count="$(pgrep -fc "keepassxc-proxy chrome-extension://$EXTENSION_ID/" || true)"
  info "keepassxc-proxy processes for $EXTENSION_ID: $count"
  info "one process exists per connected browser profile"
}

print_next_steps() {
  cat <<EOF

Next steps:
1. Close every Helium window that uses $PROFILE_DIR.
2. Start Helium with the automation profile, for example:
   python3 /home/mobe/bin/helium-automation/run-helium-automation-profile.py
3. Open the KeePassXC-Browser popup and click Connect.
4. Give the connection a name and approve it in the KeePassXC window.
5. Run 'pgrep -a keepassxc-proxy' and check for:
   chrome-extension://$EXTENSION_ID/
EOF
}

main() {
  install_manifest
  check_manifest
  check_extension
  check_keepassxc_config
  check_processes
  print_next_steps
}

main "$@"
