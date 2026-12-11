#!/bin/sh
# Build the Toolbox APK (gbos/apps/gbos-toolbox.apk).
#
#   ./build.sh                 uses $ANDROID_SDK or ~/Library/Android/sdk
#   ANDROID_SDK=/path ./build.sh
#
# Native views (src/), no WebView. GBOS_APK_OUT=dir builds somewhere other than gbos/apps.
set -eu
cd "$(dirname "$0")"

if ! javac -version >/dev/null 2>&1; then
  for J in "${JAVA_HOME:-}" /usr/local/opt/openjdk@17 /opt/homebrew/opt/openjdk@17 \
           /usr/local/opt/openjdk /opt/homebrew/opt/openjdk; do
    if [ -x "$J/bin/javac" ]; then
      JAVA_HOME=$J; export JAVA_HOME
      PATH=$J/bin:$PATH; export PATH
      break
    fi
  done
  javac -version >/dev/null 2>&1 || {
    echo "build: missing JDK (brew install openjdk@17) or export JAVA_HOME" >&2
    exit 1
  }
fi

SDK=${ANDROID_SDK:-$HOME/Library/Android/sdk}
BT=$(ls -d "$SDK"/build-tools/* 2>/dev/null | sort -V | tail -n 1)
PLAT=$(ls -d "$SDK"/platforms/android-* 2>/dev/null | grep -E '/android-[0-9]+$' | sort -V | tail -n 1)
JAR=$PLAT/android.jar
OUT=${GBOS_APK_OUT:-../../apps}
APK=$OUT/gbos-toolbox.apk

[ -n "${BT:-}" ] && [ -f "$JAR" ] || {
  echo "build: missing SDK (ANDROID_SDK=… or ~/Library/Android/sdk)" >&2
  exit 1
}
echo "build: build-tools ${BT##*/}, platform ${PLAT##*/}"

rm -rf build/classes build/dex build/assets build/res build/unsigned.apk build/aligned.apk
mkdir -p build/classes build/dex build/assets "$OUT"

# Native app: no assets. toolbox/app (the old WebView page) is kept only as a browser demo.

# Launcher icon: mipmap from branding/png (fallback to the app asset).
mkdir -p build/res/mipmap-xxxhdpi
cp -R res/. build/res/
ICON=../../branding/png/gbos-toolbox-256.png
[ -f "$ICON" ] || ICON=../app/assets/gbos-toolbox-256.png
cp "$ICON" build/res/mipmap-xxxhdpi/ic_launcher.png

# 1. Java -> class
javac -source 8 -target 8 -bootclasspath "$JAR" -classpath "$JAR" \
  -d build/classes $(find src -name '*.java')

# 2. class -> dex
"$BT/d8" --release --min-api 31 --lib "$JAR" --output build/dex \
  $(find build/classes -name '*.class')

# 3. compile resources, then manifest + assets + resources -> unsigned APK
"$BT/aapt2" compile --dir build/res -o build/res.zip
"$BT/aapt2" link -o build/unsigned.apk -I "$JAR" --manifest AndroidManifest.xml \
  -R build/res.zip --auto-add-overlay \
  --min-sdk-version 31 --target-sdk-version 33
(cd build/dex && zip -q ../unsigned.apk classes.dex)

# 4. align + sign with the local debug key (never committed)
if [ ! -f build/debug.keystore ]; then
  keytool -genkeypair -keystore build/debug.keystore -storepass android -keypass android \
    -alias androiddebugkey -keyalg RSA -keysize 2048 -validity 10000 \
    -dname "CN=Android Debug,O=Android,C=US" >/dev/null 2>&1
fi
"$BT/zipalign" -f 4 build/unsigned.apk build/aligned.apk
"$BT/apksigner" sign --ks build/debug.keystore --ks-pass pass:android --key-pass pass:android \
  --min-sdk-version 31 --out "$APK" build/aligned.apk

"$BT/apksigner" verify "$APK" >/dev/null && echo "build: $APK ready ($(wc -c < "$APK") bytes)"
