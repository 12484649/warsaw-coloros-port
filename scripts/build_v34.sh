#!/bin/bash
set -euo pipefail
export LC_ALL=C

REPO=/mnt/e/museeee/warsaw-coloros-port
OUT=/mnt/e/museeee/dsu
BIONIC=/root/build/bionic_libs
WORK=/root/build/v34
SRC=/root/build/v33/v33.img
IMG="$WORK/v34.img"
RAW_PENDING="$WORK/.v34.img.partial"
AVB_WSL="$WORK/v34_avb.img"
AVB="$OUT/system_v34_avb.img"
EXT=/system/system_ext

die() { printf '%s\n' "$*" >&2; exit 1; }

echo "== Clean old /root/build/v32 to save ext4.vhdx space =="
rm -rf /root/build/v32

mkdir -p "$WORK" "$BIONIC"
exec 9>"$WORK/.build.lock"
flock -n 9 || die "A v34 build is already running."

for f in "$SRC" "$REPO/native/xmchgshim.c" "$OUT/avbtool.py" "$OUT/testkey_rsa2048.pem"; do
    test -s "$f" || die "Missing input: $f"
done

stage=$(mktemp -d "$WORK/stage.XXXXXX")
cleanup() {
    rm -f -- "$RAW_PENDING" "$AVB_WSL"
    rm -rf -- "$stage"
}
trap cleanup EXIT

echo "== [1/4] Ensure bionic link stubs & compile warsaw xmchgshim =="
for lib in libc.so liblog.so libbinder_ndk.so; do
    if [ ! -s "$BIONIC/$lib" ]; then
        src_path="/system/lib64/$lib"
        [ "$lib" = "libc.so" ] && src_path="/system/lib64/bootstrap/libc.so"
        debugfs -R "dump $src_path $BIONIC/$lib" "$SRC" >/dev/null 2>&1 || die "dump $src_path failed"
    fi
done

aarch64-linux-gnu-gcc -O2 -Wall -Wextra -fPIE -pie -nostdlib \
    -Wl,--dynamic-linker=/system/bin/linker64 \
    -Wl,--allow-shlib-undefined \
    -Wl,-rpath-link="$BIONIC" \
    "$REPO/native/xmchgshim.c" \
    "$BIONIC/libc.so" "$BIONIC/liblog.so" "$BIONIC/libbinder_ndk.so" \
    -o "$stage/xmchgshim"

readelf -d "$stage/xmchgshim" | grep NEEDED
readelf -l "$stage/xmchgshim" | grep interpreter
ls -lh "$stage/xmchgshim"

echo "== [2/4] Copy v33.img -> v34.img & replace /system/system_ext/bin/xmchgshim =="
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

put_file "$EXT/bin/xmchgshim" "$stage/xmchgshim" 0100755 2000 "u:object_r:dsu_charger_exec:s0"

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

echo "== [4/4] Export signed v34 image to E: safely =="
rm -f "$OUT/system_v33_avb.img"
sync
echo 3 > /proc/sys/vm/drop_caches
dd if="$AVB_WSL" of="$AVB" bs=16M status=none
rm -f "$AVB_WSL"
ls -la "$AVB"
echo "V34_BUILD_OK"
