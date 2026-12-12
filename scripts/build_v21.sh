#!/bin/bash
set -euo pipefail
export LC_ALL=C

OUT=/mnt/e/museeee/dsu
WORK=/root/build/v21
SRC=/root/build/v20/v20.img
IMG="$WORK/v21.img"
RAW_PENDING="$WORK/.v21.img.partial"
AVB="$OUT/system_v21_avb.img"
AVB_PENDING="$OUT/.system_v21_avb.img.partial"
SE="$OUT/pol"
SYSTEM=/system
EXT=/system/system_ext
PRODUCT=/system/product

PERF_BIN=/root/build/ref_odm/bin/hw/vendor-oplus-hardware-performance-V1-service
PG_LIB=/root/build/ref_vendor/lib64/libprocessgroup.so
VOL_SRC=/mnt/e/museeee/codex_vol_work/warsaw_vendor_ape_sv.xml

die() { printf '%s\n' "$*" >&2; exit 1; }

echo "== Clean old /root/build/v19 to save ext4.vhdx space =="
rm -rf /root/build/v19

mkdir -p "$WORK"
exec 9>"$WORK/.build.lock"
flock -n 9 || die "A v21 build is already running."

for f in "$SRC" "$PERF_BIN" "$PG_LIB" "$VOL_SRC" "$OUT/avbtool.py" "$OUT/testkey_rsa2048.pem" \
         "$SE/vendor_selinux/plat_sepolicy_vers.txt" "$SE/vendor_selinux/plat_pub_versioned.cil" \
         "$SE/vendor_selinux/vendor_sepolicy.cil" "$SE/odm_selinux/odm_sepolicy.cil"; do
    test -s "$f" || die "Missing input: $f"
done

stage=$(mktemp -d "$WORK/stage.XXXXXX")
cleanup() {
    rm -f -- "$RAW_PENDING" "$AVB_PENDING"
    rm -rf -- "$stage"
}
trap cleanup EXIT

image="$SRC"
dump() {
    debugfs -R "dump $1 $2" "$image" >/dev/null 2>&1 || die "dump failed: $1"
    test -s "$2" || die "empty dump: $1"
}

echo "== [1/6] Patch vendor-oplus-hardware-performance-V1-service DT_NEEDED libprocessgroup.so -> libprocessgrp_d.so =="
cp "$PERF_BIN" "$stage/vendor-oplus-hardware-performance-V1-service"
python3 - "$stage/vendor-oplus-hardware-performance-V1-service" <<'PY'
import sys
from pathlib import Path
p = Path(sys.argv[1])
data = p.read_bytes()
old = b"libprocessgroup.so\x00"
new = b"libprocessgrp_d.so\x00"
assert len(old) == len(new)
cnt = data.count(old)
assert cnt >= 1, "libprocessgroup.so not found in binary"
p.write_bytes(data.replace(old, new))
print(f"Replaced {cnt} occurrence(s) of libprocessgroup.so -> libprocessgrp_d.so")
PY

echo "== [2/6] Build tuned dsu_audio_policy_engine_stream_volumes.xml (full 0 dB speaker & smooth slider) =="
python3 - "$VOL_SRC" "$stage/dsu_audio_policy_engine_stream_volumes.xml" <<'PY'
import re, sys
from pathlib import Path

xml = Path(sys.argv[1]).read_text()

# Replace music DEVICE_CATEGORY_SPEAKER curve (was capping at -1200 mB = -12 dB!)
new_speaker = """        <volume deviceCategory="DEVICE_CATEGORY_SPEAKER">
            <point>1,-4800</point>
            <point>10,-4000</point>
            <point>20,-3300</point>
            <point>30,-2700</point>
            <point>40,-2200</point>
            <point>50,-1700</point>
            <point>60,-1300</point>
            <point>70,-900</point>
            <point>80,-600</point>
            <point>90,-300</point>
            <point>100,0</point>
        </volume>"""

new_headset = """        <volume deviceCategory="DEVICE_CATEGORY_HEADSET">
            <point>1,-5200</point>
            <point>10,-4400</point>
            <point>20,-3600</point>
            <point>30,-2900</point>
            <point>40,-2300</point>
            <point>50,-1800</point>
            <point>60,-1350</point>
            <point>70,-950</point>
            <point>80,-600</point>
            <point>90,-300</point>
            <point>100,0</point>
        </volume>"""

m = re.search(r'(<volumeGroup>\s*<name>music</name>.*?</volumeGroup>)', xml, re.S)
assert m, "music volumeGroup not found"
mg = m.group(1)
mg2, n1 = re.subn(r'[ \t]*<volume deviceCategory="DEVICE_CATEGORY_SPEAKER">.*?</volume>', new_speaker, mg, count=1, flags=re.S)
mg2, n2 = re.subn(r'[ \t]*<volume deviceCategory="DEVICE_CATEGORY_HEADSET">.*?</volume>', new_headset, mg2, count=1, flags=re.S)
assert n1 == 1 and n2 == 1, f"Failed to patch music curves: n1={n1}, n2={n2}"
out = xml[:m.start()] + mg2 + xml[m.end():]
Path(sys.argv[2]).write_text(out)
print("Generated tuned dsu_audio_policy_engine_stream_volumes.xml OK")
PY

echo "== [3/6] Update dsu-audio-bind.rc & dsu-vibrator.rc (class hal!) =="
dump "$EXT/etc/init/dsu-audio-bind.rc" "$stage/dsu-audio-bind.rc"
if ! grep -q "dsu_audio_policy_engine_stream_volumes.xml" "$stage/dsu-audio-bind.rc"; then
    cat >>"$stage/dsu-audio-bind.rc" <<'EOF'
    mount none /system/system_ext/etc/dsu_audio_policy_engine_stream_volumes.xml /vendor/etc/audio_policy_engine_stream_volumes.xml bind
EOF
fi
cat "$stage/dsu-audio-bind.rc"

cat >"$stage/dsu-vibrator.rc" <<'EOF'
service dsu_vibrator /system/system_ext/bin/vendor.oplus.hardware.vibrator-service
    class hal
    user system
    group system input audio
    setenv COLOROS_VIBRATOR_ENABLE_OPLUS_EXTENSION 1
EOF

echo "== [4/6] Update system_ext_sepolicy.cil & verify with secilc =="
CIL="$EXT/etc/selinux/system_ext_sepolicy.cil"
POLICY_ID="$EXT/etc/selinux/system_ext_sepolicy_and_mapping.sha256"
dump "$CIL" "$stage/system_ext_sepolicy.cil"

version=$(tr -d '\r\n' <"$SE/vendor_selinux/plat_sepolicy_vers.txt")
policy=()
add_cil() { dump "$1" "$stage/$2"; policy+=("$stage/$2"); }
add_cil "$SYSTEM/etc/selinux/plat_sepolicy.cil" plat.cil
add_cil "$SYSTEM/etc/selinux/mapping/$version.cil" plat_mapping.cil
add_cil "$SYSTEM/etc/selinux/mapping/$version.compat.cil" plat_compat.cil
policy+=("$stage/system_ext_sepolicy.cil")
add_cil "$EXT/etc/selinux/mapping/$version.cil" ext_mapping.cil
add_cil "$EXT/etc/selinux/mapping/$version.compat.cil" ext_compat.cil
add_cil "$PRODUCT/etc/selinux/product_sepolicy.cil" product.cil
add_cil "$PRODUCT/etc/selinux/mapping/$version.cil" product_mapping.cil
policy+=("$SE/vendor_selinux/plat_pub_versioned.cil" "$SE/vendor_selinux/vendor_sepolicy.cil" "$SE/odm_selinux/odm_sepolicy.cil")

if ! grep -q "; === DSU v21 ===" "$stage/system_ext_sepolicy.cil"; then
    cat >>"$stage/system_ext_sepolicy.cil" <<'EOF'

; === DSU v21 ===
(allow dsu_cryptoeng vendor_persist_data_file (dir (create)))
EOF
fi

grep -v '(policycap functionfs_seclabel)' "$stage/plat.cil" >"$stage/plat.secilc.cil"
policy[0]="$stage/plat.secilc.cil"
secilc -m -M true -G -N -c "${SEPOLICY_VERSION:-30}" -o "$stage/sepolicy" -f /dev/null "${policy[@]}"
echo "secilc COMPILE OK!"
cat "$stage/system_ext_sepolicy.cil" "$stage/ext_mapping.cil" | sha256sum | cut -d ' ' -f 1 >"$stage/system_ext_sepolicy_and_mapping.sha256"

echo "== [5/6] Copy v20.img -> v21.img and apply writes via debugfs =="
cp --sparse=always "$SRC" "$RAW_PENDING"
cmds="$stage/apply.debugfs"
: >"$cmds"
put_file() {
    local dst=$1 src=$2 mode=$3 gid=$4 ctx=$5
    if debugfs -R "stat $dst" "$RAW_PENDING" 2>&1 | grep -q 'Inode:'; then
        printf 'rm %s\n' "$dst" >>"$cmds"
    fi
    printf 'write %s %s\n' "$src" "$dst" >>"$cmds"
    printf 'sif %s mode %s\n' "$dst" "$mode" >>"$cmds"
    printf 'sif %s uid 0\n' "$dst" >>"$cmds"
    printf 'sif %s gid %s\n' "$dst" "$gid" >>"$cmds"
    printf 'ea_set %s security.selinux "%s\\000"\n' "$dst" "$ctx" >>"$cmds"
}

put_file "$EXT/bin/vendor-oplus-hardware-performance-V1-service" "$stage/vendor-oplus-hardware-performance-V1-service" 0100755 2000 "u:object_r:dsu_perf_exec:s0"
put_file "$EXT/lib64/libprocessgrp_d.so" "$PG_LIB" 0100644 0 "u:object_r:system_lib_file:s0"
put_file "$EXT/etc/dsu_audio_policy_engine_stream_volumes.xml" "$stage/dsu_audio_policy_engine_stream_volumes.xml" 0100644 0 "u:object_r:system_file:s0"
put_file "$EXT/etc/init/dsu-audio-bind.rc" "$stage/dsu-audio-bind.rc" 0100644 0 "u:object_r:system_file:s0"
put_file "$EXT/etc/init/dsu-vibrator.rc" "$stage/dsu-vibrator.rc" 0100644 0 "u:object_r:system_file:s0"
put_file "$CIL" "$stage/system_ext_sepolicy.cil" 0100644 0 "u:object_r:system_file:s0"
put_file "$POLICY_ID" "$stage/system_ext_sepolicy_and_mapping.sha256" 0100644 0 "u:object_r:system_file:s0"

debugfs -w -f "$cmds" "$RAW_PENDING" >"$stage/debugfs.log" 2>&1 || { cat "$stage/debugfs.log" >&2; die "debugfs failed"; }
e2fsck -fy "$RAW_PENDING" || test $? -eq 1
e2fsck -fn "$RAW_PENDING"
mv -f "$RAW_PENDING" "$IMG"

echo "== [6/6] Copy to E: and sign AVB =="
rm -f "$OUT/system_v20_avb.img"
cp "$IMG" "$AVB_PENDING"
python3 "$OUT/avbtool.py" add_hashtree_footer \
    --image "$AVB_PENDING" \
    --partition_name system \
    --partition_size 15214227456 \
    --hash_algorithm sha256 \
    --algorithm SHA256_RSA2048 \
    --key "$OUT/testkey_rsa2048.pem" \
    --do_not_generate_fec
python3 "$OUT/avbtool.py" info_image --image "$AVB_PENDING"
mv -f "$AVB_PENDING" "$AVB"
md5sum "$AVB"
echo "V21_BUILD_OK"
