#!/bin/bash
set -euo pipefail
export LC_ALL=C

OUT=/mnt/e/museeee/dsu
WORK=/root/build/v23
SRC=/root/build/v22/v22.img
IMG="$WORK/v23.img"
RAW_PENDING="$WORK/.v23.img.partial"
AVB_WSL="$WORK/v23_avb.img"
AVB="$OUT/system_v23_avb.img"
SE="$OUT/pol"
CAM="$OUT/warsaw_miuicamera"
SYSTEM=/system
EXT=/system/system_ext
PRODUCT=/system/product

die() { printf '%s\n' "$*" >&2; exit 1; }

echo "== Clean old /root/build/v21 to save ext4.vhdx space =="
rm -rf /root/build/v21

mkdir -p "$WORK"
exec 9>"$WORK/.build.lock"
flock -n 9 || die "A v23 build is already running."

for f in "$SRC" "$CAM/MiuiCamera.apk" "$CAM/libcamera_algoup_jni.xiaomi.so" "$CAM/libcamera_mianode_jni.xiaomi.so" \
         "$CAM/vendor.xiaomi.hardware.aidlcampostproc-V1-ndk.so" "$CAM/vendor.xiaomi.hardware.campostproc@1.0.so" \
         "$CAM/vendor.xiaomi.hardware.quickcamera-V1-ndk.so" "$CAM/privapp-permissions-miuicamera.xml" \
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

image="$SRC"
dump() {
    debugfs -R "dump $1 $2" "$image" >/dev/null 2>&1 || die "dump failed: $1"
    test -s "$2" || die "empty dump: $1"
}

echo "== [1/6] Prepare MiuiCamera permissions XML & public.libraries-xiaomi.txt =="
{
    echo '<?xml version="1.0" encoding="utf-8"?>'
    echo '<permissions>'
    tr -d '\r' < "$CAM/privapp-permissions-miuicamera.xml"
    echo '</permissions>'
} > "$stage/privapp-permissions-miuicamera.xml"

cat > "$stage/public.libraries-xiaomi.txt" <<'EOF'
libcamera_algoup_jni.xiaomi.so
libcamera_mianode_jni.xiaomi.so
EOF

echo "== [2/6] Update dsu-warsaw-props.rc with warsaw FOD coordinates =="
dump "$EXT/etc/init/dsu-warsaw-props.rc" "$stage/dsu-warsaw-props.rc"
if ! grep -q "persist.vendor.fingerprint.optical.support" "$stage/dsu-warsaw-props.rc"; then
    cat >> "$stage/dsu-warsaw-props.rc" <<'EOF'
    setprop persist.vendor.fingerprint.optical.support 561::2003
    setprop persist.vendor.fingerprint.optical.iconlocation 600
EOF
fi
cat "$stage/dsu-warsaw-props.rc"

echo "== [3/6] Update system_ext_sepolicy.cil & verify with secilc =="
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

if ! grep -q "; === DSU v23 ===" "$stage/system_ext_sepolicy.cil"; then
    cat >> "$stage/system_ext_sepolicy.cil" <<'EOF'

; === DSU v23 ===
(allow dsu_cryptoeng vendor_persist_data_file (dir (setattr)))
(allow dsu_perf sysfs_zram (dir (search open read getattr)))
(allow dsu_perf sysfs_zram (file (open read getattr)))
EOF
fi

grep -v '(policycap functionfs_seclabel)' "$stage/plat.cil" >"$stage/plat.secilc.cil"
policy[0]="$stage/plat.secilc.cil"
secilc -m -M true -G -N -c "${SEPOLICY_VERSION:-30}" -o "$stage/sepolicy" -f /dev/null "${policy[@]}"
echo "secilc COMPILE OK!"
cat "$stage/system_ext_sepolicy.cil" "$stage/ext_mapping.cil" | sha256sum | cut -d ' ' -f 1 >"$stage/system_ext_sepolicy_and_mapping.sha256"

echo "== [4/6] Copy v22.img -> v23.img and apply MiuiCamera + Fingerprint A/B fix via debugfs =="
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

# 1. MiuiCamera APK + libs + permissions + pipeline_infos
mkdir_if_missing "$PRODUCT/priv-app/MiuiCamera" "u:object_r:system_file:s0"
put_file "$PRODUCT/priv-app/MiuiCamera/MiuiCamera.apk" "$CAM/MiuiCamera.apk" 0100644 0 "u:object_r:system_file:s0"
put_file "$PRODUCT/etc/permissions/privapp-permissions-miuicamera.xml" "$stage/privapp-permissions-miuicamera.xml" 0100644 0 "u:object_r:system_file:s0"

put_file "$EXT/lib64/libcamera_algoup_jni.xiaomi.so" "$CAM/libcamera_algoup_jni.xiaomi.so" 0100644 0 "u:object_r:system_lib_file:s0"
put_file "$EXT/lib64/libcamera_mianode_jni.xiaomi.so" "$CAM/libcamera_mianode_jni.xiaomi.so" 0100644 0 "u:object_r:system_lib_file:s0"
put_file "$EXT/lib64/vendor.xiaomi.hardware.aidlcampostproc-V1-ndk.so" "$CAM/vendor.xiaomi.hardware.aidlcampostproc-V1-ndk.so" 0100644 0 "u:object_r:system_lib_file:s0"
put_file "$EXT/lib64/vendor.xiaomi.hardware.campostproc@1.0.so" "$CAM/vendor.xiaomi.hardware.campostproc@1.0.so" 0100644 0 "u:object_r:system_lib_file:s0"
put_file "$EXT/lib64/vendor.xiaomi.hardware.quickcamera-V1-ndk.so" "$CAM/vendor.xiaomi.hardware.quickcamera-V1-ndk.so" 0100644 0 "u:object_r:system_lib_file:s0"
put_file "$EXT/etc/public.libraries-xiaomi.txt" "$stage/public.libraries-xiaomi.txt" 0100644 0 "u:object_r:system_file:s0"

mkdir_if_missing "$PRODUCT/etc/pipeline_infos" "u:object_r:system_file:s0"
mkdir_if_missing "$PRODUCT/etc/pipeline_infos/com.android.camera" "u:object_r:system_file:s0"
for pf in "$CAM/pipeline_com.android.camera"/*; do
    if [ -f "$pf" ]; then
        bn=$(basename "$pf")
        put_file "$PRODUCT/etc/pipeline_infos/com.android.camera/$bn" "$pf" 0100644 0 "u:object_r:system_file:s0"
    fi
done

# 2. Fingerprint A/B fix: remove unlock_without_icon.xml (suppresses cmd 1020 / tx 1019) + add warsaw FOD props
if debugfs -R "stat /my_product/etc/permissions/oplus.fingerprint.unlock_without_icon.xml" "$RAW_PENDING" 2>&1 | grep -q 'Inode:'; then
    printf 'rm /my_product/etc/permissions/oplus.fingerprint.unlock_without_icon.xml\n' >>"$cmds"
fi
put_file "$EXT/etc/init/dsu-warsaw-props.rc" "$stage/dsu-warsaw-props.rc" 0100644 0 "u:object_r:system_file:s0"

# 3. SELinux
put_file "$CIL" "$stage/system_ext_sepolicy.cil" 0100644 0 "u:object_r:system_file:s0"
put_file "$POLICY_ID" "$stage/system_ext_sepolicy_and_mapping.sha256" 0100644 0 "u:object_r:system_file:s0"

debugfs -w -f "$cmds" "$RAW_PENDING" >"$stage/debugfs.log" 2>&1 || { cat "$stage/debugfs.log" >&2; die "debugfs failed"; }
e2fsck -fy "$RAW_PENDING" || test $? -eq 1
e2fsck -fn "$RAW_PENDING"
mv -f "$RAW_PENDING" "$IMG"

echo "== [5/6] Sign AVB natively inside WSL ext4 =="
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

echo "== [6/6] Export signed v23 image to E: safely =="
rm -f "$OUT/system_v22_avb.img"
sync
echo 3 > /proc/sys/vm/drop_caches
dd if="$AVB_WSL" of="$AVB" bs=16M status=none
rm -f "$AVB_WSL"
ls -la "$AVB"
echo "V23_BUILD_OK"
