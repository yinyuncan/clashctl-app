#!/bin/bash
# Build clashctl APK with Android SDK build-tools directly (no gradle).
# Reads defaults from repo-root .env (if present); shell env vars override .env.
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

SDK="${CLASHCTL_SDK:-$HOME/Library/Android/sdk}"
if [ -n "${CLASHCTL_BT:-}" ]; then
  BT="$CLASHCTL_BT"
else
  BT="$(ls -d "$SDK"/build-tools/* 2>/dev/null | sort -V | tail -1 || true)"
fi
if [ -n "${CLASHCTL_ANDROID_JAR:-}" ]; then
  AJ="$CLASHCTL_ANDROID_JAR"
else
  AJ="$(ls -d "$SDK"/platforms/android-*/android.jar 2>/dev/null | sort -V | tail -1 || true)"
fi

if [ -n "${CLASHCTL_JAVA_HOME:-}" ]; then
  JAVA_HOME="$CLASHCTL_JAVA_HOME"
elif [ -n "${JAVA_HOME:-}" ] && [ -x "$JAVA_HOME/bin/javac" ]; then
  :
elif [ -x "/usr/libexec/java_home" ] && /usr/libexec/java_home -v 17 >/dev/null 2>&1; then
  JAVA_HOME="$(/usr/libexec/java_home -v 17)"
else
  JAVA_HOME="/Library/Java/JavaVirtualMachines/temurin-17.jdk/Contents/Home"
fi

[ -x "$BT/aapt2" ] || { echo "找不到 Android build-tools ($BT)，请在 .env 中配置 CLASHCTL_SDK 或 CLASHCTL_BT" >&2; exit 1; }
[ -f "$AJ" ] || { echo "找不到 android.jar ($AJ)，请在 .env 中配置 CLASHCTL_SDK 或 CLASHCTL_ANDROID_JAR" >&2; exit 1; }
[ -x "$JAVA_HOME/bin/javac" ] || { echo "找不到 JDK ($JAVA_HOME)，请在 .env 中配置 CLASHCTL_JAVA_HOME" >&2; exit 1; }

DEFAULT_HOST="${CLASHCTL_PROXY_HOST:-100.64.0.1}"
DEFAULT_PORT="${CLASHCTL_PROXY_PORT:-7890}"
if ! [[ "$DEFAULT_PORT" =~ ^[0-9]+$ ]] || [ "$DEFAULT_PORT" -lt 1 ] || [ "$DEFAULT_PORT" -gt 65535 ]; then
  echo "CLASHCTL_PROXY_PORT 非法: $DEFAULT_PORT" >&2
  exit 1
fi

cd "$PROJ"
rm -rf build/gen build/classes build/dex build/base.apk build/aligned.apk build/clashctl.apk build/clashctl.apk.idsig build/res.zip
mkdir -p build/gen/com/yuncan/clashctl build/classes build/dex

cat > build/gen/com/yuncan/clashctl/BuildConfig.java <<EOF
package com.yuncan.clashctl;

/** Generated at build time from environment / .env — do not edit manually. */
public final class BuildConfig {
    public static final String DEFAULT_HOST = "${DEFAULT_HOST}";
    public static final int DEFAULT_PORT = ${DEFAULT_PORT};
}
EOF

echo "== aapt2 compile =="
"$BT/aapt2" compile --dir res -o build/res.zip

echo "== aapt2 link =="
"$BT/aapt2" link -o build/base.apk -I "$AJ" --manifest AndroidManifest.xml \
  -R build/res.zip --java build/gen \
  --min-sdk-version 24 --target-sdk-version 34 --auto-add-overlay

echo "== aidl (Shizuku API) =="
"$BT/aidl" --lang=java -I third_party/shizuku/aidl -I "$AJ" -o build/gen \
  $(find third_party/shizuku/aidl -name "*.aidl")

echo "== javac =="
"$JAVA_HOME/bin/javac" --release 8 -nowarn \
  -cp "$AJ" \
  -d build/classes \
  $(find src third_party build/gen -name "*.java")

echo "== d8 =="
"$BT/d8" --release --lib "$AJ" --min-api 24 --output build/dex \
  $(find build/classes -name "*.class")

echo "== package dex into apk =="
(cd build/dex && zip -q "$PROJ/build/base.apk" classes.dex)

echo "== zipalign =="
"$BT/zipalign" -f 4 build/base.apk build/aligned.apk

echo "== keystore & sign =="
KEYSTORE="$PROJ/build/debug.keystore"
if [ ! -f "$KEYSTORE" ]; then
  "$JAVA_HOME/bin/keytool" -genkeypair -v -keystore "$KEYSTORE" \
    -alias clashctl -keyalg RSA -keysize 2048 -validity 10000 \
    -storepass clashctl123 -dname "CN=clashctl" >/dev/null 2>&1
fi
"$BT/apksigner" sign --ks "$KEYSTORE" --ks-pass pass:clashctl123 \
  --out "$PROJ/build/clashctl.apk" build/aligned.apk

echo "== done (DEFAULT_HOST=$DEFAULT_HOST DEFAULT_PORT=$DEFAULT_PORT) =="
ls -la "$PROJ/build/clashctl.apk"
