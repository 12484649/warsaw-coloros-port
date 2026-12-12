#!/bin/bash
set -euo pipefail
export LC_ALL=C

REPO=/mnt/e/museeee/warsaw-coloros-port
OUT=/mnt/e/museeee/dsu
WORK=/root/build/v33
SRC=/root/build/v32/v32.img
IMG="$WORK/v33.img"
RAW_PENDING="$WORK/.v33.img.partial"
AVB_WSL="$WORK/v33_avb.img"
AVB="$OUT/system_v33_avb.img"
SE="$OUT/pol"
SYSTEM=/system
EXT=/system/system_ext
PRODUCT=/system/product

die() { printf '%s\n' "$*" >&2; exit 1; }

echo "== Clean old /root/build/v31 to save ext4.vhdx space =="
rm -rf /root/build/v31

mkdir -p "$WORK"
exec 9>"$WORK/.build.lock"
flock -n 9 || die "A v33 build is already running."

for f in "$SRC" "$REPO/native/dsu_fand.c" "$REPO/native/warsaw_fan_misc_bridge.c" \
         "$REPO/app/DsuFanControl/build_apk.sh" \
         "$OUT/avbtool.py" "$OUT/testkey_rsa2048.pem" \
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

echo "== [1/4] Compile warsaw_fan_misc_bridge (STABILITY_SYSTEM) & DsuFanControl.apk (Settings ContentObserver bridge) =="
aarch64-linux-gnu-gcc -O2 -Wall -Wextra -static "$REPO/native/warsaw_fan_misc_bridge.c" -o "$stage/warsaw_fan_misc_bridge"
bash "$REPO/app/DsuFanControl/build_apk.sh" "$stage/DsuFanControl.apk"

# Fix dsu_fand.rc: run as user system / group system to match /sys/devices/platform/soc/soc:xiaomi_fan/target_level ownership (eliminates dac_override denial!)
cat > "$stage/dsu_fand.rc" <<'EOF'
on post-fs-data
    mkdir /data/misc/dsu_fan 0755 system system
    chown system system /data/misc/dsu_fan
    restorecon_recursive /data/misc/dsu_fan

service dsu_fand /system_ext/bin/dsu_fand
    class late_start
    user system
    group system
    seclabel u:r:dsu_fand:s0
    socket dsu_fan stream 0666 system system
    disabled

on property:sys.boot_completed=1
    start dsu_fand
EOF

echo "== [2/4] Copy v32.img -> v33.img & update dsu_fand.rc, warsaw_fan_misc_bridge, DsuFanControl.apk =="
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

put_file "$EXT/etc/init/dsu_fand.rc" "$stage/dsu_fand.rc" 0100644 0 "u:object_r:system_file:s0"
put_file "$EXT/bin/warsaw_fan_misc_bridge" "$stage/warsaw_fan_misc_bridge" 0100755 2000 "u:object_r:dsu_fan_bridge_exec:s0"
put_file "$EXT/app/DsuFanControl/DsuFanControl.apk" "$stage/DsuFanControl.apk" 0100644 0 "u:object_r:system_file:s0"

debugfs -w -f "$cmds" "$RAW_PENDING" >"$stage/debugfs.log" 2>&1 || { cat "$stage/debugfs.log" >&2; die "debugfs failed"; }
e2fsck -fy "$RAW_PENDING" || test $? -eq 1
e2fsck -fn "$RAW_PENDING"
mv -f "$RAW_PENDING" "$IMG"

echo "== [3/4] Sign AVB natively inside WSL ext4 =="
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

echo "== [4/4] Export signed v33 image to E: safely =="
rm -f "$OUT/system_v32_avb.img"
sync
echo 3 > /proc/sys/vm/drop_caches
dd if="$AVB_WSL" of="$AVB" bs=16M status=none
rm -f "$AVB_WSL"
ls -la "$AVB"
echo "V33_BUILD_OK"
