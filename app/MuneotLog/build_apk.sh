#!/bin/bash
set -euo pipefail
export LC_ALL=C

APP_DIR=/mnt/e/museeee/warsaw-coloros-port/app/MuneotLog
OUT_APK=${1:-/mnt/e/museeee/warsaw-coloros-port/app/MuneotLog/MuneotLog.apk}
KEYSTORE=/mnt/e/museeee/dsu/dsu_fan.keystore
ANDROID_JAR=/usr/lib/android-sdk/platforms/android-23/android.jar

WORK=$(mktemp -d /tmp/muneotlog_build.XXXXXX)
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/gen" "$WORK/app_cls"

aapt package -f -m -J "$WORK/gen" -M "$APP_DIR/AndroidManifest.xml" \
    -S "$APP_DIR/res" -I "$ANDROID_JAR" -F "$WORK/unaligned.apk"

javac --release 8 -encoding UTF-8 -cp "$ANDROID_JAR" -d "$WORK/app_cls" \
    "$WORK/gen/com/muneotos/loggrabber/R.java" \
    "$APP_DIR/src/com/muneotos/loggrabber/MainActivity.java"

DX_BIN=$(command -v dx || command -v dalvik-exchange)
"$DX_BIN" --dex --output="$WORK/classes.dex" "$WORK/app_cls"

(cd "$WORK" && aapt add -f unaligned.apk classes.dex >/dev/null)
zipalign -f 4 "$WORK/unaligned.apk" "$WORK/aligned.apk"
apksigner sign --ks "$KEYSTORE" --ks-pass pass:dsufan123 --key-pass pass:dsufan123 \
    --ks-key-alias dsufan --out "$OUT_APK" "$WORK/aligned.apk"
apksigner verify --verbose "$OUT_APK" | grep -E "Verifies|Verified using"
ls -lh "$OUT_APK"
echo "MUNEOT_LOG_APK_OK"
