#!/bin/bash
set -euo pipefail
export LC_ALL=C

OUT=/mnt/e/museeee/dsu
WORK=/root/build/v18
SRC=/root/build/v17/v17.img
IMG="$WORK/v18.img"
RAW_PENDING="$WORK/.v18.img.partial"
AVB="$OUT/system_v18_avb.img"
AVB_PENDING="$OUT/.system_v18_avb.img.partial"
SE="$OUT/pol"
AUDIO_XML="$OUT/warsaw_audio_fix/resourcemanager_sun_mtp_warsaw.xml"
SYSTEM=/system
EXT=/system/system_ext
PRODUCT=/system/product
CHARGER=vendor.oplus.hardware.charger-V6-service
SHIM_SRC=/root/build/ref_vendor/bin/hw/xmchgshim

die() { printf '%s\n' "$*" >&2; exit 1; }

for tool in debugfs e2fsck secilc python3 openssl flock; do
    command -v "$tool" >/dev/null || die "Required tool unavailable: $tool"
done
mkdir -p "$WORK"
exec 9>"$WORK/.build.lock"
flock -n 9 || die "A v18 build is already running."
for file in "$SRC" "$OUT/avbtool.py" "$OUT/testkey_rsa2048.pem" "$AUDIO_XML" "$SHIM_SRC"; do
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
build_prop="$SYSTEM/build.prop"
charger_rc="$EXT/etc/init/dsu-oplus-charger.rc"
existing=("$cil" "$policy_id" "$file_contexts" "$build_prop" "$charger_rc")

echo "== Read v17 files and prepare the v18 fixes =="
dump "$cil" "$stage/${cil##*/}"
dump "$service_contexts" "$stage/${service_contexts##*/}"
dump "$file_contexts" "$stage/${file_contexts##*/}"
dump "$build_prop" "$stage/${build_prop##*/}"
dump "$charger_rc" "$stage/${charger_rc##*/}"
dump "$SYSTEM/etc/selinux/plat_service_contexts" "$stage/plat_service_contexts"
dump "$PRODUCT/etc/selinux/product_service_contexts" "$stage/product_service_contexts"
dump "$SYSTEM/etc/selinux/plat_property_contexts" "$stage/plat_property_contexts"
dump "$EXT/etc/selinux/system_ext_property_contexts" "$stage/system_ext_property_contexts"
dump "$PRODUCT/etc/selinux/product_property_contexts" "$stage/product_property_contexts"

cat >"$stage/dsu-audio-bind.rc" <<'RC'
on post-fs
    mount none /system/system_ext/etc/dsu_resourcemanager_sun_mtp.xml /odm/etc/audio/sku_sun/resourcemanager_sun_mtp.xml bind
RC

lookup "$EXT/bin/$CHARGER" && [[ $info == *'Type: regular'* ]] || die "Missing v17 charger HAL"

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

python3 - "$stage" "$OUT/warsaw_ctx" "$SE" "$AUDIO_XML" "${policy[@]}" <<'PY'
import re
import sys
from pathlib import Path
from xml.etree import ElementTree

stage, stock, stock_policy, audio_xml, *policy_files = map(Path, sys.argv[1:])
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

expected = "u:object_r:dsu_charger_service:s0"
for instance in ("default", "orighal"):
    service = f"vendor.oplus.hardware.charger.ICharger/{instance}"
    matches = [(path.name, label) for path in context_files["service"]
               for name, label, *_ in context_entries(path) if name == service]
    if matches != [("system_ext_service_contexts", expected)]:
        raise SystemExit(f"Unexpected v17 charger service contexts for {service}: {matches}")

rules = [
    # The platform file contexts label /odm/etc(/.*)? as vendor_configs_file.
    "(allow init vendor_configs_file (file (mounton)))",
    "(allow hal_audio_default system_file (file (getattr open read)))",
    "(allow dsu_charger vendor_sysfs_xm_power (dir (getattr open read search)))",
    "(allow dsu_charger vendor_sysfs_xm_power (file (getattr open read)))",
    "(allow dsu_charger vendor_sysfs_qcom_battery (dir (getattr open read search)))",
    "(allow dsu_charger vendor_sysfs_qcom_battery (file (getattr open read)))",
    "(allow dsu_charger dsu_charger (binder (call transfer)))",
    "(allow dsu_cryptoeng serialno_prop (file (getattr open read map)))",
    "(allow dsu_cryptoeng vendor_cpuid_prop (file (getattr open read map)))",
    "(allow dsu_cryptoeng mnt_vendor_file (dir (search)))",
]
rule_types = {symbol for rule in rules for symbol in rule.split()[1:3]}
missing = (rule_types | {"dsu_charger_exec", "dsu_charger_service"}) - types
if missing:
    raise SystemExit(f"Missing v18 policy types: {', '.join(sorted(missing))}")
if "(typetransition init dsu_charger_exec process dsu_charger)" not in combined:
    raise SystemExit("Missing v17 init transition for dsu_charger_exec")
print("Verified v18 SELinux types and v17 charger service contexts/transition")

original_xml = audio_xml.read_bytes()
enabled = b"<speaker_protection_enabled>1</speaker_protection_enabled>"
disabled = b"<speaker_protection_enabled>0</speaker_protection_enabled>"
if original_xml.count(enabled) != 1:
    raise SystemExit("Expected exactly one enabled speaker-protection tag in the Warsaw XML")
patched_xml = original_xml.replace(enabled, disabled, 1)
settings = ElementTree.fromstring(patched_xml).findall(".//speaker_protection_enabled")
if len(settings) != 1 or settings[0].text != "0":
    raise SystemExit("Expected one speaker_protection_enabled XML element set to 0")
(stage / "dsu_resourcemanager_sun_mtp.xml").write_bytes(patched_xml)

build_prop = stage / "build.prop"
properties = build_prop.read_bytes()
newline = b"\r\n" if b"\r\n" in properties else b"\n"
for key in (b"audio.deep_buffer.media", b"audio.offload.video"):
    assignment = re.compile(rb"^[ \t]*" + re.escape(key) + rb"[ \t]*=[^\r\n]*", re.M)
    properties, count = assignment.subn(key + b"=true", properties)
    if count > 1:
        raise SystemExit(f"Duplicate build.prop key: {key.decode()}")
    if count == 0:
        if properties and not properties.endswith(b"\n"):
            properties += newline
        properties += key + b"=true" + newline
build_prop.write_bytes(properties)

charger_rc = stage / "dsu-oplus-charger.rc"
charger_init = charger_rc.read_text()
default_interface = "    interface aidl vendor.oplus.hardware.charger.ICharger/default\n"
original_hal = "service oplus_charger_hal_service /system/system_ext/bin/vendor.oplus.hardware.charger-V6-service"
if (charger_init.count(original_hal + "\n" + default_interface) != 1
        or charger_init.count(default_interface) != 1
        or charger_init.count("    interface aidl vendor.oplus.hardware.charger.ICharger/orighal\n") != 1
        or "service vendor.xmchgshim " in charger_init):
    raise SystemExit("Unexpected v17 dsu-oplus-charger.rc layout")
charger_init = charger_init.replace(default_interface, "", 1)
charger_init += (
    "\nservice vendor.xmchgshim /system/system_ext/bin/xmchgshim\n"
    + default_interface
    + "    class hal\n"
    "    user system\n"
    "    group system root\n"
)
charger_rc.write_bytes(charger_init.encode())

with (stage / "system_ext_file_contexts").open("a", newline="\n") as handle:
    handle.write("\n/(system_ext|system/system_ext)/bin/xmchgshim -- u:object_r:dsu_charger_exec:s0\n")
with (stage / "system_ext_sepolicy.cil").open("a", newline="\n") as handle:
    handle.write("\n" + "\n".join(rules) + "\n")
PY

echo "== Compile combined v18 and Warsaw SELinux policy =="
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
stage_write "$EXT/etc/dsu_resourcemanager_sun_mtp.xml" "$stage/dsu_resourcemanager_sun_mtp.xml" 0100644 0 system_file
stage_write "$EXT/etc/init/dsu-audio-bind.rc" "$stage/dsu-audio-bind.rc" 0100644 0 system_file
stage_write "$EXT/bin/xmchgshim" "$SHIM_SRC" 0100755 2000 dsu_charger_exec

echo "== Clean obsolete outputs and update the v18 ext4 image =="
rm -rf -- /root/build/v16
rm -f -- "$OUT/system_v17_avb.img" "$RAW_PENDING" "$AVB_PENDING"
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

echo "== Sign v18 with the v17 AVB parameters and check the footer =="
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
echo "V18_BUILD_OK"
