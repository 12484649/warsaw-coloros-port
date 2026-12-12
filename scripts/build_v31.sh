#!/bin/bash
set -euo pipefail
export LC_ALL=C

REPO=/mnt/e/museeee/warsaw-coloros-port
OUT=/mnt/e/museeee/dsu
WORK=/root/build/v31
SRC=/root/build/v30/v30.img
IMG="$WORK/v31.img"
RAW_PENDING="$WORK/.v31.img.partial"
AVB_WSL="$WORK/v31_avb.img"
AVB="$OUT/system_v31_avb.img"
SE="$OUT/pol"
SYSTEM=/system
EXT=/system/system_ext
PRODUCT=/system/product

die() { printf '%s\n' "$*" >&2; exit 1; }

echo "== Clean old /root/build/v29 to save ext4.vhdx space =="
rm -rf /root/build/v29

mkdir -p "$WORK"
exec 9>"$WORK/.build.lock"
flock -n 9 || die "A v31 build is already running."

for f in "$SRC" "$REPO/native/dsu_fand.c" "$REPO/app/DsuFanControl/build_apk.sh" \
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

echo "== [1/5] Compile static aarch64 dsu_fand (with Unix socket) & DsuFanControl.apk =="
aarch64-linux-gnu-gcc -O2 -Wall -Wextra -static "$REPO/native/dsu_fand.c" -o "$stage/dsu_fand"
file "$stage/dsu_fand"
bash "$REPO/app/DsuFanControl/build_apk.sh" "$stage/DsuFanControl.apk"

cat > "$stage/dsu_fand.rc" <<'EOF'
on post-fs-data
    mkdir /data/misc/dsu_fan 0755 root root
    restorecon_recursive /data/misc/dsu_fan

service dsu_fand /system_ext/bin/dsu_fand
    class late_start
    user root
    group root
    seclabel u:r:dsu_fand:s0
    socket dsu_fan stream 0666 root root
    disabled

on property:sys.boot_completed=1
    start dsu_fand
EOF

echo "== [2/5] Update SELinux (dsu_fan_socket + untrusted_app_all connect + mlstrusted) & verify secilc =="
CIL="$EXT/etc/selinux/system_ext_sepolicy.cil"
FC="$EXT/etc/selinux/system_ext_file_contexts"
POLICY_ID="$EXT/etc/selinux/system_ext_sepolicy_and_mapping.sha256"
dump "$CIL" "$stage/system_ext_sepolicy.cil"
dump "$FC" "$stage/system_ext_file_contexts"

if ! grep -q "/dev/socket/dsu_fan" "$stage/system_ext_file_contexts"; then
    cat >> "$stage/system_ext_file_contexts" <<'EOF'
/dev/socket/dsu_fan u:object_r:dsu_fan_socket:s0
EOF
fi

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

if ! grep -q "; === DSU v31 ===" "$stage/system_ext_sepolicy.cil"; then
    cat >> "$stage/system_ext_sepolicy.cil" <<'EOF'

; === DSU v31 ===
(type dsu_fan_socket)
(roletype object_r dsu_fan_socket)
(typeattributeset file_type (dsu_fan_socket))
(typeattributeset mlstrustedobject (dsu_fan_socket))
(typeattributeset mlstrustedsubject (dsu_fand))
(allow init dsu_fan_socket (sock_file (create setattr getattr unlink relabelfrom relabelto)))
(allow init dsu_fand (unix_stream_socket (create bind listen setopt getopt getattr)))
(allow dsu_fand dsu_fan_socket (sock_file (getattr read write)))
(allow dsu_fand vendor_sysfs_qcom_battery (dir (getattr search open read)))
(allow dsu_fand vendor_sysfs_qcom_battery (file (getattr open read)))
(allow untrusted_app_all dsu_fan_socket (sock_file (write getattr)))
(allow untrusted_app_all dsu_fand (unix_stream_socket (connectto)))
(allow shell dsu_fan_socket (sock_file (write getattr)))
(allow shell dsu_fand (unix_stream_socket (connectto)))
EOF
fi

grep -v '(policycap functionfs_seclabel)' "$stage/plat.cil" >"$stage/plat.secilc.cil"
policy[0]="$stage/plat.secilc.cil"
secilc -m -M true -G -N -c "${SEPOLICY_VERSION:-30}" -o "$stage/sepolicy" -f /dev/null "${policy[@]}"
echo "secilc COMPILE OK!"
cat "$stage/system_ext_sepolicy.cil" "$stage/ext_mapping.cil" | sha256sum | cut -d ' ' -f 1 >"$stage/system_ext_sepolicy_and_mapping.sha256"

echo "== [3/5] Copy v30.img -> v31.img, install dsu_fand + DsuFanControl.apk + SELinux =="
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

mkdir_if_missing "$EXT/app/DsuFanControl" "u:object_r:system_file:s0"
put_file "$EXT/app/DsuFanControl/DsuFanControl.apk" "$stage/DsuFanControl.apk" 0100644 0 "u:object_r:system_file:s0"
put_file "$EXT/bin/dsu_fand" "$stage/dsu_fand" 0100755 2000 "u:object_r:dsu_fand_exec:s0"
put_file "$EXT/etc/init/dsu_fand.rc" "$stage/dsu_fand.rc" 0100644 0 "u:object_r:system_file:s0"
put_file "$CIL" "$stage/system_ext_sepolicy.cil" 0100644 0 "u:object_r:system_file:s0"
put_file "$FC" "$stage/system_ext_file_contexts" 0100644 0 "u:object_r:file_contexts_file:s0"
put_file "$POLICY_ID" "$stage/system_ext_sepolicy_and_mapping.sha256" 0100644 0 "u:object_r:system_file:s0"

debugfs -w -f "$cmds" "$RAW_PENDING" >"$stage/debugfs.log" 2>&1 || { cat "$stage/debugfs.log" >&2; die "debugfs failed"; }
e2fsck -fy "$RAW_PENDING" || test $? -eq 1
e2fsck -fn "$RAW_PENDING"
mv -f "$RAW_PENDING" "$IMG"

echo "== [4/5] Sign AVB natively inside WSL ext4 =="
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

echo "== [5/5] Export signed v31 image to E: safely =="
rm -f "$OUT/system_v30_avb.img"
sync
echo 3 > /proc/sys/vm/drop_caches
dd if="$AVB_WSL" of="$AVB" bs=16M status=none
rm -f "$AVB_WSL"
ls -la "$AVB"
echo "V31_BUILD_OK"
