#!/bin/bash
set -euo pipefail
export LC_ALL=C

OUT=/mnt/e/museeee/dsu
WORK=/root/build/v25
SRC=/root/build/v24/v24.img
IMG="$WORK/v25.img"
RAW_PENDING="$WORK/.v25.img.partial"
AVB_WSL="$WORK/v25_avb.img"
AVB="$OUT/system_v25_avb.img"
SYSTEM=/system
EXT=/system/system_ext

die() { printf '%s\n' "$*" >&2; exit 1; }

echo "== Clean old /root/build/v23 to save ext4.vhdx space =="
rm -rf /root/build/v23

mkdir -p "$WORK"
exec 9>"$WORK/.build.lock"
flock -n 9 || die "A v25 build is already running."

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

echo "== [1/4] Shorten camera aux/privapp props under PROP_VALUE_MAX (91 bytes) =="
dump "$SYSTEM/build.prop" "$stage/system.build.prop"
dump "$EXT/etc/init/dsu-warsaw-props.rc" "$stage/dsu-warsaw-props.rc"

python3 - "$stage" <<'PY'
import re, sys
from pathlib import Path

stage = Path(sys.argv[1])

aux_val = b"android,com.android.camera,com.oplus.camera"  # 43 bytes (< 91!)
priv_val = b"com.android.camera,com.oplus.camera"         # 35 bytes (< 91!)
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

rc_lines = []
for line in (stage / "dsu-warsaw-props.rc").read_text().splitlines():
    if any(k in line for k in ("vendor.camera.aux.packagelist", "persist.vendor.camera.privapp.list", "persist.camera.privapp.list")):
        continue
    rc_lines.append(line)
rc_lines.extend([
    f"    setprop vendor.camera.aux.packagelist {aux_val.decode()}",
    f"    setprop persist.vendor.camera.privapp.list {priv_val.decode()}",
    f"    setprop persist.camera.privapp.list {priv_val.decode()}",
])
(stage / "dsu-warsaw-props.rc").write_text("\n".join(rc_lines) + "\n")
print("Updated dsu-warsaw-props.rc:")
print((stage / "dsu-warsaw-props.rc").read_text())
PY

echo "== [2/4] Copy v24.img -> v25.img and apply writes via debugfs =="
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

echo "== [4/4] Export signed v25 image to E: safely =="
rm -f "$OUT/system_v24_avb.img"
sync
echo 3 > /proc/sys/vm/drop_caches
dd if="$AVB_WSL" of="$AVB" bs=16M status=none
rm -f "$AVB_WSL"
ls -la "$AVB"
echo "V25_BUILD_OK"
