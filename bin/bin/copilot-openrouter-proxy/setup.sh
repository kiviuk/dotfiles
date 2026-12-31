#!/usr/bin/env bash
set -euo pipefail

# Install the GitHub Copilot bridge for piagent.
# Run as root from the directory that holds proxy.py:
#   sudo bash setup.sh

SERVICE_NAME="${SERVICE_NAME:-github-copilot-proxy}"
SERVICE_USER="$SERVICE_NAME"
SERVICE_GROUP="$SERVICE_NAME"
INSTALL_DIR="/opt/$SERVICE_NAME"
CONFIG_DIR="/etc/$SERVICE_NAME"
TOKEN_FILE="$CONFIG_DIR/token"
LISTEN_ADDR="127.0.0.1"
LISTEN_PORT="8788"
ENTERPRISE_DOMAIN="${COPILOT_ENTERPRISE_DOMAIN:-}"
PI_USER="${PI_USER:-piagent}"

TOKEN_SOURCE="auto"
TOKEN_SOURCE_PATH=""

usage() {
  cat <<EOF
Usage: sudo bash $0 [options]

Options:
  --auth-json PATH   Read the token from a Pi auth.json file.
  --token-file PATH  Read the raw GitHub OAuth token from a file.
  --prompt-token     Ask for the token on the terminal without echo.
                     This is the default when no token file exists.
  --enterprise-domain DOMAIN
                     GitHub Enterprise domain, for example company.ghe.com.
                     This value is required.
  -h, --help         Show this help.

The service name and paths use github-copilot-proxy by default.
Set SERVICE_NAME=copilot-proxy in the environment to use the short name.
The service runs as the github-copilot-proxy user and group.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --auth-json)
      [[ $# -ge 2 ]] || { echo "--auth-json needs a path" >&2; exit 2; }
      TOKEN_SOURCE="auth-json"
      TOKEN_SOURCE_PATH="$2"
      shift 2
      ;;
    --token-file)
      [[ $# -ge 2 ]] || { echo "--token-file needs a path" >&2; exit 2; }
      TOKEN_SOURCE="token-file"
      TOKEN_SOURCE_PATH="$2"
      shift 2
      ;;
    --prompt-token)
      TOKEN_SOURCE="prompt"
      shift
      ;;
    --enterprise-domain)
      [[ $# -ge 2 ]] || { echo "--enterprise-domain needs a domain" >&2; exit 2; }
      ENTERPRISE_DOMAIN="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
  echo "Run this script as root: sudo bash $0" >&2
  exit 1
fi

if [[ ! "$SERVICE_NAME" =~ ^[A-Za-z0-9_.-]+$ ]]; then
  echo "Invalid SERVICE_NAME: $SERVICE_NAME" >&2
  exit 1
fi

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
SRC_PROXY="$SCRIPT_DIR/proxy.py"
[[ -f "$SRC_PROXY" ]] || { echo "Missing required file: $SRC_PROXY" >&2; exit 1; }

PYTHON="$(command -v python3 || true)"
[[ -n "$PYTHON" ]] || { echo "python3 is required" >&2; exit 1; }

token_from_auth_json() {
  "$PYTHON" - "$1" <<'PY'
import json
import sys

path = sys.argv[1]
try:
    with open(path, "r", encoding="utf-8") as f:
        data = json.load(f)
except OSError as exc:
    raise SystemExit("cannot read %s: %s" % (path, exc))
except ValueError as exc:
    raise SystemExit("invalid JSON in %s: %s" % (path, exc))

entry = data.get("github-copilot")
if not isinstance(entry, dict):
    raise SystemExit("no github-copilot entry in %s" % path)
token = entry.get("refresh") or entry.get("access")
if not isinstance(token, str) or not token.strip():
    raise SystemExit("no github-copilot token in %s" % path)
print(token.strip())
PY
}

enterprise_from_auth_json() {
  "$PYTHON" - "$1" <<'PY'
import json
import sys

path = sys.argv[1]
try:
    with open(path, "r", encoding="utf-8") as f:
        data = json.load(f)
except (OSError, ValueError) as exc:
    raise SystemExit("cannot read %s: %s" % (path, exc))
entry = data.get("github-copilot")
if isinstance(entry, dict):
    value = entry.get("enterpriseUrl")
    if isinstance(value, str):
        print(value.strip())
PY
}

normalize_domain() {
  "$PYTHON" - "$1" <<'PY'
import sys
import urllib.parse

value = sys.argv[1].strip()
if not value:
    raise SystemExit(0)
url = value if "://" in value else "https://" + value
try:
    host = urllib.parse.urlsplit(url).hostname
except ValueError:
    host = None
if not host:
    raise SystemExit("invalid GitHub Enterprise domain: %s" % value)
print(host)
PY
}

write_token() {
  local token
  token="$(printf '%s' "$1" | tr -d '[:space:]')"
  if [[ -z "$token" ]]; then
    echo "The GitHub token is empty" >&2
    exit 1
  fi
  ( umask 077; printf '%s\n' "$token" > "$TOKEN_FILE" )
  chown root:"$SERVICE_GROUP" "$TOKEN_FILE"
  chmod 0640 "$TOKEN_FILE"
}

# 1. Create the proxy user and folders.
if ! id -u "$SERVICE_USER" >/dev/null 2>&1; then
  if getent group "$SERVICE_GROUP" >/dev/null; then
    useradd --system --gid "$SERVICE_GROUP" --no-create-home --home-dir /nonexistent --shell /usr/bin/nologin "$SERVICE_USER"
  else
    useradd --system --user-group --no-create-home --home-dir /nonexistent --shell /usr/bin/nologin "$SERVICE_USER"
  fi
fi
if ! getent group "$SERVICE_GROUP" >/dev/null; then
  groupadd --system "$SERVICE_GROUP"
fi

install -d -m 0755 -o root -g root "$INSTALL_DIR"
install -d -m 0750 -o root -g "$SERVICE_GROUP" "$CONFIG_DIR"
install -o root -g root -m 0644 "$SRC_PROXY" "$INSTALL_DIR/proxy.py"

# 2. Store the GitHub OAuth token.
if [[ "$TOKEN_SOURCE" == "auto" ]]; then
  if [[ -s "$TOKEN_FILE" ]]; then
    chown root:"$SERVICE_GROUP" "$TOKEN_FILE"
    chmod 0640 "$TOKEN_FILE"
    echo "Keeping the existing token file: $TOKEN_FILE"
  else
    TOKEN_SOURCE="prompt"
  fi
fi

if [[ "$TOKEN_SOURCE" == "auth-json" ]]; then
  if [[ -z "$ENTERPRISE_DOMAIN" ]]; then
    ENTERPRISE_DOMAIN="$(enterprise_from_auth_json "$TOKEN_SOURCE_PATH")"
  fi
  token="$(token_from_auth_json "$TOKEN_SOURCE_PATH")"
  write_token "$token"
  unset token
  echo "Installed the token from $TOKEN_SOURCE_PATH"
elif [[ "$TOKEN_SOURCE" == "token-file" ]]; then
  [[ -r "$TOKEN_SOURCE_PATH" ]] || {
    echo "Cannot read token file: $TOKEN_SOURCE_PATH" >&2
    exit 1
  }
  token="$(cat "$TOKEN_SOURCE_PATH")"
  write_token "$token"
  unset token
  echo "Installed the token from $TOKEN_SOURCE_PATH"
elif [[ "$TOKEN_SOURCE" == "prompt" ]]; then
  [[ -t 0 ]] || {
    echo "No token at $TOKEN_FILE and no terminal for a prompt." >&2
    echo "Use --token-file PATH, --auth-json PATH, or --prompt-token." >&2
    exit 1
  }
  if [[ -z "$ENTERPRISE_DOMAIN" ]]; then
    read -r -p "GitHub Enterprise domain: " ENTERPRISE_DOMAIN
  fi
  read -r -s -p "GitHub OAuth token: " token
  echo
  write_token "$token"
  unset token
  echo "Installed the token from the terminal"
fi

ENTERPRISE_DOMAIN="${ENTERPRISE_DOMAIN:?GitHub Enterprise domain is required. Use --enterprise-domain DOMAIN, --auth-json PATH, or COPILOT_ENTERPRISE_DOMAIN.}"
ENTERPRISE_DOMAIN="$(normalize_domain "$ENTERPRISE_DOMAIN")"

# 3. Install and start the systemd unit.
UNIT_PATH="/etc/systemd/system/$SERVICE_NAME.service"
cat > "$UNIT_PATH" <<UNIT
[Unit]
Description=GitHub Copilot localhost token-injecting bridge
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=$SERVICE_USER
Group=$SERVICE_GROUP
Environment=COPILOT_TOKEN_FILE=$TOKEN_FILE
Environment=COPILOT_ENTERPRISE_DOMAIN=$ENTERPRISE_DOMAIN
Environment=LISTEN_ADDR=$LISTEN_ADDR
Environment=LISTEN_PORT=$LISTEN_PORT
ExecStart=$PYTHON $INSTALL_DIR/proxy.py
Restart=on-failure
RestartSec=2
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
PrivateDevices=yes
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectControlGroups=yes
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX

[Install]
WantedBy=multi-user.target
UNIT
chown root:root "$UNIT_PATH"
chmod 0644 "$UNIT_PATH"

systemctl daemon-reload
systemctl enable "$SERVICE_NAME.service"
systemctl restart "$SERVICE_NAME.service"

# 4. Check the service and the secret boundary.
if ! systemctl is-active --quiet "$SERVICE_NAME.service"; then
  echo "Service $SERVICE_NAME.service is not active." >&2
  systemctl status "$SERVICE_NAME.service" --no-pager >&2 || true
  exit 1
fi
echo "Service $SERVICE_NAME.service is active on $LISTEN_ADDR:$LISTEN_PORT"

if command -v curl >/dev/null 2>&1; then
  code=""
  for attempt in 1 2 3 4 5 6 7 8 9 10; do
    code="$(curl -sS -m 5 -o /dev/null -w '%{http_code}' \
      -H 'Authorization: Bearer local-dummy' \
      "http://$LISTEN_ADDR:$LISTEN_PORT/v1/models" 2>/dev/null || true)"
    if [[ -n "$code" && "$code" != "000" ]]; then
      break
    fi
    sleep 0.5
  done
  case "$code" in
    2*) echo "GET /v1/models returned HTTP $code" ;;
    *) echo "WARNING: GET /v1/models returned HTTP ${code:-000}." \
            "Check: journalctl -u $SERVICE_NAME.service" >&2 ;;
  esac
fi

if id -u "$PI_USER" >/dev/null 2>&1; then
  if id -nG "$PI_USER" | tr ' ' '\n' | grep -qx "$SERVICE_GROUP"; then
    echo "WARNING: $PI_USER is in group $SERVICE_GROUP" >&2
  fi
  if command -v runuser >/dev/null 2>&1; then
    if runuser -u "$PI_USER" -- head -c 1 "$TOKEN_FILE" >/dev/null 2>&1; then
      echo "WARNING: $PI_USER can read $TOKEN_FILE" >&2
    else
      echo "Boundary check: $PI_USER cannot read $TOKEN_FILE"
    fi
  fi
fi

echo "Service $SERVICE_NAME.service setup is complete."
