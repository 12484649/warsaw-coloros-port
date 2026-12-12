#!/bin/bash
set -euo pipefail
export LC_ALL=C

OUT=/mnt/e/museeee/dsu
WORK=/root/build/v17
SRC=/root/build/v16/v16.img
IMG="$WORK/v17.img"
RAW_PENDING="$WORK/.v17.img.partial"
AVB="$OUT/system_v17_avb.img"
AVB_PENDING="$OUT/.system_v17_avb.img.partial"
SE="$OUT/pol"
AUDIO_FIX="$OUT/warsaw_audio_fix"
SYSTEM=/system
EXT=/system/system_ext
PRODUCT=/system/product
CHARGER=vendor.oplus.hardware.charger-V6-service
CHARGER_SRC="/root/build/ref_odm/bin/hw/$CHARGER"

die() { printf '%s\n' "$*" >&2; exit 1; }

for tool in debugfs e2fsck secilc python3 openssl flock; do
    command -v "$tool" >/dev/null || die "Required tool unavailable: $tool"
done
mkdir -p "$WORK"
exec 9>"$WORK/.build.lock"
flock -n 9 || die "A v17 build is already running."
for file in "$SRC" "$OUT/avbtool.py" "$OUT/testkey_rsa2048.pem" "$CHARGER_SRC"; do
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

dump() {
    local path=$1 destination=$2 expected_size
    lookup "$path" && [[ $info == *'Type: regular'* ]] || die "Missing regular file: $path"
    expected_size=$(sed -n 's/.*Group: *[0-9]* *Project: *[0-9]* *Size: *\([0-9]*\).*/\1/p' <<<"$info")
    if [[ -z $expected_size ]]; then
        expected_size=$(sed -n 's/.*Group: *[0-9]* *Size: *\([0-9]*\).*/\1/p' <<<"$info")
    fi
    if ! debugfs -R "dump $path $destination" "$image" >"$stage/debugfs-read.log" 2>&1 ||
        [[ ! -f $destination || -z $expected_size || $(stat -c%s "$destination") != "$expected_size" ]]; then
        cat "$stage/debugfs-read.log" >&2
        die "Could not read $path from $image"
    fi
}

cil="$EXT/etc/selinux/system_ext_sepolicy.cil"
policy_id="$EXT/etc/selinux/system_ext_sepolicy_and_mapping.sha256"
service_contexts="$EXT/etc/selinux/system_ext_service_contexts"
file_contexts="$EXT/etc/selinux/system_ext_file_contexts"
existing=("$cil" "$policy_id" "$service_contexts" "$file_contexts")

echo "== Read v16 and Warsaw contexts, and prepare the v17 fixes =="
dump "$cil" "$stage/${cil##*/}"
dump "$service_contexts" "$stage/${service_contexts##*/}"
dump "$file_contexts" "$stage/${file_contexts##*/}"
dump "$SYSTEM/etc/selinux/plat_service_contexts" "$stage/plat_service_contexts"
dump "$PRODUCT/etc/selinux/product_service_contexts" "$stage/product_service_contexts"
dump "$SYSTEM/etc/selinux/plat_property_contexts" "$stage/plat_property_contexts"
dump "$EXT/etc/selinux/system_ext_property_contexts" "$stage/system_ext_property_contexts"
dump "$PRODUCT/etc/selinux/product_property_contexts" "$stage/product_property_contexts"

cat >"$stage/dsu-warsaw-props.rc" <<'RC'
on early-init
    setprop vendor.fingerprint.aidl.support 1
    setprop persist.vendor.fingerprint.sensor_type ultrasonic
RC

cat >"$stage/dsu-oplus-charger.rc" <<'RC'
service oplus_charger_hal_service /system/system_ext/bin/vendor.oplus.hardware.charger-V6-service
    interface aidl vendor.oplus.hardware.charger.ICharger/default
    interface aidl vendor.oplus.hardware.charger.ICharger/orighal
    class hal
    user system
    group system root
RC

cat >"$stage/dsu-oplus-charger.xml" <<'XML'
<manifest version="9.0" type="framework">
    <hal format="aidl">
        <name>vendor.oplus.hardware.charger</name>
        <version>6</version>
        <fqname>ICharger/default</fqname>
        <fqname>ICharger/orighal</fqname>
    </hal>
</manifest>
XML

version=$(tr -d '\r\n' <"$SE/vendor_selinux/plat_sepolicy_vers.txt")
[[ $version =~ ^[0-9]+(\.[0-9]+)?$ ]] || die "Invalid Warsaw policy mapping version"
policy=()
add_cil() {
    local path=$1 name=$2
    dump "$path" "$stage/$name"
    [[ -s $stage/$name ]] || die "Empty policy input: $path"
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

python3 - "$stage" "$OUT/warsaw_ctx" "$SE" "${policy[@]}" <<'PY'
import re
import sys
from pathlib import Path

stage, stock, stock_policy, *policy_files = map(Path, sys.argv[1:])
context_files = {kind: [] for kind in ("property", "service")}
for kind, paths in context_files.items():
    paths.extend(stage / f"{partition}_{kind}_contexts"
                 for partition in ("plat", "system_ext", "product"))
    for partition in ("vendor", "odm"):
        name = f"{partition}_{kind}_contexts"
        source = stock / name
        if source.read_bytes() != (stock_policy / f"{partition}_selinux" / name).read_bytes():
            raise SystemExit(f"Warsaw context copies differ for {name}")
        paths.append(source)


def context_entries(path):
    for line in path.read_text().splitlines():
        fields = line.partition("#")[0].split()
        if len(fields) >= 2:
            yield fields


combined = "\n".join(path.read_text() for path in policy_files)
types = set(re.findall(r"\(type\s+([^\s()]+)\s*\)", combined))
property_types = set()
for members in re.findall(r"\(typeattributeset\s+property_type\s+\(([^()]*)\)\s*\)", combined):
    property_types.update(members.split())
init_set_types = set(re.findall(r"\(allow\s+init\s+(\S+)\s+\(property_service\s+\(set\)\)\)", combined))

for name in ("vendor.fingerprint.aidl.support", "persist.vendor.fingerprint.sensor_type"):
    matches = []
    for path in context_files["property"]:
        for key, context, *options in context_entries(path):
            exact = options[:1] == ["exact"]
            if name == key or (not exact and (key == "*" or name.startswith(key))):
                matches.append(((exact, len(key)), context))
    if not matches:
        raise SystemExit(f"No property context for {name}")
    best = max(rank for rank, _ in matches)
    labels = {context for rank, context in matches if rank == best}
    if len(labels) != 1:
        raise SystemExit(f"Conflicting property contexts for {name}: {sorted(labels)}")
    prop_type = labels.pop().split(":")[2]
    if prop_type not in types or not (prop_type in init_set_types or
                                     (prop_type in property_types and "property_type" in init_set_types)):
        raise SystemExit(f"Could not verify init property_service set for {name} ({prop_type})")
    print(f"{name}: {prop_type} (init can set)")

services = tuple(f"vendor.oplus.hardware.charger.ICharger/{instance}"
                 for instance in ("default", "orighal"))
for path in context_files["service"]:
    for service, *_ in context_entries(path):
        if service in services:
            raise SystemExit(f"Charger service context already exists in {path}: {service}")

clients = ("system_server", "system_app", "priv_app", "priv_app_36", "platform_app", "platform_app_36")
readable = ("sysfs_batteryinfo", "sysfs", "proc")
missing = {"init", "servicemanager", *clients, *readable} - types
if missing:
    raise SystemExit(f"Missing charger policy types: {', '.join(sorted(missing))}")
new_types = {"dsu_charger", "dsu_charger_exec", "dsu_charger_service"}
if new_types & types:
    raise SystemExit(f"Charger policy types already exist: {', '.join(sorted(new_types & types))}")

rules = [
    "(type dsu_charger)",
    "(roletype object_r dsu_charger)",
    "(typeattributeset domain (dsu_charger))",
    "(typeattributeset coredomain (dsu_charger))",
    "(type dsu_charger_exec)",
    "(roletype object_r dsu_charger_exec)",
    "(typeattributeset file_type (dsu_charger_exec))",
    "(typeattributeset exec_type (dsu_charger_exec))",
    "(typeattributeset system_file_type (dsu_charger_exec))",
    "(type dsu_charger_service)",
    "(roletype object_r dsu_charger_service)",
    "(typeattributeset service_manager_type (dsu_charger_service))",
    "(typeattributeset protected_service (dsu_charger_service))",
    "(allow init dsu_charger_exec (file (getattr open read execute map)))",
    "(allow init dsu_charger (process (transition rlimitinh siginh)))",
    "(dontaudit init dsu_charger (process (noatsecure)))",
    "(allow dsu_charger dsu_charger_exec (file (getattr open read execute map entrypoint)))",
    "(typetransition init dsu_charger_exec process dsu_charger)",
    "(allow dsu_charger servicemanager (binder (call transfer)))",
    "(allow servicemanager dsu_charger (binder (call transfer)))",
    "(allow servicemanager dsu_charger (dir (getattr search)))",
    "(allow servicemanager dsu_charger (file (getattr open read)))",
    "(allow servicemanager dsu_charger (process (getattr)))",
    "(allow dsu_charger dsu_charger_service (service_manager (add find)))",
]
for client in clients:
    rules.extend([
        f"(allow {client} dsu_charger_service (service_manager (find)))",
        f"(allow {client} dsu_charger (binder (call transfer)))",
        f"(allow dsu_charger {client} (binder (transfer)))",
        f"(allow {client} dsu_charger (fd (use)))",
    ])
for target in readable:
    rules.extend([
        f"(allow dsu_charger {target} (dir (getattr open read search)))",
        f"(allow dsu_charger {target} (file (getattr open read)))",
        f"(allow dsu_charger {target} (lnk_file (getattr read)))",
    ])

with (stage / "system_ext_service_contexts").open("a") as handle:
    handle.write("\n" + "\n".join(f"{service} u:object_r:dsu_charger_service:s0" for service in services) + "\n")
with (stage / "system_ext_file_contexts").open("a") as handle:
    handle.write("\n" + r"/(system_ext|system/system_ext)/bin/vendor\.oplus\.hardware\.charger-V6-service -- u:object_r:dsu_charger_exec:s0" + "\n")
with (stage / "system_ext_sepolicy.cil").open("a") as handle:
    handle.write("\n" + "\n".join(rules) + "\n")
PY

echo "== Compile combined v17 and Warsaw SELinux policy =="
secilc_plat="$stage/plat.secilc.cil"
grep -v '(policycap functionfs_seclabel)' "$stage/plat.cil" >"$secilc_plat"
policy[0]="$secilc_plat"
secilc -m -M true -G -N -c "${SEPOLICY_VERSION:-30}" -o "$stage/sepolicy" -f /dev/null "${policy[@]}"

cat "$stage/${cil##*/}" "$stage/ext_mapping.cil" | sha256sum |
    cut -d ' ' -f 1 >"$stage/${policy_id##*/}"

echo "== Stage and record inode metadata and exact xattrs =="
commands="$stage/write.debugfs"
paths=()
payloads=()
modes=()
owners=()

stage_write() {
    local path=$1 payload=$2 expected_mode=$3 expected_gid=$4 label=$5
    local slot="$stage/file.${#paths[@]}" expected_uid=0 perm_oct attrs attribute
    [[ -f $payload && -s $payload ]] || die "Missing payload: $payload"
    lookup "${path%/*}" && [[ $info == *'Type: directory'* ]] || die "Missing destination directory: ${path%/*}"
    mkdir "$slot"

    if lookup "$path"; then
        [[ $info == *'Type: regular'* ]] || die "Refusing to replace non-regular file: $path"
        printf 'rm %s\n' "$path" >>"$commands"
    elif [[ -z $label ]]; then
        die "Required source file missing: $path"
    fi

    if [[ -z $label ]]; then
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
        printf 'u:object_r:%s:s0\0' "$label" >"$slot/security.selinux"
    fi

    paths+=("$path")
    payloads+=("$payload")
    modes+=("$expected_mode")
    owners+=("$expected_uid $expected_gid")
    {
        printf 'write %s %s\n' "$payload" "$path"
        printf 'sif %s mode %s\nsif %s uid %s\nsif %s gid %s\n' \
            "$path" "$expected_mode" "$path" "$expected_uid" "$path" "$expected_gid"
        for attribute in "$slot/"*; do
            printf 'ea_set -f %s %s %s\n' "$attribute" "$path" "${attribute##*/}"
        done
    } >>"$commands"
}

for path in "${existing[@]}"; do
    stage_write "$path" "$stage/${path##*/}" 0100644 0 ''
done
for pair in \
    "lib64_libaudiopolicy.so:$SYSTEM/lib64/libaudiopolicy.so" \
    "lib32_libaudiopolicy.so:$SYSTEM/lib/libaudiopolicy.so" \
    "lib64_libaudioclient_aidl_conversion.so:$SYSTEM/lib64/libaudioclient_aidl_conversion.so" \
    "lib32_libaudioclient_aidl_conversion.so:$SYSTEM/lib/libaudioclient_aidl_conversion.so" \
    "lib64_libdynamicaudiolog.so:$SYSTEM/lib64/libdynamicaudiolog.so" \
    "lib64_libdynamicaudiolog.so:$EXT/lib64/libdynamicaudiolog.so" \
    "lib32_libdynamicaudiolog.so:$SYSTEM/lib/libdynamicaudiolog.so" \
    "lib32_libdynamicaudiolog.so:$EXT/lib/libdynamicaudiolog.so"; do
    stage_write "${pair#*:}" "$AUDIO_FIX/${pair%%:*}" 0100644 0 system_lib_file
done
stage_write "$EXT/etc/init/dsu-warsaw-props.rc" "$stage/dsu-warsaw-props.rc" 0100644 0 system_file
stage_write "$EXT/bin/$CHARGER" "$CHARGER_SRC" 0100755 2000 dsu_charger_exec
stage_write "$EXT/etc/init/dsu-oplus-charger.rc" "$stage/dsu-oplus-charger.rc" 0100644 0 system_file
stage_write "$EXT/etc/vintf/manifest/dsu-oplus-charger.xml" "$stage/dsu-oplus-charger.xml" 0100644 0 system_file

echo "== Clean obsolete outputs and update the v17 ext4 image =="
rm -rf -- /root/build/v15
rm -f -- "$OUT/system_v16_avb.img" "$RAW_PENDING" "$AVB_PENDING"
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
    cmp "$stage/check" "${payloads[i]}" || die "Payload verification failed: $path"
    rm -f -- "$stage/check"
    lookup "$path" && [[ $info == *'Type: regular'* ]] || die "Invalid output file: $path"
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

echo "== Sign v17 with the v16 AVB parameters and check the footer =="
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
echo "V17_BUILD_OK"
