#!/bin/bash
set -euo pipefail
export LC_ALL=C

OUT=/mnt/e/museeee/dsu
WORK=/root/build/v24
SRC=/root/build/v23/v23.img
IMG="$WORK/v24.img"
RAW_PENDING="$WORK/.v24.img.partial"
AVB_WSL="$WORK/v24_avb.img"
AVB="$OUT/system_v24_avb.img"
SYSTEM=/system
EXT=/system/system_ext

die() { printf '%s\n' "$*" >&2; exit 1; }

echo "== Clean old /root/build/v22 to save ext4.vhdx space =="
rm -rf /root/build/v22

mkdir -p "$WORK"
exec 9>"$WORK/.build.lock"
flock -n 9 || die "A v24 build is already running."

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

echo "== [1/4] Add com.android.camera to all camera aux & privapp whitelists =="
dump "$SYSTEM/build.prop" "$stage/system.build.prop"
dump "$EXT/etc/build.prop" "$stage/ext.build.prop"
dump "$EXT/etc/init/dsu-warsaw-props.rc" "$stage/dsu-warsaw-props.rc"

python3 - "$stage" <<'PY'
import re, sys
from pathlib import Path

stage = Path(sys.argv[1])

def set_prop(path, key, new_val):
    data = path.read_bytes()
    pat = rb"^[ \t]*" + re.escape(key) + rb"[ \t]*=[ \t]*([^\r\n]*)"
    ms = list(re.finditer(pat, data, re.M))
    assert len(ms) == 1, f"Expected 1 {key.decode()} in {path.name}, got {len(ms)}"
    s, e = ms[0].span(1)
    path.write_bytes(data[:s] + new_val + data[e:])
    print(f"{path.name}: {key.decode()}={new_val.decode()}")

aux_val = b"android,com.android.camera,com.oneplus.camera,com.oppo.camera,com.oplus.engineercamera,com.oplus.camera"
priv_val = b"com.android.camera,com.oneplus.camera,com.oppo.camera,com.oplus.engineercamera,com.oplus.camera"

set_prop(stage / "system.build.prop", b"vendor.camera.aux.packagelist", aux_val)
set_prop(stage / "system.build.prop", b"persist.vendor.camera.privapp.list", priv_val)
set_prop(stage / "system.build.prop", b"persist.camera.privapp.list", priv_val)
set_prop(stage / "ext.build.prop", b"ro.oplus.system.camera.name", b"com.android.camera")
PY

if ! grep -q "persist.vendor.camera.privapp.list" "$stage/dsu-warsaw-props.rc"; then
    cat >> "$stage/dsu-warsaw-props.rc" <<'EOF'
    setprop vendor.camera.aux.packagelist android,com.android.camera,com.oneplus.camera,com.oppo.camera,com.oplus.engineercamera,com.oplus.camera
    setprop persist.vendor.camera.privapp.list com.android.camera,com.oneplus.camera,com.oppo.camera,com.oplus.engineercamera,com.oplus.camera
    setprop persist.camera.privapp.list com.android.camera,com.oneplus.camera,com.oppo.camera,com.oplus.engineercamera,com.oplus.camera
    setprop persist.vendor.camera.expose.aux 1
EOF
fi
cat "$stage/dsu-warsaw-props.rc"

echo "== [2/4] Copy v23.img -> v24.img and apply writes via debugfs =="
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

put_file "$SYSTEM/build.prop" "$stage/system.build.prop" 0100600 0 "u:object_r:system_file:s0"
put_file "$EXT/etc/build.prop" "$stage/ext.build.prop" 0100600 0 "u:object_r:system_file:s0"
put_file "$EXT/etc/init/dsu-warsaw-props.rc" "$stage/dsu-warsaw-props.rc" 0100644 0 "u:object_r:system_file:s0"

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

echo "== [4/4] Export signed v24 image to E: safely =="
rm -f "$OUT/system_v23_avb.img"
sync
echo 3 > /proc/sys/vm/drop_caches
dd if="$AVB_WSL" of="$AVB" bs=16M status=none
rm -f "$AVB_WSL"
ls -la "$AVB"
echo "V24_BUILD_OK"
