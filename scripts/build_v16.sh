#!/bin/bash
set -euo pipefail
export LC_ALL=C

OUT=/mnt/e/museeee/dsu
WORK=/root/build/v16
SRC=/root/build/v15/v15.img
IMG="$WORK/v16.img"
RAW_PENDING="$WORK/.v16.img.partial"
AVB="$OUT/system_v16_avb.img"
AVB_PENDING="$OUT/.system_v16_avb.img.partial"
SE="$OUT/pol"
SYSTEM=/system
EXT=/system/system_ext
PRODUCT=/system/product
FP_PERMISSIONS=/my_product/etc/permissions
OVERLAY=/my_product/product_overlay
REF_OVERLAY="/root/build/ref_system$OVERLAY"

die() { printf '%s\n' "$*" >&2; exit 1; }

for tool in debugfs e2fsck secilc python3 openssl flock; do
    command -v "$tool" >/dev/null || die "Required tool unavailable: $tool"
done
mkdir -p "$WORK"
exec 9>"$WORK/.build.lock"
flock -n 9 || die "A v16 build is already running."
for file in "$SRC" "$OUT/avbtool.py" "$OUT/testkey_rsa2048.pem"; do
    test -s "$file" || die "Missing input: $file"
done

stage=$(mktemp -d "$WORK/stage.XXXXXX")
cleanup() {
    rm -f -- "$RAW_PENDING" "$AVB_PENDING"
    rm -rf -- "$stage"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

image="$SRC"
dump() {
    local path=$1 destination=$2
    if ! debugfs -R "dump $path $destination" "$image" >"$stage/debugfs-read.log" 2>&1 ||
        [[ ! -s $destination ]]; then
        cat "$stage/debugfs-read.log" >&2
        die "Could not read $path from $image"
    fi
}

lookup() {
    info=$(debugfs -R "stat $1" "$image" 2>&1) || die "Cannot inspect $1: $info"
    if [[ $info == *'Inode:'* ]]; then
        return 0
    elif [[ $info == *'File not found by ext2_lookup'* ]]; then
        return 1
    else
        die "Cannot inspect $1: $info"
    fi
}

echo "== Read v15 and prepare fingerprint, camera and SELinux fixes =="
prop="$SYSTEM/build.prop"
cil="$EXT/etc/selinux/system_ext_sepolicy.cil"
policy_id="$EXT/etc/selinux/system_ext_sepolicy_and_mapping.sha256"
existing=("$prop" "$cil" "$policy_id")
fingerprint=(oplus.fingerprint.ultrasonic_fp_support.xml oplus.fingerprint.unlock_without_icon.xml)
camera=(
    etc/permissions/com.oplus.camera.unit.sdk_product.xml
    etc/permissions/oplus_camera_default_grant_permissions_list.xml
    framework/com.oplus.camera.unit.sdk.jar
    framework/com.oplus.camera.unit.sdk.adapter.jar
)

for dir in "$FP_PERMISSIONS" "$PRODUCT/etc/permissions" "$PRODUCT/framework"; do
    lookup "$dir" && [[ $info == *'Type: directory'* ]] ||
        die "Missing destination directory: $dir"
done

paths=("${existing[@]}")
dump "$prop" "$stage/${prop##*/}"
dump "$cil" "$stage/${cil##*/}"
for name in "${fingerprint[@]}"; do
    paths+=("$FP_PERMISSIONS/$name")
done
for relative in "${camera[@]}"; do
    paths+=("$PRODUCT/$relative")
    destination="$stage/${relative##*/}"
    if lookup "$OVERLAY/$relative"; then
        [[ $info == *'Type: regular'* ]] || die "Invalid v15 camera overlay file: $relative"
        dump "$OVERLAY/$relative" "$destination"
    else
        [[ -f $REF_OVERLAY/$relative && -s $REF_OVERLAY/$relative ]] ||
            die "Missing camera overlay file in v15 and reference: $relative"
        printf 'Using reference camera overlay for %s\n' "$relative"
        cp -- "$REF_OVERLAY/$relative" "$destination"
    fi
done

python3 - "$stage" <<'PY'
import sys
from pathlib import Path
from xml.etree import ElementTree as ET

stage = Path(sys.argv[1])


def set_properties(path, values):
    seen = set()
    result = []
    for line in path.read_text().splitlines():
        key = line.partition("=")[0].strip()
        if key not in values:
            result.append(line)
        elif key not in seen:
            result.append(f"{key}={values[key]}")
            seen.add(key)
    result.extend(f"{key}={value}" for key, value in values.items() if key not in seen)
    path.write_text("\n".join(result) + "\n")


set_properties(stage / "build.prop", {
    "vendor.fingerprint.aidl.support": "1",
    "persist.vendor.fingerprint.sensor_type": "ultrasonic",
})

features = {
    "oplus.fingerprint.ultrasonic_fp_support.xml": "com.oplus.software.fp.ultrasonic_support",
    "oplus.fingerprint.unlock_without_icon.xml": "oplus.hardware.fingerprint.unlock_without_icon.support",
}
for filename, feature in features.items():
    permissions = ET.Element("permissions")
    ET.SubElement(permissions, "feature", {"name": feature})
    (stage / filename).write_bytes(ET.tostring(permissions, encoding="utf-8") + b"\n")

rules = [
    "(allow cameraserver opluscamera_app (process (setsched)))",
    "(allow opluscamera_app vendor_hal_qspmhal_service (service_manager (find)))",
    "(allow opluscamera_app vendor_system_prop (file (getattr open read map)))",
    "(allow dsu_cryptoeng dsu_cryptoeng_data_file (dir (setattr)))",
]
clients = (
    "hal_cryptoeng_client", "priv_app", "priv_app_36", "platform_app", "platform_app_36",
    "system_app", "untrusted_app",
)
for client in clients:
    rules.extend([
        f"(allow {client} dsu_cryptoeng_service (service_manager (find)))",
        f"(allow {client} dsu_cryptoeng (binder (call transfer)))",
        f"(allow dsu_cryptoeng {client} (binder (transfer)))",
    ])
rules.extend([
    "(allow dsu_color_mode_sync system_file (file (execute execute_no_trans)))",
    "(allow dsu_color_mode_sync hal_graphics_composer_service (service_manager (find)))",
    "(allow dsu_color_mode_sync vendor_hal_display_color_aidl_service (service_manager (find)))",
    "(allow dsu_color_mode_sync vendor_default_prop (file (getattr open read map)))",
    "(allow dsu_color_mode_sync dsu_color_mode_sync (capability (setuid setgid)))",
])

cil = stage / "system_ext_sepolicy.cil"
existing_rules = {line.strip() for line in cil.read_text().splitlines()}
missing_rules = [rule for rule in rules if rule not in existing_rules]
if missing_rules:
    with cil.open("a") as handle:
        handle.write("\n" + "\n".join(missing_rules) + "\n")
PY

echo "== Compile combined v16 and Warsaw SELinux policy =="
version=$(tr -d '\r\n' <"$SE/vendor_selinux/plat_sepolicy_vers.txt")
[[ $version =~ ^[0-9]+(\.[0-9]+)?$ ]] || die "Invalid Warsaw policy mapping version"
policy=()
add_cil() {
    local path=$1 name=$2
    dump "$path" "$stage/$name"
    policy+=("$stage/$name")
}
add_cil "$SYSTEM/etc/selinux/plat_sepolicy.cil" plat.cil
add_cil "$SYSTEM/etc/selinux/mapping/$version.cil" plat_mapping.cil
add_cil "$SYSTEM/etc/selinux/mapping/$version.compat.cil" plat_compat.cil
policy+=("$stage/${cil##*/}")
add_cil "$EXT/etc/selinux/mapping/$version.cil" ext_mapping.cil
add_cil "$EXT/etc/selinux/mapping/$version.compat.cil" ext_compat.cil
add_cil "$PRODUCT/etc/selinux/product_sepolicy.cil" product.cil
add_cil "$PRODUCT/etc/selinux/mapping/$version.cil" product_mapping.cil
policy+=("$SE/vendor_selinux/plat_pub_versioned.cil" "$SE/vendor_selinux/vendor_sepolicy.cil"
        "$SE/odm_selinux/odm_sepolicy.cil")
if [[ -n ${WARSAW_GENFS_VERSION:-} ]]; then
    [[ $WARSAW_GENFS_VERSION =~ ^[0-9]+$ ]] || die "Invalid Warsaw genfs version"
    genfs="$SYSTEM/etc/selinux/plat_sepolicy_genfs_$WARSAW_GENFS_VERSION.cil"
    if lookup "$genfs"; then add_cil "$genfs" genfs.cil; fi
fi
secilc_plat="$stage/plat.secilc.cil"
grep -v '(policycap functionfs_seclabel)' "$stage/plat.cil" >"$secilc_plat"
policy[0]="$secilc_plat"
secilc -m -M true -G -N -c "${SEPOLICY_VERSION:-30}" -o "$stage/sepolicy" -f /dev/null "${policy[@]}"

cat "$stage/${cil##*/}" "$stage/ext_mapping.cil" | sha256sum |
    cut -d ' ' -f 1 >"$stage/${policy_id##*/}"

echo "== Stage inode metadata and xattrs =="
commands="$stage/write.debugfs"
modes=()
owners=()
for i in "${!paths[@]}"; do
    path=${paths[i]}
    slot="$stage/file.$i"
    mkdir "$slot"
    expected_mode=0100644
    expected_uid=0
    expected_gid=0

    if lookup "$path"; then
        [[ $info == *'Type: regular'* ]] || die "Refusing to replace non-regular file: $path"
        printf 'rm %s\n' "$path" >>"$commands"
    elif (( i < ${#existing[@]} )); then
        die "Required source file disappeared: $path"
    fi

    if (( i < ${#existing[@]} )); then
        perm_oct=$(sed -n 's/.*Mode: *0*\([0-7]\{3,4\}\) .*/\1/p' <<<"$info")
        [[ -n $perm_oct ]] || die "Could not read source mode: $path"
        expected_mode=$(printf '010%04s' "$perm_oct" | tr ' ' '0')
        read -r expected_uid expected_gid < <(
            sed -n 's/.*User: *\([0-9]*\) *Group: *\([0-9]*\).*/\1 \2/p' <<<"$info"
        )
        attrs=$(debugfs -R "ea_list $path" "$image" 2>&1)
        while read -r attribute; do
            debugfs -R "ea_get -f $slot/$attribute $path $attribute" "$image" >/dev/null 2>&1
            [[ -f $slot/$attribute ]] || die "Could not save xattr $attribute of $path"
        done < <(sed -n 's/^  \([^ ]\+\) ([0-9]\+).*/\1/p' <<<"$attrs")
        [[ -s $slot/security.selinux ]] || die "Missing source SELinux xattr: $path"
    else
        printf 'u:object_r:system_file:s0\0' >"$slot/security.selinux"
    fi

    modes[i]=$expected_mode
    owners[i]="$expected_uid $expected_gid"
    {
        printf 'write %s %s\n' "$stage/${path##*/}" "$path"
        printf 'sif %s mode %s\nsif %s uid %s\nsif %s gid %s\n' \
            "$path" "$expected_mode" "$path" "$expected_uid" "$path" "$expected_gid"
        for attribute in "$slot/"*; do
            printf 'ea_set -f %s %s %s\n' "$attribute" "$path" "${attribute##*/}"
        done
    } >>"$commands"
done

echo "== Clean obsolete outputs and update the v16 ext4 image =="
rm -rf -- /root/build/v14
rm -f -- "$OUT/system_v15_avb.img" "$RAW_PENDING" "$AVB_PENDING"
cp --reflink=auto --sparse=always -- "$SRC" "$RAW_PENDING"
image="$RAW_PENDING"
debugfs -w -f "$commands" "$image" >"$stage/debugfs-write.log" 2>&1

if e2fsck -fy "$image"; then
    :
else
    status=$?
    [[ $status == 1 ]] || die "e2fsck repair failed ($status)"
fi
e2fsck -fn "$image"

for i in "${!paths[@]}"; do
    path=${paths[i]}
    dump "$path" "$stage/check"
    cmp "$stage/check" "$stage/${path##*/}" || die "Payload verification failed: $path"
    rm -f -- "$stage/check"
    lookup "$path" || die "Missing output file: $path"
    [[ $info == *'Type: regular'* ]] || die "Invalid output file type: $path"
    perm_oct=$(sed -n 's/.*Mode: *0*\([0-7]\{3,4\}\) .*/\1/p' <<<"$info")
    owner=$(sed -n 's/.*User: *\([0-9]*\) *Group: *\([0-9]*\).*/\1 \2/p' <<<"$info")
    [[ -n $perm_oct && $(printf '010%04s' "$perm_oct" | tr ' ' '0') == "${modes[i]}" &&
        $owner == "${owners[i]}" ]] || die "Inode metadata verification failed: $path"
    for attribute in "$stage/file.$i/"*; do
        debugfs -R "ea_get -f $stage/check $path ${attribute##*/}" "$image" >/dev/null 2>&1
        cmp "$stage/check" "$attribute" || die "Xattr verification failed: $path ${attribute##*/}"
        rm -f -- "$stage/check"
    done
done

echo "== Sign v16 with the v15 AVB parameters and check the footer =="
cp --reflink=auto --sparse=always -- "$image" "$AVB_PENDING"
size=$(stat -c%s "$AVB_PENDING")
partition_size=$(( (size + 134217728 + 4095) / 4096 * 4096 ))
python3 "$OUT/avbtool.py" add_hashtree_footer --image "$AVB_PENDING" \
    --partition_size "$partition_size" --partition_name system \
    --key "$OUT/testkey_rsa2048.pem" --algorithm SHA256_RSA2048 \
    --hash_algorithm sha256 --do_not_generate_fec
python3 "$OUT/avbtool.py" info_image --image "$AVB_PENDING" >"$stage/avb-info"
sed -n '1,15p' "$stage/avb-info"
mv -f -- "$RAW_PENDING" "$IMG"
mv -f -- "$AVB_PENDING" "$AVB"
stat -c '%n %s bytes' "$IMG" "$AVB"
md5sum "$AVB"
echo "V16_BUILD_OK"
