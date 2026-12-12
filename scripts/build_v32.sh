#!/bin/bash
set -euo pipefail
export LC_ALL=C

REPO=/mnt/e/museeee/warsaw-coloros-port
OUT=/mnt/e/museeee/dsu
ACE7P="$OUT/ace7p_fan"
WORK=/root/build/v32
SRC=/root/build/v31/v31.img
IMG="$WORK/v32.img"
RAW_PENDING="$WORK/.v32.img.partial"
AVB_WSL="$WORK/v32_avb.img"
AVB="$OUT/system_v32_avb.img"
SE="$OUT/pol"
SYSTEM=/system
EXT=/system/system_ext
PRODUCT=/system/product
MYPROD=/my_product

die() { printf '%s\n' "$*" >&2; exit 1; }

echo "== Clean old /root/build/v30 to save ext4.vhdx space =="
rm -rf /root/build/v30

mkdir -p "$WORK"
exec 9>"$WORK/.build.lock"
flock -n 9 || die "A v32 build is already running."

for f in "$SRC" "$REPO/native/warsaw_fan_misc_bridge.c" \
         "$ACE7P/DeviceSettings.apk" "$ACE7P/fan_configs_v2.xml" \
         "$ACE7P/com.oplus.oplus-feature.xml" "$ACE7P/config_product_com.android.providers.settings.xml" \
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

echo "== [1/5] Compile static aarch64 warsaw_fan_misc_bridge & prepare VINTF/init =="
aarch64-linux-gnu-gcc -O2 -Wall -Wextra -static "$REPO/native/warsaw_fan_misc_bridge.c" -o "$stage/warsaw_fan_misc_bridge"
file "$stage/warsaw_fan_misc_bridge"

cat > "$stage/warsaw_fan_misc_bridge.rc" <<'EOF'
service warsaw_fan_misc_bridge /system_ext/bin/warsaw_fan_misc_bridge
    class late_start
    user system
    group system
    seclabel u:r:dsu_fan_bridge:s0
    interface aidl vendor.oplus.hardware.misc.IOplusMisc/default
EOF

cat > "$stage/manifest_misc_aidl.xml" <<'EOF'
<manifest version="1.0" type="framework">
    <hal format="aidl">
        <name>vendor.oplus.hardware.misc</name>
        <version>1</version>
        <fqname>IOplusMisc/default</fqname>
    </hal>
</manifest>
EOF

echo "== [2/5] Merge Ace 7 Pro fan features & cooling_fan_* settings into /my_product =="
FEAT_PATH="$MYPROD/etc/extension/com.oplus.oplus-feature.xml"
CFG_PATH="$MYPROD/etc/extension/config_product_com.android.providers.settings.xml"
dump "$FEAT_PATH" "$stage/feat.orig.xml"
dump "$CFG_PATH" "$stage/cfg.orig.xml"

python3 - "$stage/feat.orig.xml" "$stage/feat.new.xml" <<'PY'
import sys
src, dst = sys.argv[1], sys.argv[2]
txt = open(src, "r", encoding="utf-8").read()
features = [
    "oplus.misc.fan.support",
    "oplus.misc.fan.fanservice_v2.support",
    "oplus.misc.fan.extra_v2.support",
    "oplus.misc.fan.extra_v3.support",
]
add_lines = []
for f in features:
    if f not in txt:
        add_lines.append(f'    <oplus-feature name="{f}"/>')
if add_lines:
    idx = txt.rfind("</oplus-config>")
    if idx < 0:
        raise SystemExit("Missing </oplus-config> in com.oplus.oplus-feature.xml")
    txt = txt[:idx] + "\n    <!-- Warsaw Ace7P native cooling fan -->\n" + "\n".join(add_lines) + "\n" + txt[idx:]
open(dst, "w", encoding="utf-8", newline="\n").write(txt)
print(f"Merged {len(add_lines)} fan oplus-features OK")
PY

python3 - "$stage/cfg.orig.xml" "$stage/cfg.new.xml" <<'PY'
import sys
src, dst = sys.argv[1], sys.argv[2]
txt = open(src, "r", encoding="utf-8").read()
items = [
    ('cooling_fan_main_switch', '0', 'system'),
    ('cooling_fan_mode_v3', '0', 'system'),
    ('cooling_fan_mode_auto_control_switch', '1', 'system'),
    ('cooling_fan_customize_level', '0', 'system'),
    ('cooling_fan_audio_effect_mode', '11', 'system'),
    ('cooling_fan_game_switch', '1', 'system'),
    ('cooling_fan_charge_switch', '0', 'system'),
    ('cooling_fan_mic_mutual', '0', 'system'),
]
add_lines = []
for name, val, cat in items:
    if f'name="{name}"' not in txt:
        add_lines.append(f'    <settings_item name="{name}" value="{val}" category="{cat}"/>')
if add_lines:
    idx = txt.rfind("</settings_provider_config>")
    if idx < 0:
        raise SystemExit("Missing </settings_provider_config>")
    txt = txt[:idx] + "\n    <!-- Warsaw Ace7P native cooling fan defaults -->\n" + "\n".join(add_lines) + "\n" + txt[idx:]
open(dst, "w", encoding="utf-8", newline="\n").write(txt)
print(f"Merged {len(add_lines)} cooling_fan_* settings defaults OK")
PY

echo "== [3/5] Update SELinux (dsu_fan_bridge + dsu_misc_service) & verify secilc =="
CIL="$EXT/etc/selinux/system_ext_sepolicy.cil"
FC="$EXT/etc/selinux/system_ext_file_contexts"
SC="$EXT/etc/selinux/system_ext_service_contexts"
POLICY_ID="$EXT/etc/selinux/system_ext_sepolicy_and_mapping.sha256"
dump "$CIL" "$stage/system_ext_sepolicy.cil"
dump "$FC" "$stage/system_ext_file_contexts"
dump "$SC" "$stage/system_ext_service_contexts"

if ! grep -q "/system_ext/bin/warsaw_fan_misc_bridge" "$stage/system_ext_file_contexts"; then
    cat >> "$stage/system_ext_file_contexts" <<'EOF'
/(system_ext|system/system_ext)/bin/warsaw_fan_misc_bridge u:object_r:dsu_fan_bridge_exec:s0
EOF
fi

if ! grep -q "vendor.oplus.hardware.misc.IOplusMisc/default" "$stage/system_ext_service_contexts"; then
    cat >> "$stage/system_ext_service_contexts" <<'EOF'
vendor.oplus.hardware.misc.IOplusMisc/default u:object_r:dsu_misc_service:s0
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

if ! grep -q "; === DSU v32 ===" "$stage/system_ext_sepolicy.cil"; then
    cat >> "$stage/system_ext_sepolicy.cil" <<'EOF'

; === DSU v32 ===
(type dsu_fan_bridge)
(roletype object_r dsu_fan_bridge)
(type dsu_fan_bridge_exec)
(roletype object_r dsu_fan_bridge_exec)
(type dsu_misc_service)
(roletype object_r dsu_misc_service)
(typeattributeset domain (dsu_fan_bridge))
(typeattributeset coredomain (dsu_fan_bridge))
(typeattributeset mlstrustedsubject (dsu_fan_bridge))
(typeattributeset file_type (dsu_fan_bridge_exec))
(typeattributeset exec_type (dsu_fan_bridge_exec))
(typeattributeset system_file_type (dsu_fan_bridge_exec))
(typeattributeset service_manager_type (dsu_misc_service))
(typeattributeset protected_service (dsu_misc_service))
(allow init dsu_fan_bridge_exec (file (getattr open read execute map)))
(allow init dsu_fan_bridge (process (transition rlimitinh siginh)))
(dontaudit init dsu_fan_bridge (process (noatsecure)))
(allow dsu_fan_bridge dsu_fan_bridge_exec (file (getattr open read execute map entrypoint)))
(typetransition init dsu_fan_bridge_exec process dsu_fan_bridge)
(allow dsu_fan_bridge kmsg_device (chr_file (write open getattr)))
(allow dsu_fan_bridge binder_device (chr_file (ioctl read write open map getattr)))
(allow dsu_fan_bridge servicemanager (binder (call transfer)))
(allow servicemanager dsu_fan_bridge (binder (call transfer)))
(allow servicemanager dsu_fan_bridge (dir (getattr search)))
(allow servicemanager dsu_fan_bridge (file (getattr open read)))
(allow servicemanager dsu_fan_bridge (process (getattr)))
(allow dsu_fan_bridge dsu_misc_service (service_manager (add find)))
(allow dsu_fan_bridge socket_device (dir (search getattr)))
(allow dsu_fan_bridge dsu_fan_socket (sock_file (write getattr)))
(allow dsu_fan_bridge dsu_fand (unix_stream_socket (connectto)))
(allow untrusted_app_all socket_device (dir (search getattr)))
(allow system_server dsu_misc_service (service_manager (find)))
(allow system_server dsu_fan_bridge (binder (call transfer)))
(allow dsu_fan_bridge system_server (binder (transfer)))
(allow system_app dsu_misc_service (service_manager (find)))
(allow system_app dsu_fan_bridge (binder (call transfer)))
(allow dsu_fan_bridge system_app (binder (transfer)))
(allow platform_app dsu_misc_service (service_manager (find)))
(allow platform_app dsu_fan_bridge (binder (call transfer)))
(allow dsu_fan_bridge platform_app (binder (transfer)))
(allow priv_app dsu_misc_service (service_manager (find)))
(allow priv_app dsu_fan_bridge (binder (call transfer)))
(allow dsu_fan_bridge priv_app (binder (transfer)))
(allow shell dsu_misc_service (service_manager (find)))
(allow shell dsu_fan_bridge (binder (call transfer)))
(allow dsu_fan_bridge shell (binder (transfer)))
EOF
fi

grep -v '(policycap functionfs_seclabel)' "$stage/plat.cil" >"$stage/plat.secilc.cil"
policy[0]="$stage/plat.secilc.cil"
secilc -m -M true -G -N -c "${SEPOLICY_VERSION:-30}" -o "$stage/sepolicy" -f /dev/null "${policy[@]}"
echo "secilc COMPILE OK!"
cat "$stage/system_ext_sepolicy.cil" "$stage/ext_mapping.cil" | sha256sum | cut -d ' ' -f 1 >"$stage/system_ext_sepolicy_and_mapping.sha256"

echo "== [4/5] Copy v31.img -> v32.img, install Ace 7 Pro DeviceSettings + fan_configs + bridge =="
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

mkdir_if_missing "$MYPROD/app/DeviceSettings" "u:object_r:system_file:s0"
put_file "$MYPROD/app/DeviceSettings/DeviceSettings.apk" "$ACE7P/DeviceSettings.apk" 0100644 0 "u:object_r:system_file:s0"
mkdir_if_missing "$MYPROD/etc/fan_configs" "u:object_r:system_file:s0"
put_file "$MYPROD/etc/fan_configs/fan_configs_v2.xml" "$ACE7P/fan_configs_v2.xml" 0100644 0 "u:object_r:system_file:s0"
put_file "$FEAT_PATH" "$stage/feat.new.xml" 0100644 0 "u:object_r:system_file:s0"
put_file "$CFG_PATH" "$stage/cfg.new.xml" 0100644 0 "u:object_r:system_file:s0"

mkdir_if_missing "$EXT/etc/vintf" "u:object_r:system_file:s0"
mkdir_if_missing "$EXT/etc/vintf/manifest" "u:object_r:system_file:s0"
put_file "$EXT/etc/vintf/manifest/manifest_misc_aidl.xml" "$stage/manifest_misc_aidl.xml" 0100644 0 "u:object_r:system_file:s0"
put_file "$EXT/bin/warsaw_fan_misc_bridge" "$stage/warsaw_fan_misc_bridge" 0100755 2000 "u:object_r:dsu_fan_bridge_exec:s0"
put_file "$EXT/etc/init/warsaw_fan_misc_bridge.rc" "$stage/warsaw_fan_misc_bridge.rc" 0100644 0 "u:object_r:system_file:s0"

put_file "$CIL" "$stage/system_ext_sepolicy.cil" 0100644 0 "u:object_r:system_file:s0"
put_file "$FC" "$stage/system_ext_file_contexts" 0100644 0 "u:object_r:file_contexts_file:s0"
put_file "$SC" "$stage/system_ext_service_contexts" 0100644 0 "u:object_r:service_contexts_file:s0"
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

rm -f "$OUT/system_v31_avb.img"
sync
echo 3 > /proc/sys/vm/drop_caches
dd if="$AVB_WSL" of="$AVB" bs=16M status=none
rm -f "$AVB_WSL"
ls -la "$AVB"
echo "V32_BUILD_OK"
