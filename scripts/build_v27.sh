#!/bin/bash
set -euo pipefail
export LC_ALL=C

OUT=/mnt/e/museeee/dsu
WORK=/root/build/v27
SRC=/root/build/v26/v26.img
IMG="$WORK/v27.img"
RAW_PENDING="$WORK/.v27.img.partial"
AVB_WSL="$WORK/v27_avb.img"
AVB="$OUT/system_v27_avb.img"
SE="$OUT/pol"
CAM="$OUT/warsaw_miuicamera"
VOL_SRC=/mnt/e/museeee/codex_vol_work/warsaw_vendor_ape_sv.xml
SYSTEM=/system
EXT=/system/system_ext
PRODUCT=/system/product

die() { printf '%s\n' "$*" >&2; exit 1; }

echo "== Clean old /root/build/v25 to save ext4.vhdx space =="
rm -rf /root/build/v25

mkdir -p "$WORK"
exec 9>"$WORK/.build.lock"
flock -n 9 || die "A v27 build is already running."

for f in "$SRC" "$CAM/CameraCtaStub.apk" "$VOL_SRC" "$OUT/avbtool.py" "$OUT/testkey_rsa2048.pem" \
         "$SE/vendor_selinux/plat_sepolicy_vers.txt" "$SE/vendor_selinux/plat_pub_versioned.cil" \
         "$SE/vendor_selinux/vendor_sepolicy.cil" "$SE/odm_selinux/odm_sepolicy.cil"; do
    test -s "$f" || die "Missing input: $f"
done

stage=$(mktemp -d "$WORK/stage.XXXXXX")
cleanup() {
    rm -f -- "$RAW_PENDING" "$AVB_WSL"
    rm -rf -- "$stage"
}
trap cleanup EXIT

image="$SRC"
dump() {
    debugfs -R "dump $1 $2" "$image" >/dev/null 2>&1 || die "dump failed: $1"
    test -s "$2" || die "empty dump: $1"
}

echo "== [1/5] Tune media volume curve (gentler low-end matching stock K90U, full 0 dB max) =="
python3 - "$VOL_SRC" "$stage/dsu_audio_policy_engine_stream_volumes.xml" <<'PY'
import re, sys
from pathlib import Path

xml = Path(sys.argv[1]).read_text()

# Stock warsaw starts at -7317 mB (1%) and caps at -1200 mB (100%).
# Blend gentle low-end (-6800 mB at 1%) with full 0 dB max at 100%.
new_speaker = """        <volume deviceCategory="DEVICE_CATEGORY_SPEAKER">
            <point>1,-6800</point>
            <point>2,-6200</point>
            <point>7,-5500</point>
            <point>13,-4800</point>
            <point>20,-4200</point>
            <point>30,-3400</point>
            <point>40,-2700</point>
            <point>50,-2100</point>
            <point>60,-1600</point>
            <point>70,-1150</point>
            <point>80,-750</point>
            <point>90,-380</point>
            <point>100,0</point>
        </volume>"""

new_headset = """        <volume deviceCategory="DEVICE_CATEGORY_HEADSET">
            <point>1,-6200</point>
            <point>10,-5200</point>
            <point>20,-4300</point>
            <point>30,-3500</point>
            <point>40,-2800</point>
            <point>50,-2200</point>
            <point>60,-1650</point>
            <point>70,-1150</point>
            <point>80,-700</point>
            <point>90,-350</point>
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
print("Generated gentler low-end dsu_audio_policy_engine_stream_volumes.xml OK")
PY

echo "== [2/5] Align warsaw FOD iconlocation 600 -> 690 (2772 - 690 = 2082 exact sensor center) =="
dump "$EXT/etc/init/dsu-warsaw-props.rc" "$stage/dsu-warsaw-props.rc"
sed -i 's/setprop persist.vendor.fingerprint.optical.iconlocation 600/setprop persist.vendor.fingerprint.optical.iconlocation 690/' "$stage/dsu-warsaw-props.rc"
grep -q "iconlocation 690" "$stage/dsu-warsaw-props.rc" || die "iconlocation update failed"
cat "$stage/dsu-warsaw-props.rc"

echo "== [3/5] Polish SELinux rules (vendor_mfp-daemon touch prop + dsu_cryptoeng setattr) & verify secilc =="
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

if ! grep -q "; === DSU v27 ===" "$stage/system_ext_sepolicy.cil"; then
    cat >> "$stage/system_ext_sepolicy.cil" <<'EOF'

; === DSU v27 ===
(allow dsu_cryptoeng vendor_persist_data_file (file (setattr)))
(allow vendor_mfp-daemon vendor_touch_hostprocess_prop (file (read getattr map open)))
EOF
fi

grep -v '(policycap functionfs_seclabel)' "$stage/plat.cil" >"$stage/plat.secilc.cil"
policy[0]="$stage/plat.secilc.cil"
secilc -m -M true -G -N -c "${SEPOLICY_VERSION:-30}" -o "$stage/sepolicy" -f /dev/null "${policy[@]}"
echo "secilc COMPILE OK!"
cat "$stage/system_ext_sepolicy.cil" "$stage/ext_mapping.cil" | sha256sum | cut -d ' ' -f 1 >"$stage/system_ext_sepolicy_and_mapping.sha256"

echo "== [4/5] Copy v26.img -> v27.img, bake CameraCtaStub + volume + FOD align + SELinux =="
cp --sparse=always "$SRC" "$RAW_PENDING"
cmds="$stage/apply.debugfs"
: >"$cmds"

mkdir_if_missing() {
    local d=$1 ctx=$2
    if ! debugfs -R "stat $d" "$RAW_PENDING" 2>&1 | grep -q 'Inode:'; then
        printf 'mkdir %s\n' "$d" >>"$cmds"
        printf 'sif %s mode 040755\n' "$d" >>"$cmds"
        printf 'sif %s uid 0\n' "$d" >>"$cmds"
        printf 'sif %s gid 0\n' "$d" >>"$cmds"
        printf 'ea_set %s security.selinux "%s\\000"\n' "$d" "$ctx" >>"$cmds"
    fi
}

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

mkdir_if_missing "$PRODUCT/app/CameraCtaStub" "u:object_r:system_file:s0"
put_file "$PRODUCT/app/CameraCtaStub/CameraCtaStub.apk" "$CAM/CameraCtaStub.apk" 0100644 0 "u:object_r:system_file:s0"
put_file "$EXT/etc/dsu_audio_policy_engine_stream_volumes.xml" "$stage/dsu_audio_policy_engine_stream_volumes.xml" 0100644 0 "u:object_r:system_file:s0"
put_file "$EXT/etc/init/dsu-warsaw-props.rc" "$stage/dsu-warsaw-props.rc" 0100644 0 "u:object_r:system_file:s0"
put_file "$CIL" "$stage/system_ext_sepolicy.cil" 0100644 0 "u:object_r:system_file:s0"
put_file "$POLICY_ID" "$stage/system_ext_sepolicy_and_mapping.sha256" 0100644 0 "u:object_r:system_file:s0"

debugfs -w -f "$cmds" "$RAW_PENDING" >"$stage/debugfs.log" 2>&1 || { cat "$stage/debugfs.log" >&2; die "debugfs failed"; }
e2fsck -fy "$RAW_PENDING" || test $? -eq 1
e2fsck -fn "$RAW_PENDING"
mv -f "$RAW_PENDING" "$IMG"

echo "== [5/5] Sign AVB natively inside WSL ext4 & export to E: =="
cp --sparse=always "$IMG" "$AVB_WSL"
python3 "$OUT/avbtool.py" add_hashtree_footer \
    --image "$AVB_WSL" \
    --partition_name system \
    --partition_size 15214227456 \
    --hash_algorithm sha256 \
    --algorithm SHA256_RSA2048 \
    --key "$OUT/testkey_rsa2048.pem" \
    --do_not_generate_fec
python3 "$OUT/avbtool.py" info_image --image "$AVB_WSL"
md5sum "$AVB_WSL"

rm -f "$OUT/system_v26_avb.img"
sync
echo 3 > /proc/sys/vm/drop_caches
dd if="$AVB_WSL" of="$AVB" bs=16M status=none
rm -f "$AVB_WSL"
ls -la "$AVB"
echo "V27_BUILD_OK"
