#!/bin/bash
set -euo pipefail
VER="${1:-V1.6.0}"
REPO="/mnt/e/museeee/warsaw-coloros-port"
SRC="/mnt/e/museeee/Warsaw_ColorOS17_V1_Flash"
OUT="/mnt/d/MuneotOS_${VER}_Warsaw_ColorOS17.zip"

mkdir -p "$SRC/META-INF/com/google/android" "$SRC/bin/android"
sed "s/MuneotOS V[0-9.]*/MuneotOS ${VER}/g" "$REPO/release_scripts/META-INF/com/google/android/update-binary" > "$SRC/META-INF/com/google/android/update-binary"
cp -f "$REPO/release_scripts/META-INF/com/google/android/updater-script" "$SRC/META-INF/com/google/android/updater-script"
cp -f "$REPO/release_scripts/tools/sparse2raw" "$SRC/bin/android/sparse2raw"
chmod 0755 "$SRC/META-INF/com/google/android/update-binary" "$SRC/bin/android/sparse2raw"
sh -n "$SRC/META-INF/com/google/android/update-binary"

rm -f "$OUT"
(cd "$SRC" && 7z a -tzip -mx=0 "$OUT" . -xr!backup_stock -xr!super.img -xr!*.tmp)
7z t "$OUT"
BAD=$(7z l -slt "$OUT" | grep -iE 'backup_stock|modemst|persist\.img|devinfo\.img' || true)
test -z "$BAD" || { echo "PRIVACY LEAK: $BAD" >&2; exit 1; }
echo "HYBRID_PACKAGE_OK: $OUT"
