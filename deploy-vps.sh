#!/usr/bin/env bash
set -euo pipefail

ENV_FILE="${1:-./frp.env}"

if [ ! -f "$ENV_FILE" ]; then
  echo "env file not found: $ENV_FILE"
  exit 1
fi

source "$ENV_FILE"

: "${FRP_VERSION:?missing FRP_VERSION in env file}"
: "${FRPS_BIND_PORT:?missing FRPS_BIND_PORT in env file}"
: "${FRP_TOKEN:?missing FRP_TOKEN in env file}"

PROXY_BIND_ADDR="${PROXY_BIND_ADDR:-0.0.0.0}"

ARCH="$(uname -m)"
case "$ARCH" in
  x86_64) FRP_ARCH="amd64" ;;
  aarch64|arm64) FRP_ARCH="arm64" ;;
  *) echo "unsupported arch: $ARCH"; exit 1 ;;
esac

OS="linux"
FRP_DIR="frp_${FRP_VERSION}_${OS}_${FRP_ARCH}"
FRP_TAR="${FRP_DIR}.tar.gz"
FRP_URL="https://github.com/fatedier/frp/releases/download/v${FRP_VERSION}/${FRP_TAR}"

echo "[1/5] install packages"
sudo apt update
sudo apt install -y curl wget tar

echo "[2/5] install frps"
cd /tmp
rm -rf "$FRP_DIR" "$FRP_TAR"
wget -q "$FRP_URL"
tar -xzf "$FRP_TAR"

sudo install -m 755 "$FRP_DIR/frps" /usr/local/bin/frps
sudo mkdir -p /etc/frp

echo "[3/5] backup old config"
TS="$(date +%Y%m%d-%H%M%S)"
sudo cp -a /etc/frp/frps.toml "/etc/frp/frps.toml.bak.${TS}" 2>/dev/null || true

echo "[4/5] write /etc/frp/frps.toml"
sudo tee /etc/frp/frps.toml >/dev/null <<FRPS
bindAddr = "0.0.0.0"
bindPort = ${FRPS_BIND_PORT}

proxyBindAddr = "${PROXY_BIND_ADDR}"

auth.method = "token"
auth.token = "${FRP_TOKEN}"
FRPS

echo "[5/5] write systemd service"
sudo tee /etc/systemd/system/frps.service >/dev/null <<'SERVICE'
[Unit]
Description=frp server
After=network.target

[Service]
Type=simple
ExecStart=/usr/local/bin/frps -c /etc/frp/frps.toml
Restart=always
RestartSec=3
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
SERVICE

sudo systemctl daemon-reload

echo "restart frps"
sudo systemctl stop frps >/dev/null 2>&1 || true
sudo pkill frps >/dev/null 2>&1 || true
sudo systemctl enable frps
sudo systemctl start frps

echo
echo "VPS frps deployed."
echo
echo "Current config:"
echo "  frps control port: ${FRPS_BIND_PORT}"
echo "  proxyBindAddr:     ${PROXY_BIND_ADDR}"
echo
echo "Firewall/security group:"
echo "  Open TCP ${FRPS_BIND_PORT} for frpc connection."

if [ "$PROXY_BIND_ADDR" = "0.0.0.0" ] || [ "$PROXY_BIND_ADDR" = "::" ]; then
  echo "  Also open each frpc remotePort you define on the client."
else
  echo "  remotePort will bind to ${PROXY_BIND_ADDR}, so public users cannot access it directly."
fi

echo
echo "Check:"
echo "  sudo systemctl status frps --no-pager"
echo "  sudo journalctl -u frps -n 100 --no-pager"
echo "  sudo ss -lntp | grep frps"
