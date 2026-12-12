#!/bin/bash
set -euo pipefail
export LC_ALL=C

APP_DIR=/mnt/e/museeee/warsaw-coloros-port/app/DsuFanControl
OUT_APK=${1:-/mnt/e/museeee/dsu/DsuFanControl.apk}
KEYSTORE=/mnt/e/museeee/dsu/dsu_fan.keystore
ANDROID_JAR=/usr/lib/android-sdk/platforms/android-23/android.jar

WORK=$(mktemp -d /tmp/dsufan_build.XXXXXX)
trap 'rm -rf "$WORK"' EXIT

if [ ! -f "$KEYSTORE" ]; then
    keytool -genkeypair -v -keystore "$KEYSTORE" -storepass dsufan123 -keypass dsufan123 \
        -alias dsufan -keyalg RSA -keysize 2048 -validity 10000 \
        -dname "CN=DsuFanControl, OU=Warsaw, O=DSU, L=CN, ST=CN, C=CN" >/dev/null 2>&1
fi

mkdir -p "$WORK/gen" "$WORK/stub_cls" "$WORK/app_cls"

# 1. Package resources and generate R.java
aapt package -f -m -J "$WORK/gen" -M "$APP_DIR/AndroidManifest.xml" \
    -S "$APP_DIR/res" -I "$ANDROID_JAR" -F "$WORK/unaligned.apk"

# 2. Compile API-24 TileService stubs (compile-time only, NOT included in DEX)
javac --release 8 -cp "$ANDROID_JAR" -d "$WORK/stub_cls" \
    "$APP_DIR/stubs/android/service/quicksettings/Tile.java" \
    "$APP_DIR/stubs/android/service/quicksettings/TileService.java"

# 3. Compile app Java sources
javac --release 8 -encoding UTF-8 -cp "$ANDROID_JAR:$WORK/stub_cls" -d "$WORK/app_cls" \
    "$WORK/gen/com/warsaw/dsufancontrol/R.java" \
    "$APP_DIR/src/com/warsaw/dsufancontrol/FanClient.java" \
    "$APP_DIR/src/com/warsaw/dsufancontrol/FanControlActivity.java" \
    "$APP_DIR/src/com/warsaw/dsufancontrol/FanTileService.java" \
    "$APP_DIR/src/com/warsaw/dsufancontrol/FanSettingsBridgeService.java" \
    "$APP_DIR/src/com/warsaw/dsufancontrol/BootReceiver.java"

# 4. Convert app classes only -> classes.dex
DX_BIN=$(command -v dx || command -v dalvik-exchange)
"$DX_BIN" --dex --output="$WORK/classes.dex" "$WORK/app_cls"

# 5. Add classes.dex to APK, zipalign, and sign with v1+v2+v3
(cd "$WORK" && aapt add -f unaligned.apk classes.dex >/dev/null)
zipalign -f 4 "$WORK/unaligned.apk" "$WORK/aligned.apk"
apksigner sign --ks "$KEYSTORE" --ks-pass pass:dsufan123 --key-pass pass:dsufan123 \
    --ks-key-alias dsufan --out "$OUT_APK" "$WORK/aligned.apk"
apksigner verify --verbose "$OUT_APK" | grep -E "Verifies|Verified using"
ls -lh "$OUT_APK"
echo "APK_BUILD_OK"
