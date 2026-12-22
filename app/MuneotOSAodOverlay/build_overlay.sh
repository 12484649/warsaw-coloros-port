#!/bin/bash
set -euo pipefail
export LC_ALL=C

OVL_DIR=/mnt/e/museeee/warsaw-coloros-port/app/MuneotOSAodOverlay
OUT_APK=${1:-$OVL_DIR/MuneotOSAodOverlay.apk}
KEYSTORE=/mnt/e/museeee/dsu/dsu_fan.keystore
ANDROID_JAR=/usr/lib/android-sdk/platforms/android-23/android.jar

WORK=$(mktemp -d /tmp/muneot_aod_ovl.XXXXXX)
mkdir -p "$WORK/compiled"
trap 'rm -rf "$WORK"' EXIT

echo "== [1/2] Compiling & linking AOD RRO with aapt2 =="
aapt2 compile --dir "$OVL_DIR/res" -o "$WORK/compiled/res.zip"
aapt2 link -I "$ANDROID_JAR" \
    --manifest "$OVL_DIR/AndroidManifest.xml" \
    -o "$WORK/unaligned.apk" \
    "$WORK/compiled/res.zip"

echo "== [2/2] Zipalign & sign (v2+v3) =="
zipalign -f 4 "$WORK/unaligned.apk" "$WORK/aligned.apk"
apksigner sign --ks "$KEYSTORE" --ks-pass pass:dsufan123 --key-pass pass:dsufan123 \
    --ks-key-alias dsufan --out "$OUT_APK" "$WORK/aligned.apk"
apksigner verify --verbose "$OUT_APK" | grep -E "Verifies|Verified using"
ls -lh "$OUT_APK"
echo "MUNEOT_AOD_OVERLAY_APK_OK"
