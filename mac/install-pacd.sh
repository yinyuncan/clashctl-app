#!/bin/bash
# Compile clashctl-pacd and install it as a keep-alive LaunchAgent (starts at login).
# Reads defaults from repo-root .env (if present); shell env vars override .env.
#
# Configurable via .env / environment:
#   CLASHCTL_PAC_PORT     PAC 服务监听端口 (默认 7895)
#   CLASHCTL_PROXY_HOST   Clash 代理主机；留空则 pacd 启动时自动探测本机 Tailscale IP
#   CLASHCTL_PROXY_PORT   Clash 代理端口 (默认 7890)
#   CLASHCTL_PACD_LABEL   LaunchAgent 标签 (默认 com.clashctl.pacd)
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

load_env() {
  local file="$1"
  [ -f "$file" ] || return 0
  while IFS='=' read -r k v; do
    [[ -z "$k" || "$k" =~ ^[[:space:]]*# ]] && continue
    k="${k// /}"
    v="${v%$'\r'}"
    v="${v#\"}"; v="${v%\"}"
    v="${v#\'}"; v="${v%\'}"
    if [ -z "${!k+x}" ]; then
      export "$k=$v"
    fi
  done < "$file"
}

load_env "$ROOT/.env"

INSTALL_DIR="$HOME/.local/bin"
BIN="$INSTALL_DIR/clashctl-pacd"
LABEL="${CLASHCTL_PACD_LABEL:-com.clashctl.pacd}"
PLIST_DST="$HOME/Library/LaunchAgents/${LABEL}.plist"
PORT="${CLASHCTL_PAC_PORT:-7895}"
PROXY_PORT="${CLASHCTL_PROXY_PORT:-7890}"
PROXY_HOST="${CLASHCTL_PROXY_HOST:-}"   # empty -> pacd auto-detects its own Tailscale IP

UID_NUM="$(id -u)"

echo "==> Stopping previous instances (if any)"
for old in "$LABEL" "com.clashctl.pacd" "com.yuncan.clashctl.pacd"; do
  launchctl bootout "gui/$UID_NUM/$old" 2>/dev/null || true
done
rm -f "$HOME/Library/LaunchAgents/com.yuncan.clashctl.pacd.plist"

mkdir -p "$INSTALL_DIR" "$HOME/Library/LaunchAgents" "$HOME/.config/clashctl-pacd"

echo "==> Compiling clashctl-pacd"
swiftc -O "$SCRIPT_DIR/pacd.swift" -o "$BIN"
chmod +x "$BIN"

echo "==> Writing LaunchAgent $PLIST_DST"
ARGS=(--port "$PORT" --proxy-port "$PROXY_PORT")
if [ -n "$PROXY_HOST" ]; then
  ARGS+=(--proxy-host "$PROXY_HOST")
fi
{
  echo '<?xml version="1.0" encoding="UTF-8"?>'
  echo '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">'
  echo '<plist version="1.0">'
  echo '<dict>'
  echo "    <key>Label</key>"
  echo "    <string>${LABEL}</string>"
  echo "    <key>ProgramArguments</key>"
  echo "    <array>"
  echo "        <string>${BIN}</string>"
  for a in "${ARGS[@]}"; do
    echo "        <string>${a}</string>"
  done
  echo "    </array>"
  echo "    <key>RunAtLoad</key>"
  echo "    <true/>"
  echo "    <key>KeepAlive</key>"
  echo "    <true/>"
  echo "    <key>StandardOutPath</key>"
  echo "    <string>/tmp/clashctl-pacd.log</string>"
  echo "    <key>StandardErrorPath</key>"
  echo "    <string>/tmp/clashctl-pacd.log</string>"
  echo '</dict>'
  echo '</plist>'
} > "$PLIST_DST"

echo "==> Loading service"
launchctl bootstrap "gui/$UID_NUM" "$PLIST_DST"
launchctl kickstart -k "gui/$UID_NUM/$LABEL"
sleep 1

echo "==> Verifying service"
"$BIN" status
