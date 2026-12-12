#!/bin/bash
set -euo pipefail
export LC_ALL=C

REPO=/mnt/e/museeee/warsaw-coloros-port
OUT=/mnt/e/museeee/dsu
WORK=/root/build/v29
SRC=/root/build/v27/v27.img
IMG="$WORK/v29.img"
RAW_PENDING="$WORK/.v29.img.partial"
AVB_WSL="$WORK/v29_avb.img"
AVB="$OUT/system_v29_avb.img"
SE="$OUT/pol"
CAMOPT="$OUT/warsaw_miuicamera/camopt"
SYSTEM=/system
EXT=/system/system_ext
PRODUCT=/system/product

die() { printf '%s\n' "$*" >&2; exit 1; }

echo "== Clean old /root/build/v28 to save ext4.vhdx space =="
rm -rf /root/build/v28

mkdir -p "$WORK"
exec 9>"$WORK/.build.lock"
flock -n 9 || die "A v29 build is already running."

for f in "$SRC" "$REPO/scripts/patch_services_fp.py" "$REPO/scripts/verify_services_fp.py" \
         "$REPO/scripts/patch_oplus_services_fp.py" \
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

repack_jar() {
    local orig_jar=$1 patched_dex=$2 out_jar=$3
    python3 - "$orig_jar" "$patched_dex" "$out_jar" <<'PY'
import sys, zipfile
orig_jar, patched_dex, out_jar = sys.argv[1:4]
new_bytes = open(patched_dex, "rb").read()
with zipfile.ZipFile(orig_jar, "r") as zin, zipfile.ZipFile(out_jar, "w") as zout:
    for info in zin.infolist():
        data = new_bytes if info.filename == "classes.dex" else zin.read(info.filename)
        zi = zipfile.ZipInfo(info.filename, date_time=info.date_time)
        zi.compress_type = info.compress_type
        zi.external_attr = info.external_attr
        zout.writestr(zi, data)
print(f"Repacked {out_jar} OK")
PY
}

echo "== [1/5] Patch services.jar + oplus-services.jar for ultrasonic fingerprint enrollment =="
dump "$SYSTEM/framework/services.jar" "$stage/services.orig.jar"
python3 - "$stage/services.orig.jar" "$stage/services.classes.orig.dex" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "r") as z:
    open(sys.argv[2], "wb").write(z.read("classes.dex"))
PY
python3 "$REPO/scripts/patch_services_fp.py" "$stage/services.classes.orig.dex" "$stage/services.classes.patched.dex"
python3 "$REPO/scripts/verify_services_fp.py" "$stage/services.classes.orig.dex" "$stage/services.classes.patched.dex"
repack_jar "$stage/services.orig.jar" "$stage/services.classes.patched.dex" "$stage/services.patched.jar"

dump "$SYSTEM/framework/oplus-services.jar" "$stage/oplus-services.orig.jar"
python3 - "$stage/oplus-services.orig.jar" "$stage/oplus.classes.orig.dex" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "r") as z:
    open(sys.argv[2], "wb").write(z.read("classes.dex"))
PY
python3 "$REPO/scripts/patch_oplus_services_fp.py" "$stage/oplus.classes.orig.dex" "$stage/oplus.classes.patched.dex"
repack_jar "$stage/oplus-services.orig.jar" "$stage/oplus.classes.patched.dex" "$stage/oplus-services.patched.jar"

echo "== [2/5] Polish SELinux (dsu_cryptoeng rename) & verify secilc =="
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

if ! grep -q "; === DSU v29 ===" "$stage/system_ext_sepolicy.cil"; then
    cat >> "$stage/system_ext_sepolicy.cil" <<'EOF'

; === DSU v29 ===
(allow dsu_cryptoeng vendor_persist_data_file (file (rename)))
EOF
fi

grep -v '(policycap functionfs_seclabel)' "$stage/plat.cil" >"$stage/plat.secilc.cil"
policy[0]="$stage/plat.secilc.cil"
secilc -m -M true -G -N -c "${SEPOLICY_VERSION:-30}" -o "$stage/sepolicy" -f /dev/null "${policy[@]}"
echo "secilc COMPILE OK!"
cat "$stage/system_ext_sepolicy.cil" "$stage/ext_mapping.cil" | sha256sum | cut -d ' ' -f 1 >"$stage/system_ext_sepolicy_and_mapping.sha256"

echo "== [3/5] Copy v27.img -> v29.img, apply patched jars + clean postproc libs (no broken cameraopt) =="
cp --sparse=always "$SRC" "$RAW_PENDING"
cmds="$stage/apply.debugfs"
: >"$cmds"

rm_if_exists() {
    local p=$1
    if debugfs -R "stat $p" "$RAW_PENDING" 2>&1 | grep -q 'Inode:'; then
        printf 'rm %s\n' "$p" >>"$cmds"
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

# 1. Patched services.jar & oplus-services.jar + remove all stale oat/fsv_meta
put_file "$SYSTEM/framework/services.jar" "$stage/services.patched.jar" 0100644 0 "u:object_r:system_file:s0"
put_file "$SYSTEM/framework/oplus-services.jar" "$stage/oplus-services.patched.jar" 0100644 0 "u:object_r:system_file:s0"
for base in services oplus-services; do
    for stale in \
        "$SYSTEM/framework/${base}.jar.fsv_meta" \
        "$SYSTEM/framework/${base}.jar.prof" \
        "$SYSTEM/framework/${base}.jar.prof.fsv_meta" \
        "$SYSTEM/framework/oat/arm64/${base}.art" \
        "$SYSTEM/framework/oat/arm64/${base}.art.fsv_meta" \
        "$SYSTEM/framework/oat/arm64/${base}.odex" \
        "$SYSTEM/framework/oat/arm64/${base}.odex.fsv_meta" \
        "$SYSTEM/framework/oat/arm64/${base}.vdex" \
        "$SYSTEM/framework/oat/arm64/${base}.vdex.fsv_meta"; do
        rm_if_exists "$stale"
    done
done

# 2. Safe MiuiCamera postproc/companion libs only (NO broken dada miui-cameraopt.jar/libcameraopt_jni.so)
for rel in \
    "framework/miui-camera-engine.jar" \
    "framework/com.xiaomi.hardware.camera.companion-V1.jar" \
    "etc/permissions/com.xiaomi.hardware.camera.companion.xml"; do
    test -s "$CAMOPT/$rel" || die "Missing postproc file: $CAMOPT/$rel"
    put_file "$EXT/$rel" "$CAMOPT/$rel" 0100644 0 "u:object_r:system_file:s0"
done

for rel in \
    "lib64/libcameramind.so" \
    "lib64/libmicampostproc_client.so" \
    "lib64/libcamera_collect_shim.so" \
    "lib64/libcamera_bridge_fmt.so"; do
    test -s "$CAMOPT/$rel" || die "Missing postproc lib: $CAMOPT/$rel"
    put_file "$EXT/$rel" "$CAMOPT/$rel" 0100644 0 "u:object_r:system_lib_file:s0"
done

# 3. SELinux
put_file "$CIL" "$stage/system_ext_sepolicy.cil" 0100644 0 "u:object_r:system_file:s0"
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

echo "== [5/5] Export signed v29 image to E: safely =="
rm -f "$OUT/system_v28_avb.img"
sync
echo 3 > /proc/sys/vm/drop_caches
dd if="$AVB_WSL" of="$AVB" bs=16M status=none
rm -f "$AVB_WSL"
ls -la "$AVB"
echo "V29_BUILD_OK"
