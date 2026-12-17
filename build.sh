#!/bin/bash
# Build clashctl APK with Android SDK build-tools directly (no gradle).
set -e
SDK="${CLASHCTL_SDK:-$HOME/Library/Android/sdk}"
BT="${CLASHCTL_BT:-$SDK/build-tools/36.0.0}"
AJ="${CLASHCTL_ANDROID_JAR:-$SDK/platforms/android-37.0/android.jar}"
PROJ="$(cd "$(dirname "$0")" && pwd)"
cd "$PROJ"

rm -rf build && mkdir -p build/gen build/classes build/dex

echo "== aapt2 compile =="
"$BT/aapt2" compile --dir res -o build/res.zip

echo "== aapt2 link =="
"$BT/aapt2" link -o build/base.apk -I "$AJ" --manifest AndroidManifest.xml \
  -R build/res.zip --java build/gen \
  --min-sdk-version 24 --target-sdk-version 34 --auto-add-overlay

echo "== javac =="
JAVA_HOME="${CLASHCTL_JAVA_HOME:-/Library/Java/JavaVirtualMachines/temurin-17.jdk/Contents/Home}"
"$JAVA_HOME/bin/javac" --release 8 -nowarn \
  -cp "$AJ" \
  -d build/classes \
  $(find src build/gen -name "*.java")

echo "== d8 =="
"$BT/d8" --release --lib "$AJ" --min-api 24 --output build/dex \
  $(find build/classes -name "*.class")

echo "== package dex into apk =="
(cd build/dex && zip -q "$PROJ/build/base.apk" classes.dex)

echo "== zipalign =="
"$BT/zipalign" -f 4 build/base.apk build/aligned.apk

echo "== keystore & sign =="
if [ ! -f debug.keystore ]; then
  "$JAVA_HOME/bin/keytool" -genkeypair -v -keystore debug.keystore \
    -alias clashctl -keyalg RSA -keysize 2048 -validity 10000 \
    -storepass clashctl123 -dname "CN=clashctl" >/dev/null 2>&1
fi
"$BT/apksigner" sign --ks debug.keystore --ks-pass pass:clashctl123 \
  --out "$PROJ/clashctl.apk" build/aligned.apk

echo "== done =="
ls -la "$PROJ/clashctl.apk"
