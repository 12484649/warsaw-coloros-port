#!/bin/bash
set -euo pipefail
export LC_ALL=C

REPO=/mnt/e/museeee/warsaw-coloros-port
OUT=/mnt/e/museeee/dsu
WORK=/root/build/v30
SRC=/root/build/v29/v29.img
IMG="$WORK/v30.img"
RAW_PENDING="$WORK/.v30.img.partial"
AVB_WSL="$WORK/v30_avb.img"
AVB="$OUT/system_v30_avb.img"
SE="$OUT/pol"
SYSTEM=/system
EXT=/system/system_ext
PRODUCT=/system/product

die() { printf '%s\n' "$*" >&2; exit 1; }

echo "== Clean old /root/build/v27 to save ext4.vhdx space =="
rm -rf /root/build/v27

mkdir -p "$WORK"
exec 9>"$WORK/.build.lock"
flock -n 9 || die "A v30 build is already running."

for f in "$SRC" "$REPO/native/dsu_fand.c" \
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

echo "== [1/5] Compile static aarch64 dsu_fand =="
aarch64-linux-gnu-gcc -O2 -Wall -Wextra -static "$REPO/native/dsu_fand.c" -o "$stage/dsu_fand"
file "$stage/dsu_fand"
ls -lh "$stage/dsu_fand"

cat > "$stage/dsu_fand.rc" <<'EOF'
on post-fs-data
    mkdir /data/misc/dsu_fan 0755 root root
    restorecon_recursive /data/misc/dsu_fan
    write /data/misc/dsu_fan/mode auto

service dsu_fand /system_ext/bin/dsu_fand
    class late_start
    user root
    group root
    seclabel u:r:dsu_fand:s0
    disabled

on property:sys.boot_completed=1
    start dsu_fand

on property:persist.dsu.fan.level=auto
    write /data/misc/dsu_fan/mode auto

on property:persist.dsu.fan.level=0
    write /data/misc/dsu_fan/mode 0

on property:persist.dsu.fan.level=1
    write /data/misc/dsu_fan/mode 1

on property:persist.dsu.fan.level=2
    write /data/misc/dsu_fan/mode 2

on property:persist.dsu.fan.level=3
    write /data/misc/dsu_fan/mode 3

on property:persist.dsu.fan.level=4
    write /data/misc/dsu_fan/mode 4
EOF

echo "== [2/5] Patch power_profile.xml battery.capacity 7800 -> 8550 (Redmi K90 Ultra) =="
PP_PATH="/my_product/etc/power_profile/power_profile.xml"
dump "$PP_PATH" "$stage/power_profile.orig.xml"
python3 - "$stage/power_profile.orig.xml" "$stage/power_profile.xml" <<'PY'
import sys, re
src, dst = sys.argv[1], sys.argv[2]
txt = open(src, "r", encoding="utf-8").read()
new_txt, n = re.subn(r'(<item\s+name="battery\.capacity">)\s*\d+(\.\d+)?\s*(</item>)', r'\g<1>8550\g<3>', txt)
if n != 1:
    raise SystemExit(f"Expected 1 battery.capacity entry, got {n}")
open(dst, "w", encoding="utf-8", newline="\n").write(new_txt)
print("Patched power_profile.xml battery.capacity -> 8550 OK")
PY
grep -n 'battery.capacity' "$stage/power_profile.xml"

echo "== [3/5] Update SELinux (dsu_fand domain, sysfs_thermal, vendor_sysfs_xm_power, dsu_fand_data_file) & verify secilc =="
CIL="$EXT/etc/selinux/system_ext_sepolicy.cil"
FC="$EXT/etc/selinux/system_ext_file_contexts"
POLICY_ID="$EXT/etc/selinux/system_ext_sepolicy_and_mapping.sha256"
dump "$CIL" "$stage/system_ext_sepolicy.cil"
dump "$FC" "$stage/system_ext_file_contexts"

if ! grep -q "/system_ext/bin/dsu_fand" "$stage/system_ext_file_contexts"; then
    cat >> "$stage/system_ext_file_contexts" <<'EOF'
/(system_ext|system/system_ext)/bin/dsu_fand u:object_r:dsu_fand_exec:s0
/data/misc/dsu_fan(/.*)? u:object_r:dsu_fand_data_file:s0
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

if ! grep -q "; === DSU v30 ===" "$stage/system_ext_sepolicy.cil"; then
    cat >> "$stage/system_ext_sepolicy.cil" <<'EOF'

; === DSU v30 ===
(type dsu_fand)
(roletype object_r dsu_fand)
(type dsu_fand_exec)
(roletype object_r dsu_fand_exec)
(type dsu_fand_data_file)
(roletype object_r dsu_fand_data_file)
(typeattributeset domain (dsu_fand))
(typeattributeset coredomain (dsu_fand))
(typeattributeset file_type (dsu_fand_exec))
(typeattributeset exec_type (dsu_fand_exec))
(typeattributeset system_file_type (dsu_fand_exec))
(typeattributeset file_type (dsu_fand_data_file))
(typeattributeset data_file_type (dsu_fand_data_file))
(typeattributeset core_data_file_type (dsu_fand_data_file))
(allow init dsu_fand_exec (file (getattr open read execute map)))
(allow init dsu_fand (process (transition rlimitinh siginh)))
(dontaudit init dsu_fand (process (noatsecure)))
(allow dsu_fand dsu_fand_exec (file (getattr open read execute map entrypoint)))
(typetransition init dsu_fand_exec process dsu_fand)
(allow init dsu_fand_data_file (dir (create getattr setattr search open read write add_name remove_name relabelfrom relabelto)))
(allow init dsu_fand_data_file (file (create getattr setattr open read write unlink relabelfrom relabelto)))
(allow dsu_fand dsu_fand_data_file (dir (getattr search open read write add_name remove_name)))
(allow dsu_fand dsu_fand_data_file (file (create getattr open read write setattr unlink)))
(allow shell dsu_fand_data_file (dir (getattr search open read)))
(allow shell dsu_fand_data_file (file (getattr open read)))
(allow dsu_fand kmsg_device (chr_file (write open getattr)))
(allow dsu_fand sysfs (dir (getattr search open read)))
(allow dsu_fand sysfs (lnk_file (getattr read)))
(allow dsu_fand sysfs_thermal (dir (getattr search open read)))
(allow dsu_fand sysfs_thermal (lnk_file (getattr read)))
(allow dsu_fand sysfs_thermal (file (getattr open read)))
(allow dsu_fand sysfs_batteryinfo (dir (getattr search open read)))
(allow dsu_fand sysfs_batteryinfo (file (getattr open read)))
(allow dsu_fand vendor_sysfs_xm_power (dir (getattr search open read)))
(allow dsu_fand vendor_sysfs_xm_power (file (getattr open read write)))
EOF
fi

grep -v '(policycap functionfs_seclabel)' "$stage/plat.cil" >"$stage/plat.secilc.cil"
policy[0]="$stage/plat.secilc.cil"
secilc -m -M true -G -N -c "${SEPOLICY_VERSION:-30}" -o "$stage/sepolicy" -f /dev/null "${policy[@]}"
echo "secilc COMPILE OK!"
cat "$stage/system_ext_sepolicy.cil" "$stage/ext_mapping.cil" | sha256sum | cut -d ' ' -f 1 >"$stage/system_ext_sepolicy_and_mapping.sha256"

echo "== [4/5] Copy v29.img -> v30.img, install dsu_fand + power_profile.xml + SELinux =="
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

put_file "$EXT/bin/dsu_fand" "$stage/dsu_fand" 0100755 2000 "u:object_r:dsu_fand_exec:s0"
put_file "$EXT/etc/init/dsu_fand.rc" "$stage/dsu_fand.rc" 0100644 0 "u:object_r:system_file:s0"
put_file "$PP_PATH" "$stage/power_profile.xml" 0100644 0 "u:object_r:system_file:s0"
put_file "$CIL" "$stage/system_ext_sepolicy.cil" 0100644 0 "u:object_r:system_file:s0"
put_file "$FC" "$stage/system_ext_file_contexts" 0100644 0 "u:object_r:file_contexts_file:s0"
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

rm -f "$OUT/system_v29_avb.img"
sync
echo 3 > /proc/sys/vm/drop_caches
dd if="$AVB_WSL" of="$AVB" bs=16M status=none
rm -f "$AVB_WSL"
ls -la "$AVB"
echo "V30_BUILD_OK"
