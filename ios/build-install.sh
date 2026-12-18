#!/bin/bash
# Regenerate Xcode project, build & sign ClashCtl for a connected iPad, install, and launch.
# Reads defaults from repo-root .env (if present); shell env vars override .env.
# Usage:
#   ./build-install.sh                # auto-detect first connected physical iOS/iPadOS device
#   ./build-install.sh <DEVICE_UDID>  # target a specific device UDID
set -euo pipefail
PROJ="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$PROJ/.." && pwd)"

# Load .env without overriding already-exported shell variables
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

BUNDLE_ID_PREFIX="${CLASHCTL_BUNDLE_ID_PREFIX:-com.clashctl}"
BUNDLE_ID="${CLASHCTL_BUNDLE_ID:-${BUNDLE_ID_PREFIX}.clashctl}"
TEAM_ID="${CLASHCTL_APPLE_TEAM_ID:-}"
PAC_HOST="${CLASHCTL_PROXY_HOST:-100.64.0.1}"
PAC_PORT="${CLASHCTL_PAC_PORT:-7895}"
PROXY_PORT="${CLASHCTL_PROXY_PORT:-7890}"

if [ -z "$TEAM_ID" ]; then
  echo "✗ 未配置 Apple Team ID。请复制仓库根目录的 .env.example 为 .env，填写 CLASHCTL_APPLE_TEAM_ID。" >&2
  echo "  查询方法：security find-identity -v -p codesigning  （引号内 10 位大写字母数字即 Team ID）" >&2
  exit 1
fi

# Generate the in-app defaults plist consumed by ProxyStore at runtime.
mkdir -p "$PROJ/ClashCtl/Resources"
cat > "$PROJ/ClashCtl/Resources/GeneratedConfig.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>proxy_host</key>
    <string>${PAC_HOST}</string>
    <key>proxy_port</key>
    <integer>${PROXY_PORT}</integer>
    <key>pac_port</key>
    <integer>${PAC_PORT}</integer>
</dict>
</plist>
EOF

DEVICE="${CLASHCTL_IOS_DEVICE_UDID:-}"
if [ -n "${1:-}" ]; then DEVICE="$1"; fi
if [ -z "$DEVICE" ]; then
  DEVICE="$(xcrun devicectl list devices 2>/dev/null | awk '/connected/ && /physical/ { for (i=1; i<=NF; i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{16}$/) { print $i; exit } }')"
fi
if [ -z "$DEVICE" ]; then
  echo "未检测到已连接的物理 iOS/iPadOS 设备，请用 USB 连接并解锁信任后重试，或手动传入 UDID / 在 .env 配置 CLASHCTL_IOS_DEVICE_UDID。" >&2
  exit 1
fi

echo "==> Target device: $DEVICE"
echo "==> Bundle: $BUNDLE_ID (team $TEAM_ID), proxy $PAC_HOST:$PROXY_PORT, PAC :$PAC_PORT"
cd "$PROJ"
echo "==> Generating Xcode project (xcodegen)"
CLASHCTL_BUNDLE_ID_PREFIX="$BUNDLE_ID_PREFIX" \
CLASHCTL_BUNDLE_ID="$BUNDLE_ID" \
CLASHCTL_APPLE_TEAM_ID="$TEAM_ID" \
xcodegen generate >/dev/null

echo "==> Building & signing ClashCtl.app"
xcodebuild -project ClashCtl.xcodeproj -scheme ClashCtl \
  -destination "id=$DEVICE" -derivedDataPath build-ios \
  -allowProvisioningUpdates build 2>&1 | grep -E "error:|warning:|BUILD" | tail -20

APP="$PROJ/build-ios/Build/Products/Debug-iphoneos/ClashCtl.app"
echo "==> Installing $APP"
xcrun devicectl device install app --device "$DEVICE" "$APP"

echo "==> Launching $BUNDLE_ID"
xcrun devicectl device process launch --terminate-existing --device "$DEVICE" "$BUNDLE_ID"
