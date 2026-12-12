#!/bin/bash
set -euo pipefail
export LC_ALL=C

OUT=/mnt/e/museeee/dsu
WORK=/root/build/v20
SRC=/root/build/v19/v19.img
IMG="$WORK/v20.img"
RAW_PENDING="$WORK/.v20.img.partial"
AVB="$OUT/system_v20_avb.img"
AVB_PENDING="$OUT/.system_v20_avb.img.partial"
SE="$OUT/pol"
SYSTEM=/system
EXT=/system/system_ext
PRODUCT=/system/product

PERF_BIN=/root/build/ref_odm/bin/hw/vendor-oplus-hardware-performance-V1-service
PERF_LIB=/root/build/ref_odm/lib64/vendor.oplus.hardware.performance-V1-ndk_platform.so
VIB_BIN=/root/build/ref_odm/bin/hw/vendor.oplus.hardware.vibrator-service

die() { printf '%s\n' "$*" >&2; exit 1; }

for tool in debugfs e2fsck secilc python3 openssl flock; do
    command -v "$tool" >/dev/null || die "Required tool unavailable: $tool"
done

echo "== Clean old /root/build/v18 to save ext4.vhdx space =="
rm -rf /root/build/v18

mkdir -p "$WORK"
exec 9>"$WORK/.build.lock"
flock -n 9 || die "A v20 build is already running."

for f in "$SRC" "$PERF_BIN" "$PERF_LIB" "$VIB_BIN" "$OUT/avbtool.py" "$OUT/testkey_rsa2048.pem" \
         "$SE/vendor_selinux/plat_sepolicy_vers.txt" "$SE/vendor_selinux/plat_pub_versioned.cil" \
         "$SE/vendor_selinux/vendor_sepolicy.cil" "$SE/odm_selinux/odm_sepolicy.cil"; do
    test -s "$f" || die "Missing input: $f"
done

stage=$(mktemp -d "$WORK/stage.XXXXXX")
cleanup() {
    rm -f -- "$RAW_PENDING" "$AVB_PENDING"
    rm -rf -- "$stage"
}
trap cleanup EXIT

image="$SRC"
lookup() {
    info=$(debugfs -R "stat $1" "$image" 2>&1) || die "Cannot inspect $1: $info"
    if [[ $info == *'Inode:'* ]]; then return 0
    elif [[ $info == *'File not found by ext2_lookup'* ]]; then return 1
    else die "Cannot inspect $1: $info"; fi
}
dump() {
    local path=$1 dst=$2
    lookup "$path" && [[ $info == *'Type: regular'* ]] || die "Missing regular file: $path"
    debugfs -R "dump $path $dst" "$image" >/dev/null 2>&1 || die "dump failed: $path"
    test -s "$dst" || die "empty dump: $path"
}

echo "== [1/6] Dump & patch libaudiopolicyenginedefault.so (8-byte Volume Curves fix) =="
APE_PATH="$SYSTEM/lib64/libaudiopolicyenginedefault.so"
dump "$APE_PATH" "$stage/libaudiopolicyenginedefault.so"
python3 - "$stage/libaudiopolicyenginedefault.so" <<'PY'
import sys
from pathlib import Path
p = Path(sys.argv[1])
data = bytearray(p.read_bytes())
orig = bytes.fromhex("3F2303D5FF0301D1")
repl = bytes.fromhex("E10DF91081010014")
off = 0x196CC
assert data[off:off+8] == orig, f"Unexpected bytes at 0x196CC: {data[off:off+8].hex()}"
assert data[0xB888:0xB888+24] == b"\x00" * 24, "Expected 24 zero bytes at 0xB888"
data[off:off+8] = repl
p.write_bytes(data)
print("Patched libaudiopolicyenginedefault.so @ 0x196CC OK")
PY

echo "== [2/6] Prepare init .rc & VINTF manifests for IPerformance and OPLUS Vibrator =="
cat >"$stage/dsu-performance.rc" <<'EOF'
service dsu_performance /system/system_ext/bin/vendor-oplus-hardware-performance-V1-service
    class hal
    capabilities SYS_PTRACE
    user root
    group system readproc
    interface aidl vendor.oplus.hardware.performance.IPerformance/default
EOF

cat >"$stage/dsu_performance.xml" <<'EOF'
<manifest version="1.0" type="framework">
    <hal format="aidl">
        <name>vendor.oplus.hardware.performance</name>
        <version>1</version>
        <fqname>IPerformance/default</fqname>
    </hal>
</manifest>
EOF

cat >"$stage/dsu-vibrator.rc" <<'EOF'
service dsu_vibrator /system/system_ext/bin/vendor.oplus.hardware.vibrator-service
    class late_start
    user system
    group system input audio
    setenv COLOROS_VIBRATOR_ENABLE_OPLUS_EXTENSION 1
EOF

echo "== [3/6] Update system_ext_service_contexts & system_ext_sepolicy.cil =="
CIL="$EXT/etc/selinux/system_ext_sepolicy.cil"
SVC_CTX="$EXT/etc/selinux/system_ext_service_contexts"
POLICY_ID="$EXT/etc/selinux/system_ext_sepolicy_and_mapping.sha256"

dump "$CIL" "$stage/system_ext_sepolicy.cil"
dump "$SVC_CTX" "$stage/system_ext_service_contexts"

version=$(tr -d '\r\n' <"$SE/vendor_selinux/plat_sepolicy_vers.txt")
policy=()
add_cil() {
    dump "$1" "$stage/$2"
    policy+=("$stage/$2")
}
add_cil "$SYSTEM/etc/selinux/plat_sepolicy.cil" plat.cil
add_cil "$SYSTEM/etc/selinux/mapping/$version.cil" plat_mapping.cil
add_cil "$SYSTEM/etc/selinux/mapping/$version.compat.cil" plat_compat.cil
policy+=("$stage/system_ext_sepolicy.cil")
add_cil "$EXT/etc/selinux/mapping/$version.cil" ext_mapping.cil
add_cil "$EXT/etc/selinux/mapping/$version.compat.cil" ext_compat.cil
add_cil "$PRODUCT/etc/selinux/product_sepolicy.cil" product.cil
add_cil "$PRODUCT/etc/selinux/mapping/$version.cil" product_mapping.cil
policy+=("$SE/vendor_selinux/plat_pub_versioned.cil" "$SE/vendor_selinux/vendor_sepolicy.cil" "$SE/odm_selinux/odm_sepolicy.cil")

python3 - "$stage/system_ext_service_contexts" "$stage/system_ext_sepolicy.cil" <<'PY'
import sys
from pathlib import Path

svc_p = Path(sys.argv[1])
cil_p = Path(sys.argv[2])

svc_txt = svc_p.read_text()
perf_entry = "vendor.oplus.hardware.performance.IPerformance/default u:object_r:dsu_perf_service:s0"
if "vendor.oplus.hardware.performance.IPerformance/default" not in svc_txt:
    if not svc_txt.endswith("\n"):
        svc_txt += "\n"
    svc_txt += perf_entry + "\n"
    svc_p.write_text(svc_txt)
    print("Added IPerformance/default to system_ext_service_contexts")

cil_txt = cil_p.read_text()
marker = "; === DSU v20 performance + vibrator + cryptoeng ==="
if marker not in cil_txt:
    block = f"""
{marker}
; 1. dsu_perf (vendor-oplus-hardware-performance-V1-service)
(type dsu_perf)
(roletype object_r dsu_perf)
(type dsu_perf_exec)
(roletype object_r dsu_perf_exec)
(type dsu_perf_service)
(roletype object_r dsu_perf_service)
(typeattributeset domain (dsu_perf))
(typeattributeset coredomain (dsu_perf))
(typeattributeset file_type (dsu_perf_exec))
(typeattributeset system_file_type (dsu_perf_exec))
(typeattributeset exec_type (dsu_perf_exec))
(typeattributeset service_manager_type (dsu_perf_service))
(typetransition init dsu_perf_exec process dsu_perf)
(allow init dsu_perf_exec (file (read getattr map execute open)))
(allow init dsu_perf (process (transition rlimitinh siginh noatsecure)))
(allow dsu_perf dsu_perf_exec (file (entrypoint read getattr map execute open)))
(allow dsu_perf self (capability (sys_ptrace sys_nice dac_override)))
(allow dsu_perf self (process (setsched getsched)))
(allow dsu_perf servicemanager (binder (call transfer)))
(allow servicemanager dsu_perf (binder (call transfer)))
(allow servicemanager dsu_perf (dir (search)))
(allow servicemanager dsu_perf (file (read open)))
(allow servicemanager dsu_perf (process (getattr)))
(allow dsu_perf dsu_perf_service (service_manager (add find)))
(allow audioserver dsu_perf_service (service_manager (find)))
(allow audioserver dsu_perf (binder (call transfer)))
(allow dsu_perf audioserver (binder (call transfer)))
(allow dsu_perf audioserver (dir (search open read getattr)))
(allow dsu_perf audioserver (file (open read getattr)))
(allow dsu_perf audioserver (process (setsched getsched getattr)))
(allow system_server dsu_perf_service (service_manager (find)))
(allow system_server dsu_perf (binder (call transfer)))
(allow dsu_perf system_server (binder (call transfer)))
(allow dsu_perf system_server (dir (search open read getattr)))
(allow dsu_perf system_server (file (open read getattr)))
(allow dsu_perf system_server (process (setsched getsched getattr)))
(allow mediaserver dsu_perf_service (service_manager (find)))
(allow mediaserver dsu_perf (binder (call transfer)))
(allow dsu_perf mediaserver (binder (call transfer)))
(allow surfaceflinger dsu_perf_service (service_manager (find)))
(allow surfaceflinger dsu_perf (binder (call transfer)))
(allow dsu_perf surfaceflinger (binder (call transfer)))
(allow platform_app dsu_perf_service (service_manager (find)))
(allow platform_app dsu_perf (binder (call transfer)))
(allow dsu_perf platform_app (binder (call transfer)))
(allow priv_app dsu_perf_service (service_manager (find)))
(allow priv_app dsu_perf (binder (call transfer)))
(allow dsu_perf priv_app (binder (call transfer)))
(allow system_app dsu_perf_service (service_manager (find)))
(allow system_app dsu_perf (binder (call transfer)))
(allow dsu_perf system_app (binder (call transfer)))
(allow untrusted_app_all dsu_perf_service (service_manager (find)))
(allow untrusted_app_all dsu_perf (binder (call transfer)))
(allow dsu_perf untrusted_app_all (binder (call transfer)))
(allow dsu_perf domain (dir (search open read getattr)))
(allow dsu_perf domain (file (open read getattr)))
(allow dsu_perf domain (process (setsched getsched getattr)))

; 2. dsu_vibrator (ColorOSVibBridge -> Xiaomi IVibrator/vibratorfeature)
(type dsu_vibrator)
(roletype object_r dsu_vibrator)
(type dsu_vibrator_exec)
(roletype object_r dsu_vibrator_exec)
(typeattributeset domain (dsu_vibrator))
(typeattributeset coredomain (dsu_vibrator))
(typeattributeset file_type (dsu_vibrator_exec))
(typeattributeset system_file_type (dsu_vibrator_exec))
(typeattributeset exec_type (dsu_vibrator_exec))
(typetransition init dsu_vibrator_exec process dsu_vibrator)
(allow init dsu_vibrator_exec (file (read getattr map execute open)))
(allow init dsu_vibrator (process (transition rlimitinh siginh noatsecure)))
(allow dsu_vibrator dsu_vibrator_exec (file (entrypoint read getattr map execute open)))
(allow dsu_vibrator servicemanager (binder (call transfer)))
(allow servicemanager dsu_vibrator (binder (call transfer)))
(allow servicemanager dsu_vibrator (dir (search)))
(allow servicemanager dsu_vibrator (file (read open)))
(allow servicemanager dsu_vibrator (process (getattr)))
(allow dsu_vibrator hal_vibrator_service (service_manager (add find)))
(allow dsu_vibrator hal_vibrator_default (binder (call transfer)))
(allow hal_vibrator_default dsu_vibrator (binder (call transfer)))
(allow system_server dsu_vibrator (binder (call transfer)))
(allow dsu_vibrator system_server (binder (call transfer)))
(allow system_app dsu_vibrator (binder (call transfer)))
(allow dsu_vibrator system_app (binder (call transfer)))
(allow platform_app dsu_vibrator (binder (call transfer)))
(allow dsu_vibrator platform_app (binder (call transfer)))
(allow priv_app dsu_vibrator (binder (call transfer)))
(allow dsu_vibrator priv_app (binder (call transfer)))
(allow untrusted_app_all dsu_vibrator (binder (call transfer)))
(allow dsu_vibrator untrusted_app_all (binder (call transfer)))
(allow dsu_vibrator vendor_configs_file (dir (search open read getattr)))
(allow dsu_vibrator vendor_configs_file (file (open read getattr map)))
(allow dsu_vibrator vendor_file (dir (search open read getattr)))
(allow dsu_vibrator vendor_file (file (open read getattr map execute)))
(allow dsu_vibrator sysfs (dir (search open read getattr)))
(allow dsu_vibrator sysfs (file (open read write getattr)))

; 3. dsu_cryptoeng remaining denials from v19
(allow dsu_cryptoeng vendor_deviceid_prop (file (getattr map open read)))
(allow dsu_cryptoeng vendor_default_prop (file (getattr map open read)))
(allow dsu_cryptoeng vendor_persist_data_file (dir (add_name remove_name write)))
"""
    cil_p.write_text(cil_txt + block)
    print("Appended v20 SELinux rules to system_ext_sepolicy.cil")
PY

echo "== [4/6] Compile combined SELinux policy with secilc =="
grep -v '(policycap functionfs_seclabel)' "$stage/plat.cil" >"$stage/plat.secilc.cil"
policy[0]="$stage/plat.secilc.cil"
secilc -m -M true -G -N -c "${SEPOLICY_VERSION:-30}" -o "$stage/sepolicy" -f /dev/null "${policy[@]}"
echo "secilc COMPILE OK!"

cat "$stage/system_ext_sepolicy.cil" "$stage/ext_mapping.cil" | sha256sum | cut -d ' ' -f 1 >"$stage/system_ext_sepolicy_and_mapping.sha256"

echo "== [5/6] Copy v19.img -> v20.img and apply all writes via debugfs =="
cp --sparse=always "$SRC" "$RAW_PENDING"

cmds="$stage/apply.debugfs"
: >"$cmds"

add_replace() {
    local dst=$1 src=$2 mode=$3 gid=$4 ctx=$5
    printf 'rm %s\n' "$dst" >>"$cmds"
    printf 'write %s %s\n' "$src" "$dst" >>"$cmds"
    printf 'sif %s mode %s\n' "$dst" "$mode" >>"$cmds"
    printf 'sif %s uid 0\n' "$dst" >>"$cmds"
    printf 'sif %s gid %s\n' "$dst" "$gid" >>"$cmds"
    printf 'ea_set %s security.selinux "%s\\000"\n' "$dst" "$ctx" >>"$cmds"
}

add_new() {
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

# 1. Patched libaudiopolicyenginedefault.so
add_replace "$APE_PATH" "$stage/libaudiopolicyenginedefault.so" 0100644 0 "u:object_r:system_lib_file:s0"

# 2. IPerformance daemon + lib + rc + vintf
add_new "$EXT/bin/vendor-oplus-hardware-performance-V1-service" "$PERF_BIN" 0100755 2000 "u:object_r:dsu_perf_exec:s0"
add_new "$EXT/lib64/vendor.oplus.hardware.performance-V1-ndk_platform.so" "$PERF_LIB" 0100644 0 "u:object_r:system_lib_file:s0"
add_new "$EXT/etc/init/dsu-performance.rc" "$stage/dsu-performance.rc" 0100644 0 "u:object_r:system_file:s0"
add_new "$EXT/etc/vintf/manifest/dsu_performance.xml" "$stage/dsu_performance.xml" 0100644 0 "u:object_r:system_file:s0"

# 3. OPLUS Vibrator bridge daemon + rc
add_new "$EXT/bin/vendor.oplus.hardware.vibrator-service" "$VIB_BIN" 0100755 2000 "u:object_r:dsu_vibrator_exec:s0"
add_new "$EXT/etc/init/dsu-vibrator.rc" "$stage/dsu-vibrator.rc" 0100644 0 "u:object_r:system_file:s0"

# 4. SELinux policy & contexts
add_replace "$SVC_CTX" "$stage/system_ext_service_contexts" 0100644 0 "u:object_r:service_contexts_file:s0"
add_replace "$CIL" "$stage/system_ext_sepolicy.cil" 0100644 0 "u:object_r:system_file:s0"
add_replace "$POLICY_ID" "$stage/system_ext_sepolicy_and_mapping.sha256" 0100644 0 "u:object_r:system_file:s0"

debugfs -w -f "$cmds" "$RAW_PENDING" >"$stage/debugfs.log" 2>&1 || { cat "$stage/debugfs.log" >&2; die "debugfs failed"; }
e2fsck -fy "$RAW_PENDING" || test $? -eq 1
e2fsck -fn "$RAW_PENDING"

mv -f "$RAW_PENDING" "$IMG"

echo "== [6/6] Copy to E: and sign AVB =="
rm -f "$OUT/system_v18_avb.img" "$OUT/system_v19_avb.img"
cp "$IMG" "$AVB_PENDING"
python3 "$OUT/avbtool.py" add_hashtree_footer \
    --image "$AVB_PENDING" \
    --partition_name system \
    --partition_size 15214227456 \
    --hash_algorithm sha256 \
    --algorithm SHA256_RSA2048 \
    --key "$OUT/testkey_rsa2048.pem" \
    --do_not_generate_fec
python3 "$OUT/avbtool.py" info_image --image "$AVB_PENDING"
mv -f "$AVB_PENDING" "$AVB"
md5sum "$AVB"
echo "V20_BUILD_OK"
