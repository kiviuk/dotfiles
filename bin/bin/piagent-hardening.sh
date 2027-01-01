#!/usr/bin/env bash
# Harden piagent access for the shared Pi environment.
#
# This script is meant to run as root. It:
#   1. Makes shared mobe files read-only for group pi.
#   2. Keeps auth.json private and immutable for mobe.
#   3. Blocks SSH login for piagent.
#   4. Removes privileged group membership and checks sudo rules.
#
# Copy to a root-owned path and run as root:
#   sudo install -o root -g root -m 0700 /srv/piagent/bin/piagent-hardening.sh /root/piagent-hardening.sh
#   sudo /root/piagent-hardening.sh
set -euo pipefail

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

# Account that runs the Pi agent.
PIAGENT_USER="piagent"

# Owner account for shared files and auth.json.
MOBE_USER="mobe"

# Group that gets read-only access to shared mobe directories.
SHARED_GROUP="pi"

# Pi user's home directory.
PI_HOME="/home/piagent"

# Pi state directory and agent directory.
PI_DOT_DIR="$PI_HOME/.pi"
AGENT_DIR="$PI_DOT_DIR/agent"

# OpenRouter credentials. This file must be private and immutable.
AUTH_FILE="$AGENT_DIR/auth.json"

# Source directory for dotfiles.
DOTFILES="/home/mobe/dotfiles"

# Script that creates bind mounts and applies ACLs.
PI_BIND="$DOTFILES/bin/bin/pi-bind"

# Shared mobe directories are discovered from active bind mounts under
# /srv/piagent after the prerequisite checks.
SOURCE_DIRS=()

# Main OpenSSH configuration file.
SSHD_CONFIG="/etc/ssh/sshd_config"

# Drop-in file read by sshd via "Include /etc/ssh/sshd_config.d/*.conf".
# The script writes "DenyUsers piagent" here.
SSHD_DROPIN="/etc/ssh/sshd_config.d/00-deny-piagent.conf"

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

# Print an error message and stop the script.
die() {
  echo "ERROR: $*" >&2
  exit 1
}

# Print a section header.
log() {
  echo "==> $*"
}

# ---------------------------------------------------------------------------
# Preconditions
# ---------------------------------------------------------------------------

# All changes need root because they touch ownership, ACLs, and system config.
if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
  die "run this script as root (sudo)"
fi

# Check that the required accounts and group exist.
id "$PIAGENT_USER" >/dev/null 2>&1 || die "user $PIAGENT_USER does not exist"
id "$MOBE_USER" >/dev/null 2>&1 || die "user $MOBE_USER does not exist"
getent group "$SHARED_GROUP" >/dev/null || die "group $SHARED_GROUP does not exist"

# Check that all required commands are installed.
for cmd in setfacl sshd sudo gpasswd systemctl python3 find grep chattr lsattr awk findmnt; do
  command -v "$cmd" >/dev/null || die "missing command: $cmd"
done

# Discover active bind mounts under /srv/piagent whose source is under
# /home/mobe. This covers new shared directories without editing the script.
mapfile -t SOURCE_DIRS < <(
  findmnt -rn -o FSROOT,TARGET |
    awk '$2 ~ /^\/srv\/piagent\// && $1 ~ /^\/home\/mobe(\/|$)/ {print $1}' |
    sort -u
)

# Stop if no shared mobe directories are mounted.
if [[ ${#SOURCE_DIRS[@]} -eq 0 ]]; then
  die "no shared mobe bind mounts found under /srv/piagent"
fi

# Check that the agent directory exists.
[[ -d "$AGENT_DIR" ]] || die "missing agent directory: $AGENT_DIR"

# Check that all discovered shared source directories exist.
for dir in "${SOURCE_DIRS[@]}"; do
  [[ -d "$dir" ]] || die "missing source directory: $dir"
done

# Check that pi-bind exists before modifying it.
[[ -f "$PI_BIND" ]] || die "missing pi-bind: $PI_BIND"

# ---------------------------------------------------------------------------
# Step 4a: remove piagent from privileged groups
# ---------------------------------------------------------------------------

log "Step 4a: removing $PIAGENT_USER from privileged groups"

# If piagent is in wheel, sudo, or admin, remove it from that group.
for group in wheel sudo admin; do
  if getent group "$group" >/dev/null; then
    if id -nG "$PIAGENT_USER" | tr ' ' '\n' | grep -qx "$group"; then
      gpasswd -d "$PIAGENT_USER" "$group" >/dev/null
      echo "Removed $PIAGENT_USER from group $group"
    fi
  fi
done

# ---------------------------------------------------------------------------
# Step 4b: check for passwordless sudo
# ---------------------------------------------------------------------------

log "Step 4b: checking sudo rules for NOPASSWD"

# List piagent's sudo rules without prompting for a password.
# If any rule contains NOPASSWD, stop because piagent could gain root.
sudo_output="$(sudo -n -l -U "$PIAGENT_USER" 2>/dev/null || true)"
if grep -q 'NOPASSWD' <<<"$sudo_output"; then
  printf '%s\n' "$sudo_output" >&2
  die "NOPASSWD sudo rule applies to $PIAGENT_USER. Remove it and run this script again."
fi
echo "No NOPASSWD rule applies to $PIAGENT_USER."

# ---------------------------------------------------------------------------
# Step 1a: patch pi-bind to grant read-only group access
# ---------------------------------------------------------------------------

log "Step 1a: patching pi-bind to grant read-only group access"

# Update pi-bind so new bind mounts grant group pi read-only access (rX),
# not read-write access (rwX).
python3 - "$PI_BIND" <<'PY'
from pathlib import Path
import sys

# Read the pi-bind script from the path passed by the shell.
path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")

# Match the old read-write ACL lines in pi-bind.
old_recursive = 'sudo setfacl -R -m "g:${GROUP}:rwX" "$src"'
old_default = 'sudo find "$src" -type d -exec setfacl -m "d:g:${GROUP}:rwX" {} +'

# Replacement lines with read-only group access.
new_recursive = 'sudo setfacl -R -m "g:${GROUP}:rX" "$src"'
new_default = 'sudo find "$src" -type d -exec setfacl -m "d:g:${GROUP}:rX" {} +'

changed = False

# Replace the old recursive ACL line if it is still present.
if old_recursive in text:
    text = text.replace(old_recursive, new_recursive)
    changed = True

# Replace the old default ACL line if it is still present.
if old_default in text:
    text = text.replace(old_default, new_default)
    changed = True

# Refuse to continue if any read-write group ACL line remains.
if ':rwX"' in text:
    raise SystemExit("unexpected rwX ACL pattern remains in pi-bind")

# Write the patched file only if something changed.
if changed:
    path.write_text(text, encoding="utf-8")
    print("Patched pi-bind ACL lines to use rX.")
else:
    print("pi-bind already uses rX ACL lines.")
PY

# ---------------------------------------------------------------------------
# Step 1b: set read-only group ACLs on shared mobe directories
# ---------------------------------------------------------------------------

log "Step 1b: setting read-only group ACLs on shared mobe directories"

# Apply rX to existing files and directories, then set the same default
# ACL for new directories. Group pi must not write to mobe files.
for dir in "${SOURCE_DIRS[@]}"; do
  setfacl -R -m "g:${SHARED_GROUP}:rX" -- "$dir"
  find "$dir" -type d -exec setfacl -m "d:g:${SHARED_GROUP}:rX" {} +
done

# ---------------------------------------------------------------------------
# Step 3: deny SSH login for piagent
# ---------------------------------------------------------------------------

log "Step 3: denying SSH login for $PIAGENT_USER"

# Check that sshd_config exists and includes the drop-in directory.
[[ -f "$SSHD_CONFIG" ]] || die "missing file: $SSHD_CONFIG"
grep -Eq '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf' "$SSHD_CONFIG" \
  || die "sshd_config does not include /etc/ssh/sshd_config.d/*.conf"
[[ -d "$(dirname "$SSHD_DROPIN")" ]] || die "missing directory: $(dirname "$SSHD_DROPIN")"

# Save the previous drop-in content so we can restore it if sshd -t fails.
had_previous=0
previous=""
if [[ -f "$SSHD_DROPIN" ]]; then
  had_previous=1
  previous="$(cat "$SSHD_DROPIN")"
fi

# Write the deny rule and set safe ownership and permissions.
printf '%s\n' "DenyUsers $PIAGENT_USER" > "$SSHD_DROPIN"
chown root:root "$SSHD_DROPIN"
chmod 0644 "$SSHD_DROPIN"

# Validate the full sshd configuration. Restore the old drop-in on failure.
if ! sshd -t; then
  if [[ $had_previous -eq 1 ]]; then
    printf '%s\n' "$previous" > "$SSHD_DROPIN"
  else
    : > "$SSHD_DROPIN"
  fi
  die "sshd configuration test failed; restored previous drop-in"
fi

# Reload sshd only if it is active. Otherwise the file applies at next start.
if systemctl is-active --quiet sshd; then
  systemctl reload sshd
  echo "Reloaded sshd."
else
  echo "sshd is not active; configuration will apply on next start."
fi

# ---------------------------------------------------------------------------
# Auth: restrict and lock auth.json for mobe only
# ---------------------------------------------------------------------------

log "Auth: restricting and locking auth.json for $MOBE_USER only"

# Clear old immutable flags so this script can run again safely.
chattr -i "$AUTH_FILE" 2>/dev/null || true
chattr -i "$PI_DOT_DIR" 2>/dev/null || true

# Create an empty auth.json if it does not exist yet.
if [[ ! -e "$AUTH_FILE" ]]; then
  printf '{}\n' > "$AUTH_FILE"
fi

# Remove extended ACLs, then set owner mobe and mode 0640.
# Only mobe can read or write auth.json. piagent can only read it.
# Directory /home/piagent/.pi/agent is mobe:piagent 3770 with the
# sticky bit, so piagent cannot delete or rename the mobe-owned auth.json.
setfacl -b "$AUTH_FILE"
chown "${MOBE_USER}:${PIAGENT_USER}" "$AUTH_FILE"
chmod 0640 "$AUTH_FILE"

# Make the agent directory mobe:piagent mode 3770.
# The setgid bit keeps group piagent. The sticky bit stops piagent from
# deleting or replacing files owned by mobe, including auth.json.
chown "${MOBE_USER}:${PIAGENT_USER}" "$AGENT_DIR"
chmod 3770 "$AGENT_DIR"

# Prevent piagent from renaming ~/.pi or replacing auth.json.
chattr +i "$PI_DOT_DIR"
chattr +i "$AUTH_FILE"

# Verify that both immutable flags are set.
for path in "$PI_DOT_DIR" "$AUTH_FILE"; do
  attributes="$(lsattr -d "$path" | awk '{print $1}')"
  [[ "$attributes" == *i* ]] || die "immutable flag is not set on $path"
done

# Print the final state and a recovery hint.
echo "auth.json is now ${MOBE_USER}:${PIAGENT_USER} mode 0640."
echo "The agent directory is ${MOBE_USER}:${PIAGENT_USER} mode 3770."
echo "Both $PI_DOT_DIR and $AUTH_FILE have the immutable flag."
echo "If Pi cannot start because it cannot read auth.json, run:"
echo "  sudo chattr -i $AUTH_FILE"
echo "  sudo chown ${MOBE_USER}:${PIAGENT_USER} $AUTH_FILE"
echo "  sudo chmod 0640 $AUTH_FILE"
echo "  sudo chattr +i $AUTH_FILE"

# ---------------------------------------------------------------------------
# Finished
# ---------------------------------------------------------------------------

log "Done."
