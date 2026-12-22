#!/bin/bash
set -euo pipefail
export LC_ALL=C

OVL_DIR=/mnt/e/museeee/warsaw-coloros-port/app/MuneotOSAboutOverlay
SRC_MP4=${1:-/mnt/e/museeee/muneotos-about-984x840-3s-v2.mp4}
OUT_APK=${2:-$OVL_DIR/MuneotOSAboutOverlay.apk}
KEYSTORE=/mnt/e/museeee/dsu/dsu_fan.keystore
ANDROID_JAR=/usr/lib/android-sdk/platforms/android-23/android.jar

[ -f "$SRC_MP4" ] || { echo "Missing source video: $SRC_MP4"; exit 1; }

WORK=$(mktemp -d /tmp/muneot_ovl.XXXXXX)
mkdir -p "$WORK/res/raw" "$WORK/res/drawable" "$WORK/compiled"
trap 'rm -rf "$WORK"' EXIT

echo "== [1/3] Normalizing Muse video & extracting WebP frames =="
ffprobe -v error -select_streams v:0 -show_entries stream=width,height,r_frame_rate,duration,codec_name,pix_fmt -of default=noprint_wrappers=1 "$SRC_MP4"

MP4_OUT="$WORK/res/raw/about_device_easter_egg_video.mp4"
ffmpeg -y -v error -i "$SRC_MP4" -an \
    -vf "scale=984:840:force_original_aspect_ratio=increase,crop=984:840" \
    -c:v libx264 -pix_fmt yuv420p -profile:v main -crf 17 -r 60 -movflags +faststart \
    "$MP4_OUT"

cp -f "$MP4_OUT" "$WORK/res/raw/about_device_easter_egg_video_land.mp4"
cp -f "$MP4_OUT" "$WORK/res/raw/about_device_easter_egg_video_foldable.mp4"

# Extract final frame and convert to 1080x1080 last_frame + 328x328 placeholder WebP
ffmpeg -y -v error -sseof -0.05 -i "$MP4_OUT" -frames:v 1 "$WORK/last.png"
python3 - "$WORK/last.png" "$WORK/res/drawable" <<'PY'
import os, sys
from PIL import Image

im = Image.open(sys.argv[1]).convert("RGB")
out = sys.argv[2]
# Sample corner color for seamless square padding to 1080x1080
bg_col = im.getpixel((4, 4))
w, h = im.size
sq = Image.new("RGB", (1080, 1080), bg_col)
new_h = int(round(1080 * h / float(w)))
resized = im.resize((1080, new_h), Image.LANCZOS)
sq.paste(resized, (0, (1080 - new_h) // 2))

for name in ("about_device_top_video_last_frame_17.webp",
             "about_device_top_video_last_frame.webp",
             "about_device_top_video_last_frame_land_17.webp",
             "about_device_top_video_last_frame_land.webp"):
    sq.save(os.path.join(out, name), "WEBP", quality=92)

ph = sq.resize((328, 328), Image.LANCZOS)
for name in ("about_device_top_video_placeholder_17.webp",
             "about_device_top_video_placeholder.webp",
             "about_device_top_video_placeholder_land_17.webp",
             "about_device_top_video_placeholder_land.webp"):
    ph.save(os.path.join(out, name), "WEBP", quality=90)
print("WEBP_FRAMES_OK")
PY

echo "== [2/3] Compiling & linking RRO with aapt2 =="
aapt2 compile --dir "$WORK/res" -o "$WORK/compiled/res.zip"
aapt2 link -I "$ANDROID_JAR" \
    --manifest "$OVL_DIR/AndroidManifest.xml" \
    -0 mp4 -0 webp \
    -o "$WORK/unaligned.apk" \
    "$WORK/compiled/res.zip"

echo "== [3/3] Zipalign & sign (v2+v3) =="
zipalign -f 4 "$WORK/unaligned.apk" "$WORK/aligned.apk"
apksigner sign --ks "$KEYSTORE" --ks-pass pass:dsufan123 --key-pass pass:dsufan123 \
    --ks-key-alias dsufan --out "$OUT_APK" "$WORK/aligned.apk"
apksigner verify --verbose "$OUT_APK" | grep -E "Verifies|Verified using"
ls -lh "$OUT_APK"
echo "MUNEOT_OVERLAY_APK_OK"
