#!/bin/bash
set -euo pipefail
export LC_ALL=C

OUT=/mnt/e/museeee/dsu
WORK=/root/build/v19
SRC=/root/build/v18/v18.img
IMG="$WORK/v19.img"
RAW_PENDING="$WORK/.v19.img.partial"
AVB="$OUT/system_v19_avb.img"
AVB_PENDING="$OUT/.system_v19_avb.img.partial"
SE="$OUT/pol"
SYSTEM=/system
EXT=/system/system_ext
PRODUCT=/system/product

die() { printf '%s\n' "$*" >&2; exit 1; }

for tool in debugfs e2fsck secilc python3 openssl flock; do
    command -v "$tool" >/dev/null || die "Required tool unavailable: $tool"
done
mkdir -p "$WORK"
exec 9>"$WORK/.build.lock"
flock -n 9 || die "A v19 build is already running."
inputs=("$SRC" "$OUT/avbtool.py" "$OUT/testkey_rsa2048.pem" "$SE/vendor_selinux/plat_sepolicy_vers.txt" "$SE/vendor_selinux/plat_pub_versioned.cil"
    "$SE/vendor_selinux/vendor_sepolicy.cil" "$SE/odm_selinux/odm_sepolicy.cil")
for file in "${inputs[@]}"; do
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
system_prop="$SYSTEM/build.prop"
product_prop="$PRODUCT/etc/build.prop"
my_product_prop=/my_product/build.prop

echo "== Read v18 files and prepare the v19 fixes =="
dump "$cil" "$stage/${cil##*/}"
dump "$system_prop" "$stage/system.build.prop"
dump "$product_prop" "$stage/product.build.prop"
dump "$my_product_prop" "$stage/my_product.build.prop"
for kind in service property; do
    dump "$SYSTEM/etc/selinux/plat_${kind}_contexts" "$stage/plat_${kind}_contexts"
    dump "$EXT/etc/selinux/system_ext_${kind}_contexts" "$stage/system_ext_${kind}_contexts"
    dump "$PRODUCT/etc/selinux/product_${kind}_contexts" "$stage/product_${kind}_contexts"
done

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

expected = "u:object_r:dsu_charger_service:s0"
for instance in ("default", "orighal"):
    service = f"vendor.oplus.hardware.charger.ICharger/{instance}"
    matches = [(path.name, label) for path in context_files["service"]
               for name, label, *_ in context_entries(path) if name == service]
    if matches != [("system_ext_service_contexts", expected)]:
        raise SystemExit(f"Unexpected v18 charger service contexts for {service}: {matches}")

type_declaration = re.compile(r"\(type\s+([^\s()]+)\s*\)")
ext_policy = stage / "system_ext_sepolicy.cil"
vendor_policy = stock_policy / "vendor_selinux" / "vendor_sepolicy.cil"
rules = [
    "(allow dsu_charger vendor_sysfs_usb_supply (dir (getattr open read search)))",
    "(allow dsu_charger vendor_sysfs_usb_supply (file (getattr open read)))",
    "(allow dsu_charger vendor_sysfs_battery_supply (dir (getattr open read search)))",
    "(allow dsu_charger vendor_sysfs_battery_supply (file (getattr open read)))",
    "(allow dsu_charger hal_micharge_service (service_manager (find)))",
    "(allow dsu_charger hal_micharge_default (binder (call transfer)))",
    "(allow hal_micharge_default dsu_charger (binder (transfer)))",
    "(allow dsu_cryptoeng vendor_persist_data_file (dir (search)))",
]
dsu_types = {"dsu_charger", "dsu_cryptoeng"}
rule_types = {symbol for rule in rules for symbol in rule.split()[1:3]}
for source, required in ((ext_policy, dsu_types), (vendor_policy, rule_types - dsu_types)):
    declared = set(type_declaration.findall(source.read_text()))
    missing = required - declared
    if missing:
        raise SystemExit(f"Missing types in {source.name}: {', '.join(sorted(missing))}")
missing = (rule_types | {"dsu_charger_exec", "dsu_charger_service"}) - types
if missing:
    raise SystemExit(f"Missing v19 policy types: {', '.join(sorted(missing))}")
if "(typetransition init dsu_charger_exec process dsu_charger)" not in combined:
    raise SystemExit("Missing v18 init transition for dsu_charger_exec")
existing_rules = set(combined.splitlines())
with ext_policy.open("a", newline="\n") as handle:
    additions = [rule for rule in rules if rule not in existing_rules]
    if additions:
        handle.write("\n" + "\n".join(additions) + "\n")
print("Verified v19 SELinux types and inherited v18 charger service contexts/transition")


def read_assignment(data, name, path):
    pattern = rb"^[ \t]*" + re.escape(name) + rb"[ \t]*=[ \t]*([^\r\n]*)"
    matches = list(re.finditer(pattern, data, re.M))
    if len(matches) != 1:
        raise SystemExit(f"Expected one {name.decode()} assignment in {path.name}; found {len(matches)}")
    return matches[0]


for filename, key in (
    ("my_product.build.prop", b"ro.oplus.audio.aidl_volume"),
    ("system.build.prop", b"audio.offload.video"),
    ("product.build.prop", b"audio.offload.video"),
):
    path = stage / filename
    data = path.read_bytes()
    if key == b"audio.offload.video":
        deep_buffer = read_assignment(data, b"audio.deep_buffer.media", path)
        if deep_buffer.group(1).strip() != b"true":
            raise SystemExit(f"Expected audio.deep_buffer.media=true in {filename}")
    assignment = read_assignment(data, key, path)
    start, end = assignment.span(1)
    path.write_bytes(data[:start] + b"false" + data[end:])

PY

echo "== Compile combined v19 and Warsaw SELinux policy =="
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
    local path=$1 payload=$2 expected_mode expected_uid expected_gid perm_oct attrs attribute
    local slot="$stage/file.${#paths[@]}"
    [[ -f $payload && -s $payload ]] || die "Missing payload: $payload"
    lookup "${path%/*}" && [[ $info == *'Type: directory'* ]] || die "Missing destination directory: ${path%/*}"
    lookup "$path" && [[ $info == *'Type: regular'* ]] || die "Missing regular source file: $path"
    mkdir "$slot"
    printf 'rm %s\n' "$path" >>"$commands"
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

stage_write "$cil" "$stage/${cil##*/}"
stage_write "$policy_id" "$stage/${policy_id##*/}"
stage_write "$system_prop" "$stage/system.build.prop"
stage_write "$product_prop" "$stage/product.build.prop"
stage_write "$my_product_prop" "$stage/my_product.build.prop"

echo "== Clean obsolete outputs and update the v19 ext4 image =="
rm -rf -- /root/build/v17
rm -f -- "$OUT/system_v18_avb.img" "$RAW_PENDING" "$AVB_PENDING"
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

echo "== Sign v19 with the v18 AVB parameters and check the footer =="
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
echo "V19_BUILD_OK"
