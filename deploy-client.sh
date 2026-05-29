#!/usr/bin/env bash
set -euo pipefail

ENV_FILE="${1:-./frp.env}"

if [ ! -f "$ENV_FILE" ]; then
  echo "env file not found: $ENV_FILE"
  exit 1
fi

source "$ENV_FILE"

OS_RAW="$(uname -s)"

if [ "$OS_RAW" != "Darwin" ]; then
  echo "this script is for macOS only"
  exit 1
fi

CONFIG_DIR="$HOME/.config/frp"
FRPC_CONFIG="$CONFIG_DIR/frpc.toml"
PLIST="$HOME/Library/LaunchAgents/com.frp.frpc.plist"

echo "[1/5] check Homebrew"
if ! command -v brew >/dev/null 2>&1; then
  echo "Homebrew not found. Install it first:"
  echo '/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"'
  exit 1
fi

echo "[2/5] install frpc via Homebrew"
brew list frpc >/dev/null 2>&1 || brew install frpc
brew upgrade frpc || true

FRPC_BIN="$(brew --prefix)/bin/frpc"

if [ ! -x "$FRPC_BIN" ]; then
  echo "frpc not found at: $FRPC_BIN"
  exit 1
fi

echo "[3/5] write frpc config"
mkdir -p "$CONFIG_DIR"

cat > "$FRPC_CONFIG" <<FRPC_HEAD
serverAddr = "${VPS_IP}"
serverPort = ${FRPS_BIND_PORT}

auth.method = "token"
auth.token = "${FRP_TOKEN}"

transport.protocol = "tcp"
transport.proxyURL = "socks5://${HYSTERIA_SOCKS5}"
transport.poolCount = 5

FRPC_HEAD

while IFS='|' read -r name local_ip local_port remote_port; do
  [ -z "${name// }" ] && continue
  [[ "$name" =~ ^# ]] && continue

  if [ -z "${local_ip:-}" ] || [ -z "${local_port:-}" ] || [ -z "${remote_port:-}" ]; then
    echo "invalid service line: ${name}|${local_ip}|${local_port}|${remote_port}"
    exit 1
  fi

  cat >> "$FRPC_CONFIG" <<FRPC_PROXY
[[proxies]]
name = "${name}"
type = "tcp"
localIP = "${local_ip}"
localPort = ${local_port}
remotePort = ${remote_port}

FRPC_PROXY
done <<< "$SERVICES"

echo "[4/5] check Hysteria2 SOCKS5"
HOST="${HYSTERIA_SOCKS5%:*}"
PORT="${HYSTERIA_SOCKS5##*:}"

if command -v nc >/dev/null 2>&1; then
  if nc -z "$HOST" "$PORT"; then
    echo "SOCKS5 reachable: ${HYSTERIA_SOCKS5}"
  else
    echo "warning: SOCKS5 ${HYSTERIA_SOCKS5} is not reachable"
    echo "start Hysteria2 client first"
  fi
fi

echo "[5/5] setup launchd service"

cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
 "http://www.apple.com/DTDs/PropertyList-1.0.dtd"\>
<plist version="1.0">
  <dict>
    <key>Label</key>
    <string>com.frp.frpc</string>

    <key>ProgramArguments</key>
    <array>
      <string>${FRPC_BIN}</string>
      <string>-c</string>
      <string>${FRPC_CONFIG}</string>
    </array>

    <key>RunAtLoad</key>
    <true/>

    <key>KeepAlive</key>
    <true/>

    <key>StandardOutPath</key>
    <string>/tmp/frpc.log</string>

    <key>StandardErrorPath</key>
    <string>/tmp/frpc.err</string>
  </dict>
</plist>
PLIST

launchctl bootout "gui/$(id -u)" "$PLIST" >/dev/null 2>&1 || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
launchctl kickstart -k "gui/$(id -u)/com.frp.frpc"

echo
echo "macOS frpc deployed."
echo
echo "Config:"
echo "  ${FRPC_CONFIG}"
echo
echo "Logs:"
echo "  tail -f /tmp/frpc.log /tmp/frpc.err"
echo
echo "Public endpoints:"
while IFS='|' read -r name local_ip local_port remote_port; do
  [ -z "${name// }" ] && continue
  [[ "$name" =~ ^# ]] && continue
  echo "  ${name}: ${VPS_IP}:${remote_port} -> ${local_ip}:${local_port}"
done <<< "$SERVICES"
