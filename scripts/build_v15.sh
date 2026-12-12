#!/bin/bash
set -euo pipefail

OUT=/mnt/e/museeee/dsu
WORK=/root/build/v15
SRC=/root/build/v14/v14.img
IMG="$WORK/v15.img"
DONOR=/root/build/ref_odm/bin/hw
SE="$OUT/pol"
SYSTEM=/system
EXT=/system/system_ext
PRODUCT=/system/product
AVB="$OUT/system_v15_avb.img"
PENDING="$OUT/.system_v15_avb.img.partial"

die() { printf '%s\n' "$*" >&2; exit 1; }

for tool in debugfs e2fsck secilc readelf python3 openssl flock; do
    command -v "$tool" >/dev/null || die "Required tool unavailable: $tool"
done
mkdir -p "$WORK"
exec 9>"$WORK/.build.lock"
flock -n 9 || die "A v15 build is already running."
for file in "$SRC" "$OUT/avbtool.py" "$OUT/testkey_rsa2048.pem"; do
    test -s "$file" || die "Missing input: $file"
done

stage=$(mktemp -d "$WORK/stage.XXXXXX")
image_in_progress=false
avb_in_progress=false
cleanup() {
    if [[ $image_in_progress == true ]]; then rm -f -- "$IMG"; fi
    if [[ $avb_in_progress == true ]]; then rm -f -- "$PENDING"; fi
    rm -rf -- "$stage"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

bins=(oplus-color-mode-sync vendor.oplus.hardware.displaycolorfeature-service
      vendor-oplus-hardware-cryptoeng-service)
for bin in "${bins[@]}"; do
    test -s "$DONOR/$bin" || die "Missing dada executable: $DONOR/$bin"
    readelf -h "$DONOR/$bin" | grep 'Machine:.*AArch64' >/dev/null ||
        die "Expected an AArch64 ELF: $bin"
    readelf -d "$DONOR/$bin" |
        awk -F'[][]' '/\(NEEDED\)/ && $2 !~ /^lib(c|dl|log|m|binder_ndk)\.so$/ {
            print "Unexpected ELF dependency: " $2 > "/dev/stderr"; failed=1
        } END {exit failed}'
done

export LC_ALL=C
echo "== Read v14 files and prepare v15 patches =="
image="$SRC"
dump() {
    local path=$1 destination=$2
    debugfs -R "dump $path $destination" "$image" >"$stage/debugfs-read.log" 2>&1
    if [[ ! -f "$destination" ]]; then
        cat "$stage/debugfs-read.log" >&2
        die "Could not read $path from $image"
    fi
}
lookup() {
    local result
    result=$(debugfs -R "stat $1" "$image" 2>&1)
    if [[ $result == *'Inode:'* ]]; then
        printf '%s\n' "$result"
    elif [[ $result == *'File not found by ext2_lookup'* ]]; then
        return 1
    else
        die "Cannot inspect $1: $result"
    fi
}

cil="$EXT/etc/selinux/system_ext_sepolicy.cil"
fc="$EXT/etc/selinux/system_ext_file_contexts"
sc="$EXT/etc/selinux/system_ext_service_contexts"
policy_id="$EXT/etc/selinux/system_ext_sepolicy_and_mapping.sha256"
changed=(
    "$SYSTEM/etc/init/hw/init.rc" "$SYSTEM/build.prop" /my_product/build.prop
    /my_product/etc/refresh_rate_config.xml "$cil" "$fc" "$sc" "$policy_id"
)

for path in "${changed[@]}"; do
    local_name=${path##*/}
    [[ $path != /my_product/build.prop ]] || local_name=my_product.build.prop
    dump "$path" "$stage/$local_name"
done
dump "$SYSTEM/etc/selinux/plat_service_contexts" "$stage/plat_service_contexts"
dump "$PRODUCT/etc/selinux/product_service_contexts" "$stage/product_service_contexts"

python3 - "$stage" "$OUT/warsaw_ctx" <<'PY'
import re
import sys
from pathlib import Path
from xml.etree import ElementTree as ET

stage, stock = map(Path, sys.argv[1:])
debug = re.compile(r"\bdsu_(?:klog\b|logcat\b|v7_)", re.IGNORECASE)
sections = re.split(r"(?m)(?=^(?:on|service|import)\s)", (stage / "init.rc").read_text())
cleaned = []
for section in sections:
    lines = section.splitlines(keepends=True)
    if lines and lines[0].startswith("service ") and debug.search(lines[0]):
        continue
    kept = [line for line in lines if not debug.search(line)]
    if kept and kept[0].startswith("on ") and len(kept) != len(lines):
        if not any(line.strip() and not line.lstrip().startswith("#") for line in kept[1:]):
            kept = kept[1:]
    cleaned.extend(kept)
(stage / "init.rc").write_text("".join(cleaned))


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
    "debug.stagefright.ccodec": "4",
    "media.c2.hal.selection": "aidl",
})
set_properties(stage / "my_product.build.prop", {
    "persist.performance.rapid.refresh_rate.level": "165",
    "persist.performance.rapid.refresh_rate.is_perf_mode": "true",
})

# ColorOS mode 8 reads the fifth slot (rate ID 7). Existing values in the
# first four slots still drive Auto, 90 Hz, 60 Hz and ordinary High modes.
refresh = stage / "refresh_rate_config.xml"
# Preserve the original formatting, comments and unrelated overrides.
text = refresh.read_bytes().decode("utf-8")
config = ET.fromstring(text).find("config")
if config is None or config.get("maxrefreshsettings") != "3":
    raise SystemExit("Unexpected v14 refresh configuration")
if len(config.get("defaultRateId", "").split("-")) != 4:
    raise SystemExit("Unexpected v14 defaultRateId layout")


def extend_rate(match):
    values = match[3].split("-")
    if len(values) != 4:
        return match[0]
    high = values[3]
    return f"{match[1]}{match[2]}{match[3]}-{'7' if high in ('3', '7') else high}{match[2]}"


text = re.sub(
    r"<!--.*?-->|<[^>]+>",  # Skip examples and prose in comments.
    lambda tag: tag[0] if tag[0].startswith("<!--") else re.sub(
        r"""(\b(?:defaultRateId|rateId)\s*=\s*)(['"])(\d+(?:-\d+)+)\2""",
        extend_rate, tag[0]),
    text, flags=re.DOTALL,
)
config = ET.fromstring(text).find("config")
if config.get("defaultRateId").split("-")[-1] != "7":
    raise SystemExit("165 Hz is missing from the default high-rate mapping")
refresh.write_bytes(text.encode("utf-8"))

daemons = (
    ("dsu_color_mode_sync", "oplus-color-mode-sync", "oplus-color-mode-sync", "root"),
    ("dsu_displaycolorfeature", "displaycolorfeature-service",
     "vendor.oplus.hardware.displaycolorfeature-service", "system"),
    ("dsu_cryptoeng", "hal_cryptoeng_oplus", "vendor-oplus-hardware-cryptoeng-service", "system"),
)
interfaces = {
    "dsu_displaycolorfeature": ("vendor.oplus.hardware.displaycolorfeature",
                                "IDisplayColorFeature/default", ("system_server", "surfaceflinger")),
    "dsu_cryptoeng": ("vendor.oplus.hardware.cryptoeng", "ICryptoeng/default",
                      ("system_server", "keystore", "gatekeeperd")),
}
contexts = stage / "system_ext_service_contexts"
file_contexts = stage / "system_ext_file_contexts"
cil = stage / "system_ext_sepolicy.cil"

expected = {f"{hal}.{instance}" for hal, instance, _ in interfaces.values()}
for path in (contexts, stage / "plat_service_contexts", stage / "product_service_contexts",
             stock / "vendor_service_contexts", stock / "odm_service_contexts"):
    for line in path.read_text().splitlines():
        fields = line.split()
        if fields and fields[0] in expected:
            raise SystemExit(f"Duplicate AIDL service {fields[0]} in {path}")

service_labels = []
file_labels = ["/data/vendor_de/0/cryptoeng(/.*)? u:object_r:dsu_cryptoeng_data_file:s0"]
rules = [
    "(allow servicemanager mediaswcodec (binder (call transfer)))",
    "(allow mediaswcodec servicemanager (binder (call transfer)))",
    "(allow servicemanager mediaswcodec (dir (getattr search)))",
    "(allow servicemanager mediaswcodec (file (getattr open read)))",
    "(allow servicemanager mediaswcodec (process (getattr)))",
    "(type dsu_cryptoeng_data_file)",
    "(roletype object_r dsu_cryptoeng_data_file)",
    "(typeattributeset file_type (dsu_cryptoeng_data_file))",
    "(typeattributeset data_file_type (dsu_cryptoeng_data_file))",
    "(typeattributeset core_data_file_type (dsu_cryptoeng_data_file))",
    "(allow dsu_cryptoeng dsu_cryptoeng_data_file (dir (getattr search open read write add_name remove_name)))",
    "(allow dsu_cryptoeng dsu_cryptoeng_data_file (file (create getattr open read write setattr rename unlink)))",
]

for domain, service, binary, user in daemons:
    entry = f"{domain}_exec"
    file_labels.append(rf"/(system_ext|system/system_ext)/bin/{re.escape(binary)} -- "
                       f"u:object_r:{entry}:s0")
    rc = [f"service {service} /system/system_ext/bin/{binary}",
          "    class hal" if domain == "dsu_cryptoeng" else "    class hal animation",
          f"    user {user}", "    group root system" if user == "root" else "    group system"]
    rules.extend([
        f"(type {domain})",
        f"(roletype object_r {domain})",
        f"(type {entry})",
        f"(roletype object_r {entry})",
        f"(typeattributeset domain ({domain}))",
        f"(typeattributeset coredomain ({domain}))",
        f"(typeattributeset file_type ({entry}))",
        f"(typeattributeset exec_type ({entry}))",
        f"(typeattributeset system_file_type ({entry}))",
        f"(allow init {entry} (file (getattr open read execute map)))",
        f"(allow init {domain} (process (transition rlimitinh siginh)))",
        f"(dontaudit init {domain} (process (noatsecure)))",
        f"(allow {domain} {entry} (file (getattr open read execute map entrypoint)))",
        f"(typetransition init {entry} process {domain})",
        f"(allow {domain} servicemanager (binder (call transfer)))",
        f"(allow servicemanager {domain} (binder (call transfer)))",
        f"(allow servicemanager {domain} (dir (getattr search)))",
        f"(allow servicemanager {domain} (file (getattr open read)))",
        f"(allow servicemanager {domain} (process (getattr)))",
    ])
    if domain != "dsu_cryptoeng":
        rules.extend([
            f"(allow {domain} surfaceflinger_service (service_manager (find)))",
            f"(allow {domain} surfaceflinger (binder (call transfer)))",
            f"(allow {domain} system_server (binder (call transfer)))",
            f"(allow {domain} vendor_hal_displayfeature_xiaomi_service (service_manager (find)))",
            f"(allow {domain} vendor_hal_displayfeature_xiaomi_server (binder (call transfer)))",
            f"(allow vendor_hal_displayfeature_xiaomi_server {domain} (binder (transfer)))",
        ])
    if domain in interfaces:
        hal, instance, clients = interfaces[domain]
        name = f"{hal}.{instance}"
        label = f"{domain}_service"
        rc.append(f"    interface aidl {name}")
        manifest = ET.Element("manifest", {"version": "9.0", "type": "framework"})
        entry_xml = ET.SubElement(manifest, "hal", {"format": "aidl"})
        ET.SubElement(entry_xml, "name").text = hal
        ET.SubElement(entry_xml, "version").text = "1"
        ET.SubElement(entry_xml, "fqname").text = instance
        ET.indent(manifest, space="    ")
        (stage / f"{binary}.xml").write_text(ET.tostring(manifest, encoding="unicode") + "\n")
        service_labels.append(f"{name} u:object_r:{label}:s0")
        rules.extend([
            f"(type {label})",
            f"(roletype object_r {label})",
            f"(typeattributeset service_manager_type ({label}))",
            f"(typeattributeset protected_service ({label}))",
            f"(allow {domain} {label} (service_manager (add find)))",
        ])
        if domain == "dsu_displaycolorfeature":
            clients = (*clients, "dsu_color_mode_sync")
        for client in clients:
            rules.extend([
                f"(allow {client} {label} (service_manager (find)))",
                f"(allow {client} {domain} (binder (call transfer)))",
                f"(allow {domain} {client} (binder (transfer)))",
            ])
    if domain == "dsu_cryptoeng":
        rc.extend([
            "    disabled",
            "",
            "on post-fs-data",
            "    mkdir /data/vendor_de/0/cryptoeng 0770 system system encryption=None",
            "    restorecon_recursive /data/vendor_de/0/cryptoeng",
            f"    start {service}",
        ])
    (stage / f"{binary}.rc").write_text("\n".join(rc) + "\n")

for path, lines in ((contexts, service_labels), (file_contexts, file_labels), (cil, rules)):
    with path.open("a") as handle:
        handle.write("\n" + "\n".join(lines) + "\n")
PY

echo "== Compile combined v15/Warsaw SELinux policy with neverallow checking =="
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
policy+=("$stage/system_ext_sepolicy.cil")
add_cil "$EXT/etc/selinux/mapping/$version.cil" ext_mapping.cil
add_cil "$EXT/etc/selinux/mapping/$version.compat.cil" ext_compat.cil
add_cil "$PRODUCT/etc/selinux/product_sepolicy.cil" product.cil
add_cil "$PRODUCT/etc/selinux/mapping/$version.cil" product_mapping.cil
policy+=("$SE/vendor_selinux/plat_pub_versioned.cil" "$SE/vendor_selinux/vendor_sepolicy.cil"
        "$SE/odm_selinux/odm_sepolicy.cil")
if [[ -n ${WARSAW_GENFS_VERSION:-} ]]; then
    [[ $WARSAW_GENFS_VERSION =~ ^[0-9]+$ ]] || die "Invalid Warsaw genfs version"
    genfs="$SYSTEM/etc/selinux/plat_sepolicy_genfs_$WARSAW_GENFS_VERSION.cil"
    if lookup "$genfs" >/dev/null; then add_cil "$genfs" genfs.cil; fi
fi
secilc -m -M true -G -c "${SEPOLICY_VERSION:-30}" -o "$stage/sepolicy" -f /dev/null "${policy[@]}"

# Make init compile the split policy rather than reuse a stock precompiled binary.
cat "$stage/system_ext_sepolicy.cil" "$stage/ext_mapping.cil" | sha256sum |
    cut -d ' ' -f 1 >"$stage/${policy_id##*/}"

echo "== Stage inode metadata and exact xattr values =="
commands="$stage/write.debugfs"
verify=()
removed=()
declare -A payloads
for path in "${changed[@]}"; do
    local_name=${path##*/}
    [[ $path != /my_product/build.prop ]] || local_name=my_product.build.prop
    payloads[$path]="$stage/$local_name"
done
domains=(dsu_color_mode_sync dsu_displaycolorfeature dsu_cryptoeng)
for i in "${!bins[@]}"; do
    bin=${bins[i]}
    payloads[$EXT/bin/$bin]="$DONOR/$bin"
    payloads[$EXT/etc/init/$bin.rc]="$stage/$bin.rc"
    if [[ -f $stage/$bin.xml ]]; then
        payloads[$EXT/etc/vintf/manifest/$bin.xml]="$stage/$bin.xml"
    fi
done

for path in "${!payloads[@]}"; do
    slot="$stage/file.${#verify[@]}"
    mkdir "$slot"
    expected_mode=0100644
    expected_uid=0
    expected_gid=0
    if info=$(lookup "$path"); then
        [[ $info == *'Type: regular'* ]] || die "Refusing to replace non-regular file: $path"
        expected_mode=010$(sed -n 's/.*Mode: *0*\([0-7]\{3,4\}\) .*/\1/p' <<<"$info")
        read -r expected_uid expected_gid < <(
            sed -n 's/.*User: *\([0-9]*\) *Group: *\([0-9]*\).*/\1 \2/p' <<<"$info"
        )
        attrs=$(debugfs -R "ea_list $path" "$image" 2>&1)
        while read -r attribute; do
            [[ -n $attribute ]] || continue
            debugfs -R "ea_get -f $slot/$attribute $path $attribute" "$image" >/dev/null 2>&1
            [[ -f $slot/$attribute ]] || die "Could not save xattr $attribute of $path"
        done < <(sed -n 's/^  \([^ ]\+\) ([0-9]\+).*/\1/p' <<<"$attrs")
        [[ -s $slot/security.selinux ]] || die "Missing source SELinux xattr: $path"
        printf 'rm %s\n' "$path" >>"$commands"
    else
        [[ -z ${payloads[$path]##$stage/*} || $path == "$EXT/bin/"* ]] ||
            die "Source file disappeared: $path"
        for required in "${changed[@]}"; do
            [[ $path != "$required" ]] || die "Required source file disappeared: $path"
        done
        label=system_file
        for i in "${!bins[@]}"; do
            if [[ $path == "$EXT/bin/${bins[i]}" ]]; then
                expected_mode=0100755
                expected_gid=2000
                label="${domains[i]}_exec"
            fi
        done
        printf 'u:object_r:%s:s0\0' "$label" >"$slot/security.selinux"
    fi
    if [[ $path == "$EXT/bin/"* && -n ${info:-} ]]; then
        die "Daemon destination unexpectedly exists: $path"
    fi
    {
        printf 'write %s %s\n' "${payloads[$path]}" "$path"
        printf 'sif %s mode %s\nsif %s uid %s\nsif %s gid %s\n' \
            "$path" "$expected_mode" "$path" "$expected_uid" "$path" "$expected_gid"
        for attribute in "$slot/"*; do
            printf 'ea_set -f %s %s %s\n' "$attribute" "$path" "${attribute##*/}"
        done
    } >>"$commands"
    verify+=("$path")
done

for path in /system/bin/dsu_klog /system/etc/init/dsu_logcat.rc; do
    if lookup "$path" >/dev/null; then
        printf 'rm %s\n' "$path" >>"$commands"
        removed+=("$path")
    fi
done

echo "== Remove obsolete v13 files, copy v14 and update ext4 =="
rm -rf -- /root/build/v13
rm -f -- "$OUT/system_v14_avb.img"
image_in_progress=true
cp --reflink=auto --sparse=always -- "$SRC" "$IMG"
image="$IMG"
debugfs -w -f "$commands" "$IMG" >"$stage/debugfs-write.log" 2>&1
for i in "${!verify[@]}"; do
    path=${verify[i]}
    dump "$path" "$stage/check"
    cmp "$stage/check" "${payloads[$path]}"
    rm -f -- "$stage/check"
    for attribute in "$stage/file.$i/"*; do
        debugfs -R "ea_get -f $stage/check $path ${attribute##*/}" "$IMG" >/dev/null 2>&1
        cmp "$stage/check" "$attribute"
        rm -f -- "$stage/check"
    done
done
for path in "${removed[@]}"; do
    if lookup "$path" >/dev/null; then die "Debug leftover: $path"; fi
done

echo "== Check ext4, sign v15 with the v14 AVB parameters and verify =="
if e2fsck -fy "$IMG"; then
    :
else
    status=$?
    [[ $status == 1 ]] || die "e2fsck repair failed ($status)"
fi
e2fsck -fn "$IMG"
image_in_progress=false

avb_in_progress=true
cp -- "$IMG" "$PENDING"
size=$(stat -c%s "$PENDING")
partition_size=$(( (size + 134217728 + 4095) / 4096 * 4096 ))
python3 "$OUT/avbtool.py" add_hashtree_footer --image "$PENDING" \
    --partition_size "$partition_size" --partition_name system \
    --key "$OUT/testkey_rsa2048.pem" --algorithm SHA256_RSA2048 \
    --hash_algorithm sha256 --do_not_generate_fec
python3 "$OUT/avbtool.py" verify_image --image "$PENDING" --key "$OUT/testkey_rsa2048.pem"
python3 "$OUT/avbtool.py" info_image --image "$PENDING"
mv -f -- "$PENDING" "$AVB"
avb_in_progress=false
stat -c '%n %s bytes' "$AVB"
md5sum "$AVB"
echo "V15_BUILD_OK"
