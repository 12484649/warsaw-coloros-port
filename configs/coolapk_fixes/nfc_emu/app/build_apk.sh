#!/usr/bin/env bash
set -euo pipefail

APP_DIR="$(cd "$(dirname "$0")" && pwd)"
SDK_JAR="/usr/lib/android-sdk/platforms/android-23/android.jar"
DX_JAR="/usr/share/java/com.android.dx.jar"
KEYSTORE="$APP_DIR/muneot_nfc_release.jks"
BUILD="$APP_DIR/build"

rm -rf "$BUILD"
mkdir -p "$BUILD/gen" "$BUILD/classes" "$APP_DIR/assets" \
  "$APP_DIR/res/mipmap-hdpi" "$APP_DIR/res/mipmap-xhdpi" "$APP_DIR/res/mipmap-xxhdpi"

# Sync latest shared WebUI
cp -f "$APP_DIR/../webroot/index.html" "$APP_DIR/assets/index.html"

# Generate minimalist dark-graphite rounded-square launcher icons (pure Python PNG writer)
python3 - "$APP_DIR/res" <<'PY'
import math, os, struct, sys, zlib

res_dir = sys.argv[1]

def write_png(path, size, pixels):
    raw = bytearray()
    for y in range(size):
        raw.append(0)
        raw.extend(pixels[y])
    def chunk(tag, data):
        crc = zlib.crc32(tag + data) & 0xFFFFFFFF
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", crc)
    ihdr = struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)
    data = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(data)

def sd_round_rect(px, py, cx, cy, hw, hh, r):
    dx = max(abs(px - cx) - hw + r, 0.0)
    dy = max(abs(py - cy) - hh + r, 0.0)
    return math.hypot(dx, dy) - r + min(max(abs(px - cx) - hw + r, abs(py - cy) - hh + r), 0.0)

def blend(dst, src, alpha):
    a = max(0.0, min(1.0, alpha))
    return (
        dst[0] * (1.0 - a) + src[0] * a,
        dst[1] * (1.0 - a) + src[1] * a,
        dst[2] * (1.0 - a) + src[2] * a,
        min(255.0, dst[3] + 255.0 * a * (1.0 - dst[3] / 255.0)),
    )

def make_icon(size):
    rows = []
    # Supersample 2x2 for crisp anti-aliased edges
    for y in range(size):
        row = bytearray()
        for x in range(size):
            ar = ag = ab = aa = 0.0
            for sy in (0.25, 0.75):
                for sx in (0.25, 0.75):
                    u = (x + sx) / size
                    v = (y + sy) / size
                    col = (0.0, 0.0, 0.0, 0.0)
                    # Outer rounded square background
                    d_bg = sd_round_rect(u, v, 0.5, 0.5, 0.44, 0.44, 0.19)
                    if d_bg <= 0.008:
                        # Subtle diagonal graphite gradient
                        t = max(0.0, min(1.0, (u + v) * 0.55))
                        r = 46 * (1 - t) + 21 * t
                        g = 50 * (1 - t) + 23 * t
                        b = 58 * (1 - t) + 28 * t
                        cov = max(0.0, min(1.0, (0.006 - d_bg) / 0.012))
                        col = (r, g, b, 255.0 * cov)

                    if col[3] > 0:
                        # Access card silhouette
                        d_card = sd_round_rect(u, v, 0.47, 0.52, 0.23, 0.155, 0.045)
                        stroke = abs(d_card) - 0.022
                        if stroke < 0.006:
                            ca = max(0.0, min(1.0, (0.006 - stroke) / 0.012))
                            col = blend(col, (245, 245, 247), ca)
                        # Subtle card fill sheen
                        if d_card < -0.022:
                            col = blend(col, (255, 255, 255), 0.10)
                        # Chip bar inside card
                        d_chip = sd_round_rect(u, v, 0.36, 0.52, 0.055, 0.04, 0.014)
                        if d_chip < 0.005:
                            ca = max(0.0, min(1.0, (0.005 - d_chip) / 0.01))
                            col = blend(col, (245, 245, 247), ca * 0.92)
                        # Contactless NFC wave arcs at top-right of card
                        cx, cy = 0.56, 0.52
                        dist = math.hypot(u - cx, v - cy)
                        ang = math.degrees(math.atan2(v - cy, u - cx))
                        if -48 <= ang <= 48:
                            for rad in (0.19, 0.265):
                                dw = abs(dist - rad) - 0.018
                                if dw < 0.005:
                                    ca = max(0.0, min(1.0, (0.005 - dw) / 0.01))
                                    # Smooth arc ends
                                    ea = max(0.0, min(1.0, (48 - abs(ang)) / 8.0))
                                    col = blend(col, (255, 255, 255), ca * ea * (0.95 if rad < 0.22 else 0.72))

                    ar += col[0]
                    ag += col[1]
                    ab += col[2]
                    aa += col[3]
            row.extend((
                int(round(max(0.0, min(255.0, ar / 4.0)))),
                int(round(max(0.0, min(255.0, ag / 4.0)))),
                int(round(max(0.0, min(255.0, ab / 4.0)))),
                int(round(max(0.0, min(255.0, aa / 4.0)))),
            ))
        rows.append(row)
    return rows

for folder, sz in (("mipmap-hdpi", 96), ("mipmap-xhdpi", 144), ("mipmap-xxhdpi", 192)):
    out = os.path.join(res_dir, folder, "ic_launcher.png")
    write_png(out, sz, make_icon(sz))
    print(f"ICON_OK {folder} {sz}px")
PY

if [ ! -f "$KEYSTORE" ]; then
  keytool -genkeypair -v -keystore "$KEYSTORE" -alias muneotnfc \
    -keyalg RSA -keysize 2048 -validity 10000 \
    -storepass muneotnfc -keypass muneotnfc \
    -dname "CN=MuneotOS, OU=NFC, O=MuneotOS, L=CN, S=CN, C=CN"
fi

# Generate R.java & compile resources
aapt package -f -m -J "$BUILD/gen" -M "$APP_DIR/AndroidManifest.xml" -S "$APP_DIR/res" -I "$SDK_JAR"

# Compile Java 7 sources for dx 1.16 compatibility
javac -encoding UTF-8 -source 7 -target 7 -bootclasspath "$SDK_JAR" \
  -d "$BUILD/classes" \
  "$BUILD/gen/com/muneot/nfcemu/R.java" \
  "$APP_DIR/src/com/muneot/nfcemu/MainActivity.java"

# Dex
java -cp "$DX_JAR" com.android.dx.command.Main --dex --output="$BUILD/classes.dex" "$BUILD/classes"

# Package APK
aapt package -f -M "$APP_DIR/AndroidManifest.xml" -S "$APP_DIR/res" -A "$APP_DIR/assets" \
  -I "$SDK_JAR" -F "$BUILD/unsigned.apk"

python3 - "$BUILD/unsigned.apk" "$BUILD/classes.dex" <<'PY'
import sys, zipfile
apk_path, dex_path = sys.argv[1], sys.argv[2]
with open(dex_path, "rb") as f:
    dex = f.read()
with zipfile.ZipFile(apk_path, "a", compression=zipfile.ZIP_DEFLATED) as z:
    z.writestr("classes.dex", dex)
PY

# Align & sign
zipalign -f -p 4 "$BUILD/unsigned.apk" "$BUILD/aligned.apk"
apksigner sign --ks "$KEYSTORE" --ks-pass pass:muneotnfc --key-pass pass:muneotnfc \
  --out "$BUILD/Muneot_NfcCardEmu_App.apk" "$BUILD/aligned.apk"

apksigner verify --verbose "$BUILD/Muneot_NfcCardEmu_App.apk"

cp -f "$BUILD/Muneot_NfcCardEmu_App.apk" "/mnt/d/Muneot_NfcCardEmu_App.apk"
cp -f "$BUILD/Muneot_NfcCardEmu_App.apk" "/mnt/d/MuneotOS_V2.0.0_发布包/Muneot_NfcCardEmu_App.apk"
ls -la "/mnt/d/Muneot_NfcCardEmu_App.apk" "/mnt/d/MuneotOS_V2.0.0_发布包/Muneot_NfcCardEmu_App.apk"
sha256sum "/mnt/d/Muneot_NfcCardEmu_App.apk" "/mnt/d/MuneotOS_V2.0.0_发布包/Muneot_NfcCardEmu_App.apk"
