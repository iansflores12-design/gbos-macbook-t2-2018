#!/bin/sh
# Compila el host de overlay de la Touch Bar (gbos/apps/gbos-touchbar.apk).
#
#   ./build.sh            usa $ANDROID_SDK o ~/Library/Android/sdk
#   ANDROID_SDK=/ruta ./build.sh
#
# Necesita el SDK (build-tools con aapt2/d8/apksigner y un platforms/android-*).
# La barra viaja dentro del APK como assets/index.html: se copia desde
# touchbar/index.html en cada build, así que un cambio en la barra pide
# recompilar (o usar la barra en chrome mientras tanto).
set -eu
cd "$(dirname "$0")"

# macOS no trae JDK usable (/usr/bin/java es un aviso); Homebrew sí.
if ! javac -version >/dev/null 2>&1; then
  for J in "${JAVA_HOME:-}" /usr/local/opt/openjdk@17 /opt/homebrew/opt/openjdk@17 /usr/local/opt/openjdk /opt/homebrew/opt/openjdk; do
    if [ -x "$J/bin/javac" ]; then
      JAVA_HOME=$J; export JAVA_HOME
      PATH=$J/bin:$PATH; export PATH
      break
    fi
  done
  javac -version >/dev/null 2>&1 || {
    echo "build: falta un JDK (brew install openjdk@17) o exporta JAVA_HOME" >&2
    exit 1
  }
fi

SDK=${ANDROID_SDK:-$HOME/Library/Android/sdk}
BT=$(ls -d "$SDK"/build-tools/* 2>/dev/null | sort -V | tail -n 1)
# android-37.0 is a preview jar without FingerprintManager; the app asks the platform for the real
# fingerprint state, so link against the newest stable integer platform (android-36, 35, ...).
PLAT=$(ls -d "$SDK"/platforms/android-* 2>/dev/null | grep -E '/android-[0-9]+$' | sort -V | tail -n 1)
JAR=$PLAT/android.jar
OUT=../../apps
APK=$OUT/gbos-touchbar.apk

[ -n "${BT:-}" ] && [ -f "$JAR" ] || {
  echo "build: falta el SDK (ANDROID_SDK=/ruta o ~/Library/Android/sdk con build-tools y platforms)" >&2
  exit 1
}
echo "build: build-tools ${BT##*/}, platform ${PLAT##*/}"

# Preserve the local signing key; only generated build outputs are refreshed.
rm -rf build/classes build/dex build/assets build/unsigned.apk build/aligned.apk
mkdir -p build/classes build/dex build/assets "$OUT"
cp ../index.html build/assets/index.html

# 1. Java -> class (Android trae su propio android.jar: sin bootclasspath del JDK)
javac -source 8 -target 8 -bootclasspath "$JAR" -classpath "$JAR" \
  -d build/classes $(find src -name '*.java')

# 2. class -> dex
"$BT/d8" --release --min-api 26 --lib "$JAR" --output build/dex \
  $(find build/classes -name '*.class')

# 3. manifiesto + assets -> APK sin firmar
"$BT/aapt2" link -o build/unsigned.apk -I "$JAR" --manifest AndroidManifest.xml \
  -A build/assets --min-sdk-version 26 --target-sdk-version 33
(cd build/dex && zip -q ../unsigned.apk classes.dex)

# 4. alinear y firmar (clave de depuración estable, en build/, no en el repo)
if [ ! -f build/debug.keystore ]; then
  keytool -genkeypair -keystore build/debug.keystore -storepass android -keypass android \
    -alias androiddebugkey -keyalg RSA -keysize 2048 -validity 10000 \
    -dname "CN=Android Debug,O=Android,C=US" >/dev/null 2>&1
fi
"$BT/zipalign" -f 4 build/unsigned.apk build/aligned.apk
"$BT/apksigner" sign --ks build/debug.keystore --ks-pass pass:android --key-pass pass:android \
  --min-sdk-version 26 --out "$APK" build/aligned.apk

"$BT/apksigner" verify "$APK" >/dev/null && echo "build: $APK listo ($(wc -c < "$APK") bytes)"
