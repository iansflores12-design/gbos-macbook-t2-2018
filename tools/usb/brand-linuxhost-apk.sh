#!/bin/sh
# Rebuild the precompiled gbOS Linux host APK with the vector-sourced Toolbox icon.
# It must be re-signed locally; keep the keystore out of Git.
set -eu
G=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
APK=${1:-$G/apps/gbos-linuxhost.apk}
SVG=${2:-$G/apps/icons/gbos-toolbox.svg}
KS=${ANDROID_DEBUG_KEYSTORE:-$G/touchbar/host/build/debug.keystore}
SDK=${ANDROID_SDK:-$HOME/Library/Android/sdk}
BT=$(ls -d "$SDK"/build-tools/* 2>/dev/null | sort -V | tail -n 1)
AAPT2=$BT/aapt2
SIGNER=$BT/apksigner
[ -f "$APK" ] && [ -f "$SVG" ] && [ -f "$KS" ] && [ -x "$SIGNER" ] || {
  echo "usage: ANDROID_DEBUG_KEYSTORE=/path/debug.keystore $0 [input.apk] [icon.svg]" >&2
  exit 2
}
TMP=$(mktemp -d "${TMPDIR:-/private/var/folders/7f/89lmkxc14b5g5hp7k5h_13xr0000gp/T/opencode}/gbos-toolbox-apk.XXXXXX")
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT HUP INT TERM
mkdir "$TMP/unpacked" "$TMP/render"
# Some FAT copies preserve the local entries but corrupt the central-directory offsets/signature block.
# zip -FF reconstructs the container from local records; the output is re-signed below.
zip -FF "$APK" --out "$TMP/recovered.zip" >/dev/null 2>&1 || [ -s "$TMP/recovered.zip" ]
set +e
unzip -qq "$TMP/recovered.zip" -d "$TMP/unpacked"
UNZIP_STATUS=$?
set -e
[ "$UNZIP_STATUS" -le 2 ] || { echo "APK ZIP recovery failed (unzip=$UNZIP_STATUS)" >&2; exit 1; }
[ -s "$TMP/unpacked/AndroidManifest.xml" ] && [ -s "$TMP/unpacked/classes.dex" ] \
  && [ -s "$TMP/unpacked/lib/x86_64/libgbos-wl.so" ] || { echo "Recovered APK is missing required content" >&2; exit 1; }
# Strip only old signing metadata; keep the compiled resources and DEX unchanged.
rm -f "$TMP/unpacked"/META-INF/*.RSA "$TMP/unpacked"/META-INF/*.DSA "$TMP/unpacked"/META-INF/*.EC "$TMP/unpacked"/META-INF/*.SF "$TMP/unpacked"/META-INF/MANIFEST.MF
qlmanage -t -s 512 -o "$TMP/render" "$SVG" >/dev/null
ICON="$TMP/render/$(basename "$SVG").png"
[ -s "$ICON" ] || { echo "SVG rasterization failed" >&2; exit 1; }
cp "$ICON" "$TMP/unpacked/res/drawable-nodpi-v4/ic_launcher_foreground.png"
for pair in mdpi:48 hdpi:72 xhdpi:96 xxhdpi:144 xxxhdpi:192; do
  density=${pair%:*}; px=${pair#*:}
  target="$TMP/unpacked/res/mipmap-${density}-v4/ic_launcher.png"
  [ -f "$target" ] || continue
  sips -z "$px" "$px" "$ICON" --out "$target" >/dev/null
 done
mkdir -p "$TMP/unpacked/assets/icons"
cp "$SVG" "$TMP/unpacked/assets/icons/gbos-toolbox.svg"
(
  cd "$TMP/unpacked"
  # The host app sets extractNativeLibs=false. Keep ELF libraries uncompressed and page-aligned,
  # otherwise Android rejects it with INSTALL_FAILED_INVALID_APK while extracting native libs.
  zip -X -q -r -9 "$TMP/unsigned.apk" . -x 'lib/x86_64/*.so' -x 'resources.arsc'
  # Android 11+ requires the resource table stored and 4-byte aligned too.
  zip -X -q -0 "$TMP/unsigned.apk" resources.arsc
  zip -X -q -0 "$TMP/unsigned.apk" lib/x86_64/libgbos-wl.so
)
"$AAPT2" dump badging "$TMP/unsigned.apk" >/dev/null
"$BT/zipalign" -f -P 16 4 "$TMP/unsigned.apk" "$TMP/aligned.apk"
"$SIGNER" sign --ks "$KS" --ks-pass pass:android --key-pass pass:android \
  --out "$TMP/gbos-linuxhost.apk" "$TMP/aligned.apk"
"$SIGNER" verify --verbose "$TMP/gbos-linuxhost.apk" >/dev/null
cp "$TMP/gbos-linuxhost.apk" "$APK.new"
mv "$APK.new" "$APK"
echo "Toolbox APK icon rebuilt and signed: $APK"
