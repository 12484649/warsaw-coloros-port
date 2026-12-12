#!/bin/bash
set -euo pipefail
export LC_ALL=C

OUT=/mnt/e/museeee/dsu
WORK=/root/build/v26
SRC=/root/build/v25/v25.img
IMG="$WORK/v26.img"
RAW_PENDING="$WORK/.v26.img.partial"
AVB_WSL="$WORK/v26_avb.img"
AVB="$OUT/system_v26_avb.img"
SYSTEM=/system
EXT=/system/system_ext
PRODUCT=/system/product

die() { printf '%s\n' "$*" >&2; exit 1; }

echo "== Clean old /root/build/v24 to save ext4.vhdx space =="
rm -rf /root/build/v24

mkdir -p "$WORK"
exec 9>"$WORK/.build.lock"
flock -n 9 || die "A v26 build is already running."

for f in "$SRC" "$OUT/avbtool.py" "$OUT/testkey_rsa2048.pem"; do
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

echo "== [1/4] Patch my_manifest/build.prop, product/etc/build.prop, system/build.prop & dsu-warsaw-props.rc =="
dump "/my_manifest/build.prop" "$stage/my_manifest.build.prop"
dump "$PRODUCT/etc/build.prop" "$stage/product.build.prop"
dump "$SYSTEM/build.prop" "$stage/system.build.prop"
dump "$EXT/etc/init/dsu-warsaw-props.rc" "$stage/dsu-warsaw-props.rc"

python3 - "$stage" <<'PY'
import re, sys
from pathlib import Path

stage = Path(sys.argv[1])

# 1. /my_manifest/build.prop: align with dada port so Build.DEVICE == "warsaw"
#    (unlocks MiuiCamera com.mi.device.Warsaw + Camera2CompatAdapterRole -> Camera 2 roleId=0)
#    while keeping OnePlus brand/model/fingerprint intact.
mm_path = stage / "my_manifest.build.prop"
mm_lines = []
for line in mm_path.read_text().splitlines():
    if line.strip() in (
        "ro.product.vendor.device=OP6113L1",
        "ro.product.odm.device=OP6113L1",
        "ro.product.device=OP6113L1",
    ):
        mm_lines.append("#" + line)
        continue
    if line.strip().startswith(("persist.vendor.cameraid.totalnum=", "ro.product.device=warsaw")):
        continue
    mm_lines.append(line)
mm_lines.extend([
    "# === DSU v26 warsaw camera/device alignment (matching dada) ===",
    "persist.vendor.cameraid.totalnum=7",
    "ro.product.device=warsaw",
])
mm_path.write_text("\n".join(mm_lines) + "\n")
print("Patched my_manifest/build.prop: commented OP6113L1 device overrides, set ro.product.device=warsaw")

# 2. /system/product/etc/build.prop: add dada-verified MiuiCamera / MIUI props
prod_path = stage / "product.build.prop"
prod_add = [
    "ro.product.device=warsaw",
    "ro.product.mod_device=warsaw",
    "ro.product.odm.device=warsaw",
    "ro.product.odm.name=warsaw",
    "ro.miui.region=cn",
    "ro.miui.build.region=cn",
    "ro.miui.notch=1",
    "ro.miui.ui.version.name=V816",
    "ro.miui.ui.version.code=816",
    "ro.mi.os.version.code=4",
    "ro.hardware.camera=xiaomi",
    "vendor.camera.support.mivi=true",
    "hypercamera.disable_app_default_config=true",
    "ro.com.google.lens.oem_camera_package=com.android.camera",
    "ro.product.camera.livephoto.support=3",
    "persist.vendor.camera.gesture.emoji.support=1",
]
prod_keys = {kv.split("=", 1)[0] for kv in prod_add}
prod_lines = [
    l for l in prod_path.read_text().splitlines()
    if not (l.strip() and not l.startswith("#") and l.split("=", 1)[0].strip() in prod_keys)
    and l.strip() != "# === DSU v26 MiuiCamera props ==="
]
prod_lines.append("# === DSU v26 MiuiCamera props ===")
prod_lines.extend(prod_add)
prod_path.write_text("\n".join(prod_lines) + "\n")
print(f"Patched product/etc/build.prop: added {len(prod_add)} warsaw/MiuiCamera props")

# 3. /system/build.prop: concise <91-byte camera whitelists (OplusCamera removed)
aux_val = b"android,com.android.camera"
priv_val = b"com.android.camera"
assert len(aux_val) < 90 and len(priv_val) < 90

def set_prop(path, key, new_val):
    data = path.read_bytes()
    pat = rb"^[ \t]*" + re.escape(key) + rb"[ \t]*=[ \t]*([^\r\n]*)"
    ms = list(re.finditer(pat, data, re.M))
    assert len(ms) == 1, f"Expected 1 {key.decode()} in {path.name}, got {len(ms)}"
    s, e = ms[0].span(1)
    path.write_bytes(data[:s] + new_val + data[e:])
    print(f"{path.name}: {key.decode()}={new_val.decode()} (len={len(new_val)})")

set_prop(stage / "system.build.prop", b"vendor.camera.aux.packagelist", aux_val)
set_prop(stage / "system.build.prop", b"persist.vendor.camera.privapp.list", priv_val)
set_prop(stage / "system.build.prop", b"persist.camera.privapp.list", priv_val)

# 4. /system/system_ext/etc/init/dsu-warsaw-props.rc:
#    - Keep warsaw FOD coords & short camera whitelists
#    - Bump logd ring buffer to 4M so cold-boot mfp-daemon logs never wrap
#    - Clear persist.sys.block.fingerprint & persist.sys.gaia.fingerprint_dev_init_fault on post-fs-data (matching dada nyako.rc)
rc_text = f"""on early-init
    setprop vendor.fingerprint.aidl.support 1
    setprop persist.vendor.fingerprint.sensor_type ultrasonic
    setprop persist.vendor.fingerprint.optical.support 561::2003
    setprop persist.vendor.fingerprint.optical.iconlocation 600
    setprop persist.vendor.camera.expose.aux 1
    setprop vendor.camera.aux.packagelist {aux_val.decode()}
    setprop persist.vendor.camera.privapp.list {priv_val.decode()}
    setprop persist.camera.privapp.list {priv_val.decode()}
    setprop persist.logd.size 4M

on post-fs-data
    setprop persist.sys.block.fingerprint false
    setprop persist.sys.gaia.fingerprint_dev_init_fault 0
"""
(stage / "dsu-warsaw-props.rc").write_text(rc_text)
print("Updated dsu-warsaw-props.rc:")
print(rc_text)
PY

echo "== [2/4] Copy v25.img -> v26.img, remove OplusCamera & apply writes via debugfs =="
cp --sparse=always "$SRC" "$RAW_PENDING"
cmds="$stage/apply.debugfs"
: >"$cmds"

rm_if_exists() {
    local p=$1
    if debugfs -R "stat $p" "$RAW_PENDING" 2>&1 | grep -q 'Inode:'; then
        printf 'rm %s\n' "$p" >>"$cmds"
    fi
}

rmdir_if_exists() {
    local p=$1
    if debugfs -R "stat $p" "$RAW_PENDING" 2>&1 | grep -q 'Inode:'; then
        printf 'rmdir %s\n' "$p" >>"$cmds"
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

# Remove stock ColorOS OplusCamera (per user request & dada reference)
rm_if_exists "/my_product/app/OplusCamera/oat/arm64/OplusCamera.art"
rm_if_exists "/my_product/app/OplusCamera/oat/arm64/OplusCamera.odex"
rm_if_exists "/my_product/app/OplusCamera/oat/arm64/OplusCamera.vdex"
rmdir_if_exists "/my_product/app/OplusCamera/oat/arm64"
rmdir_if_exists "/my_product/app/OplusCamera/oat"
rm_if_exists "/my_product/app/OplusCamera/OplusCamera.apk"
rm_if_exists "/my_product/app/OplusCamera/OplusCamera.apk.prof"
rmdir_if_exists "/my_product/app/OplusCamera"

# Write updated prop & rc files preserving original modes and SELinux labels
put_file "/my_manifest/build.prop" "$stage/my_manifest.build.prop" 0100644 0 "u:object_r:vendor_file:s0"
put_file "$PRODUCT/etc/build.prop" "$stage/product.build.prop" 0100600 0 "u:object_r:system_file:s0"
put_file "$SYSTEM/build.prop" "$stage/system.build.prop" 0100600 0 "u:object_r:system_file:s0"
put_file "$EXT/etc/init/dsu-warsaw-props.rc" "$stage/dsu-warsaw-props.rc" 0100644 0 "u:object_r:system_file:s0"

debugfs -w -f "$cmds" "$RAW_PENDING" >"$stage/debugfs.log" 2>&1 || { cat "$stage/debugfs.log" >&2; die "debugfs failed"; }
if debugfs -R "stat /my_product/app/OplusCamera" "$RAW_PENDING" 2>&1 | grep -q 'Inode:'; then
    die "OplusCamera was not removed cleanly!"
fi
echo "Verified /my_product/app/OplusCamera removed."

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

echo "== [4/4] Export signed v26 image to E: safely =="
rm -f "$OUT/system_v25_avb.img"
sync
echo 3 > /proc/sys/vm/drop_caches
dd if="$AVB_WSL" of="$AVB" bs=16M status=none
rm -f "$AVB_WSL"
ls -la "$AVB"
echo "V26_BUILD_OK"
