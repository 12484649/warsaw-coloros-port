#!/bin/bash
set -euo pipefail
export LC_ALL=C

OUT=/mnt/e/museeee/dsu
WORK=/root/build/v22
SRC=/root/build/v21/v21.img
IMG="$WORK/v22.img"
RAW_PENDING="$WORK/.v22.img.partial"
AVB="$OUT/system_v22_avb.img"
AVB_PENDING="$OUT/.system_v22_avb.img.partial"
SE="$OUT/pol"
SYSTEM=/system
EXT=/system/system_ext
PRODUCT=/system/product

PERF_BIN=/root/build/ref_odm/bin/hw/vendor-oplus-hardware-performance-V1-service
PANEL_BIN=/root/build/ref_odm/bin/hw/vendor.oplus.hardware.displaypanelfeature-service
PROJ_BIN=/root/build/ref_odm/bin/hw/vendor.oplus.hardware.stability.oplus_project-V1-service
PROJ_LIB=/root/build/ref_odm/lib64/vendor.oplus.hardware.stability.oplus_project-V1-ndk_platform.so
VBASE_LIB=/root/build/ref_vendor/lib64/libbase.so

die() { printf '%s\n' "$*" >&2; exit 1; }

echo "== Clean old /root/build/v20 to save ext4.vhdx space =="
rm -rf /root/build/v20

mkdir -p "$WORK"
exec 9>"$WORK/.build.lock"
flock -n 9 || die "A v22 build is already running."

for f in "$SRC" "$PERF_BIN" "$PANEL_BIN" "$PROJ_BIN" "$PROJ_LIB" "$VBASE_LIB" \
         "$OUT/avbtool.py" "$OUT/testkey_rsa2048.pem" \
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
dump() {
    debugfs -R "dump $1 $2" "$image" >/dev/null 2>&1 || die "dump failed: $1"
    test -s "$2" || die "empty dump: $1"
}

echo "== [1/6] Patch DT_NEEDED on performance & oplus_project binaries (0 missing symbols) =="
cp "$PERF_BIN" "$stage/vendor-oplus-hardware-performance-V1-service"
cp "$PROJ_BIN" "$stage/vendor.oplus.hardware.stability.oplus_project-V1-service"
python3 - "$stage/vendor-oplus-hardware-performance-V1-service" "$stage/vendor.oplus.hardware.stability.oplus_project-V1-service" <<'PY'
import sys
from pathlib import Path

def patch_needed(path, pairs):
    p = Path(path)
    data = p.read_bytes()
    for old, new in pairs:
        assert len(old) == len(new), (old, new)
        c = data.count(old)
        assert c >= 1, f"{old} not found in {p.name}"
        data = data.replace(old, new)
        print(f"{p.name}: replaced {c}x {old[:-1].decode()} -> {new[:-1].decode()}")
    p.write_bytes(data)

patch_needed(sys.argv[1], [
    (b"libprocessgroup.so\x00", b"libprocessgrp_d.so\x00"),
    (b"libbase.so\x00", b"libbasd.so\x00"),
])
patch_needed(sys.argv[2], [
    (b"libbase.so\x00", b"libbasd.so\x00"),
])
PY

echo "== [2/6] Disable broken OPLUS Spatializer & Deep Buffer in build.props =="
dump "$SYSTEM/build.prop" "$stage/system.build.prop"
dump "$PRODUCT/etc/build.prop" "$stage/product.build.prop"
dump "/my_product/build.prop" "$stage/my_product.build.prop"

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

set_prop(stage / "my_product.build.prop", b"ro.audio.spatializer_enabled", b"false")
set_prop(stage / "my_product.build.prop", b"ro.audio.spatializer_type", b"none")
set_prop(stage / "system.build.prop", b"audio.deep_buffer.media", b"false")
set_prop(stage / "product.build.prop", b"audio.deep_buffer.media", b"false")
PY

echo "== [3/6] Create init .rc & VINTF manifests for displaypanelfeature + oplus_project =="
cat >"$stage/dsu-displaypanelfeature.rc" <<'EOF'
service dsu_displaypanelfeature /system/system_ext/bin/vendor.oplus.hardware.displaypanelfeature-service
    class hal animation
    user system
    group system
    interface aidl vendor.oplus.hardware.displaypanelfeature.IDisplayPanelFeature/default
EOF

cat >"$stage/dsu_displaypanelfeature.xml" <<'EOF'
<manifest version="1.0" type="framework">
    <hal format="aidl">
        <name>vendor.oplus.hardware.displaypanelfeature</name>
        <version>1</version>
        <fqname>IDisplayPanelFeature/default</fqname>
    </hal>
</manifest>
EOF

cat >"$stage/dsu-oplus-project.rc" <<'EOF'
service dsu_oplus_project /system/system_ext/bin/vendor.oplus.hardware.stability.oplus_project-V1-service
    class hal
    user system
    group system
    interface aidl vendor.oplus.hardware.stability.oplus_project.IOplusProject/default
EOF

cat >"$stage/dsu_oplus_project.xml" <<'EOF'
<manifest version="1.0" type="framework">
    <hal format="aidl">
        <name>vendor.oplus.hardware.stability.oplus_project</name>
        <version>1</version>
        <fqname>IOplusProject/default</fqname>
    </hal>
</manifest>
EOF

echo "== [4/6] Update system_ext_service_contexts & system_ext_sepolicy.cil + secilc verify =="
CIL="$EXT/etc/selinux/system_ext_sepolicy.cil"
SVC_CTX="$EXT/etc/selinux/system_ext_service_contexts"
POLICY_ID="$EXT/etc/selinux/system_ext_sepolicy_and_mapping.sha256"

dump "$CIL" "$stage/system_ext_sepolicy.cil"
dump "$SVC_CTX" "$stage/system_ext_service_contexts"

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

python3 - "$stage/system_ext_service_contexts" "$stage/system_ext_sepolicy.cil" <<'PY'
import sys
from pathlib import Path

svc_p = Path(sys.argv[1])
cil_p = Path(sys.argv[2])

svc_txt = svc_p.read_text()
if not svc_txt.endswith("\n"):
    svc_txt += "\n"
for line in [
    "vendor.oplus.hardware.displaypanelfeature.IDisplayPanelFeature/default u:object_r:dsu_disppanel_service:s0",
    "vendor.oplus.hardware.stability.oplus_project.IOplusProject/default u:object_r:dsu_project_service:s0",
]:
    key = line.split()[0]
    if key not in svc_txt:
        svc_txt += line + "\n"
        print("Added service_context:", key)
svc_p.write_text(svc_txt)

cil_txt = cil_p.read_text()
marker = "; === DSU v22 disppanel + oplus_project + cryptoeng ==="
if marker not in cil_txt:
    block = f"""
{marker}
; 1. dsu_disppanel (vendor.oplus.hardware.displaypanelfeature-service)
(type dsu_disppanel)
(roletype object_r dsu_disppanel)
(type dsu_disppanel_exec)
(roletype object_r dsu_disppanel_exec)
(type dsu_disppanel_service)
(roletype object_r dsu_disppanel_service)
(typeattributeset domain (dsu_disppanel))
(typeattributeset coredomain (dsu_disppanel))
(typeattributeset file_type (dsu_disppanel_exec))
(typeattributeset system_file_type (dsu_disppanel_exec))
(typeattributeset exec_type (dsu_disppanel_exec))
(typeattributeset service_manager_type (dsu_disppanel_service))
(typetransition init dsu_disppanel_exec process dsu_disppanel)
(allow init dsu_disppanel_exec (file (read getattr map execute open)))
(allow init dsu_disppanel (process (transition rlimitinh siginh noatsecure)))
(allow dsu_disppanel dsu_disppanel_exec (file (entrypoint read getattr map execute open)))
(allow dsu_disppanel servicemanager (binder (call transfer)))
(allow servicemanager dsu_disppanel (binder (call transfer)))
(allow servicemanager dsu_disppanel (dir (search)))
(allow servicemanager dsu_disppanel (file (read open)))
(allow servicemanager dsu_disppanel (process (getattr)))
(allow dsu_disppanel dsu_disppanel_service (service_manager (add find)))
(allow system_server dsu_disppanel_service (service_manager (find)))
(allow system_server dsu_disppanel (binder (call transfer)))
(allow dsu_disppanel system_server (binder (call transfer)))
(allow surfaceflinger dsu_disppanel_service (service_manager (find)))
(allow surfaceflinger dsu_disppanel (binder (call transfer)))
(allow dsu_disppanel surfaceflinger (binder (call transfer)))
(allow system_app dsu_disppanel_service (service_manager (find)))
(allow system_app dsu_disppanel (binder (call transfer)))
(allow dsu_disppanel system_app (binder (call transfer)))
(allow platform_app dsu_disppanel_service (service_manager (find)))
(allow platform_app dsu_disppanel (binder (call transfer)))
(allow dsu_disppanel platform_app (binder (call transfer)))
(allow priv_app dsu_disppanel_service (service_manager (find)))
(allow priv_app dsu_disppanel (binder (call transfer)))
(allow dsu_disppanel priv_app (binder (call transfer)))
(allow untrusted_app_all dsu_disppanel_service (service_manager (find)))
(allow untrusted_app_all dsu_disppanel (binder (call transfer)))
(allow dsu_disppanel untrusted_app_all (binder (call transfer)))
(allow dsu_disppanel sysfs (dir (search open read getattr)))
(allow dsu_disppanel sysfs (file (open read write getattr)))

; 2. dsu_project (vendor.oplus.hardware.stability.oplus_project-V1-service)
(type dsu_project)
(roletype object_r dsu_project)
(type dsu_project_exec)
(roletype object_r dsu_project_exec)
(type dsu_project_service)
(roletype object_r dsu_project_service)
(typeattributeset domain (dsu_project))
(typeattributeset coredomain (dsu_project))
(typeattributeset file_type (dsu_project_exec))
(typeattributeset system_file_type (dsu_project_exec))
(typeattributeset exec_type (dsu_project_exec))
(typeattributeset service_manager_type (dsu_project_service))
(typetransition init dsu_project_exec process dsu_project)
(allow init dsu_project_exec (file (read getattr map execute open)))
(allow init dsu_project (process (transition rlimitinh siginh noatsecure)))
(allow dsu_project dsu_project_exec (file (entrypoint read getattr map execute open)))
(allow dsu_project servicemanager (binder (call transfer)))
(allow servicemanager dsu_project (binder (call transfer)))
(allow servicemanager dsu_project (dir (search)))
(allow servicemanager dsu_project (file (read open)))
(allow servicemanager dsu_project (process (getattr)))
(allow dsu_project dsu_project_service (service_manager (add find)))
(allow domain dsu_project_service (service_manager (find)))
(allow domain dsu_project (binder (call transfer)))
(allow dsu_project domain (binder (call transfer)))

; 3. dsu_cryptoeng 0-denial polish
(allow dsu_cryptoeng vendor_persist_data_file (dir (getattr open read search add_name remove_name write create)))
(allow dsu_cryptoeng vendor_persist_data_file (file (getattr open read write create unlink)))
"""
    cil_p.write_text(cil_txt + block)
    print("Appended v22 SELinux rules")
PY

grep -v '(policycap functionfs_seclabel)' "$stage/plat.cil" >"$stage/plat.secilc.cil"
policy[0]="$stage/plat.secilc.cil"
secilc -m -M true -G -N -c "${SEPOLICY_VERSION:-30}" -o "$stage/sepolicy" -f /dev/null "${policy[@]}"
echo "secilc COMPILE OK!"
cat "$stage/system_ext_sepolicy.cil" "$stage/ext_mapping.cil" | sha256sum | cut -d ' ' -f 1 >"$stage/system_ext_sepolicy_and_mapping.sha256"

echo "== [5/6] Copy v21.img -> v22.img and apply writes via debugfs =="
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

# 1. Audio props (disable broken OPLUS spatializer & deep_buffer)
put_file "$SYSTEM/build.prop" "$stage/system.build.prop" 0100600 0 "u:object_r:system_file:s0"
put_file "$PRODUCT/etc/build.prop" "$stage/product.build.prop" 0100600 0 "u:object_r:system_file:s0"
put_file "/my_product/build.prop" "$stage/my_product.build.prop" 0100644 0 "u:object_r:system_file:s0"

# 2. Shared vendor libbase.so copy (libbasd.so) + fixed performance binary
put_file "$EXT/lib64/libbasd.so" "$VBASE_LIB" 0100644 0 "u:object_r:system_lib_file:s0"
put_file "$EXT/bin/vendor-oplus-hardware-performance-V1-service" "$stage/vendor-oplus-hardware-performance-V1-service" 0100755 2000 "u:object_r:dsu_perf_exec:s0"

# 3. displaypanelfeature daemon (kills 5s InputReader wake/lock delay!)
put_file "$EXT/bin/vendor.oplus.hardware.displaypanelfeature-service" "$PANEL_BIN" 0100755 2000 "u:object_r:dsu_disppanel_exec:s0"
put_file "$EXT/etc/init/dsu-displaypanelfeature.rc" "$stage/dsu-displaypanelfeature.rc" 0100644 0 "u:object_r:system_file:s0"
put_file "$EXT/etc/vintf/manifest/dsu_displaypanelfeature.xml" "$stage/dsu_displaypanelfeature.xml" 0100644 0 "u:object_r:system_file:s0"

# 4. oplus_project daemon + lib
put_file "$EXT/bin/vendor.oplus.hardware.stability.oplus_project-V1-service" "$stage/vendor.oplus.hardware.stability.oplus_project-V1-service" 0100755 2000 "u:object_r:dsu_project_exec:s0"
put_file "$EXT/lib64/vendor.oplus.hardware.stability.oplus_project-V1-ndk_platform.so" "$PROJ_LIB" 0100644 0 "u:object_r:system_lib_file:s0"
put_file "$EXT/etc/init/dsu-oplus-project.rc" "$stage/dsu-oplus-project.rc" 0100644 0 "u:object_r:system_file:s0"
put_file "$EXT/etc/vintf/manifest/dsu_oplus_project.xml" "$stage/dsu_oplus_project.xml" 0100644 0 "u:object_r:system_file:s0"

# 5. SELinux
put_file "$SVC_CTX" "$stage/system_ext_service_contexts" 0100644 0 "u:object_r:service_contexts_file:s0"
put_file "$CIL" "$stage/system_ext_sepolicy.cil" 0100644 0 "u:object_r:system_file:s0"
put_file "$POLICY_ID" "$stage/system_ext_sepolicy_and_mapping.sha256" 0100644 0 "u:object_r:system_file:s0"

debugfs -w -f "$cmds" "$RAW_PENDING" >"$stage/debugfs.log" 2>&1 || { cat "$stage/debugfs.log" >&2; die "debugfs failed"; }
e2fsck -fy "$RAW_PENDING" || test $? -eq 1
e2fsck -fn "$RAW_PENDING"
mv -f "$RAW_PENDING" "$IMG"

echo "== [6/6] Copy to E: and sign AVB =="
rm -f "$OUT/system_v21_avb.img"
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
echo "V22_BUILD_OK"
