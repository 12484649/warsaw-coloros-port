#!/bin/bash
set -euo pipefail
export LC_ALL=C

REPO=/mnt/e/museeee/warsaw-coloros-port
STOCK_ROM="/mnt/e/museeee/K90U 4.0.11.0[862DE]"
BASE=/root/build/release_base
STOCK_PARTS="$BASE/stock_parts"
OUT_PARTS="$BASE/coloros_parts"
V34_IMG=/root/build/v34/v34.img
RELEASE_DIR="/mnt/e/museeee/Warsaw_ColorOS17_V1_Flash"

# K90U (warsaw) physical super partition size = 11,274,289,152 bytes (10.50 GiB)
SUPER_SIZE=11274289152
GROUP_MAX=11265900544

die() { printf '%s\n' "$*" >&2; exit 1; }

for f in "$V34_IMG" "$REPO/scripts/lpmake.py" "$REPO/scripts/lpunpack.py" \
         "$STOCK_PARTS/odm_a.img" "$STOCK_PARTS/vendor_a.img" \
         "$STOCK_PARTS/vendor_dlkm_a.img" "$STOCK_PARTS/system_dlkm_a.img" \
         "$STOCK_PARTS/mi_product_a.img"; do
    test -s "$f" || die "Missing required input: $f"
done

mkdir -p "$OUT_PARTS" "$RELEASE_DIR/images" "$RELEASE_DIR/bin"
STAGE=$(mktemp -d "$BASE/stage.XXXXXX")
MNT="$STAGE/v34_mnt"
mkdir -p "$MNT"

cleanup() {
    mountpoint -q "$MNT" 2>/dev/null && umount "$MNT" || true
    rm -rf -- "$STAGE"
}
trap cleanup EXIT

echo "== [1/6] Mount verified v34.img & split into system / system_ext / product trees (preserving xattrs) =="
mount -o ro,loop "$V34_IMG" "$MNT"

mkdir -p "$STAGE/system_root" "$STAGE/system_ext_root" "$STAGE/product_root" "$STAGE/mi_ext_empty"

echo "  Copying system_ext (removing crash-looping dpmserviceapp)..."
cp -a "$MNT/system/system_ext/." "$STAGE/system_ext_root/"
rm -rf "$STAGE/system_ext_root/priv-app/dpmserviceapp"
echo "  Copying product..."
cp -a "$MNT/system/product/." "$STAGE/product_root/"
echo "  Copying system root (excluding product, system_ext, and /my_stock/del-app bloatware)..."
# Copy top-level entries cleanly
for item in "$MNT"/*; do
    base=$(basename "$item")
    if [ "$base" = "lost+found" ] || [ "$base" = "product" ] || [ "$base" = "system_ext" ]; then
        continue
    elif [ "$base" = "system" ]; then
        mkdir -p "$STAGE/system_root/system"
        chmod 0755 "$STAGE/system_root/system"
        for sub in "$item"/*; do
            sbase=$(basename "$sub")
            if [ "$sbase" = "system_ext" ] || [ "$sbase" = "product" ]; then
                # Standard AOSP dynamic-partition layout: /system/product -> /product, /system/system_ext -> /system_ext
                ln -s "/$sbase" "$STAGE/system_root/system/$sbase"
            else
                cp -a "$sub" "$STAGE/system_root/system/"
            fi
        done
    elif [ "$base" = "my_stock" ]; then
        mkdir -p "$STAGE/system_root/my_stock"
        chmod 0755 "$STAGE/system_root/my_stock"
        for sub in "$item"/*; do
            sbase=$(basename "$sub")
            if [ "$sbase" = "del-app" ]; then
                mkdir -p "$STAGE/system_root/my_stock/del-app"
                chmod 0755 "$STAGE/system_root/my_stock/del-app"
                continue
            fi
            cp -a "$sub" "$STAGE/system_root/my_stock/"
        done
    else
        cp -a "$item" "$STAGE/system_root/"
    fi
done

# Explicitly apply required SELinux labels on all newly created root/system/mountpoint directories (fail fast if setfattr fails!)
command -v setfattr >/dev/null || die "Missing setfattr (install attr package)"
setfattr -n security.selinux -v "u:object_r:rootfs:s0" "$STAGE/system_root"
setfattr -n security.selinux -v "u:object_r:system_file:s0" "$STAGE/system_root/system"
setfattr -n security.selinux -v "u:object_r:system_file:s0" "$STAGE/system_root/my_stock"
setfattr -n security.selinux -v "u:object_r:system_file:s0" "$STAGE/system_root/my_stock/del-app"
setfattr -n security.selinux -v "u:object_r:system_file:s0" "$STAGE/mi_ext_empty"

# Create real top-level mountpoint directories required by warsaw vendor_boot fstab.qcom
for mp in product system_ext mi_ext mi_product cust mipatch opconfig opcust; do
    rm -rf "$STAGE/system_root/$mp"
    mkdir -p "$STAGE/system_root/$mp"
    chmod 0755 "$STAGE/system_root/$mp"
    setfattr -n security.selinux -v "u:object_r:rootfs:s0" "$STAGE/system_root/$mp"
done

umount "$MNT"

echo "== [2/6] Remove DSU-only skip_mount.cfg entries & set model/marketname to Redmi K90 Ultra =="
for cfg in "$STAGE/system_root/system/etc/init/config/skip_mount.cfg" \
           "$STAGE/system_root/system/etc/init/hw/skip_mount.cfg" \
           "$STAGE/system_root/etc/init/config/skip_mount.cfg"; do
    if [ -f "$cfg" ]; then
        sed -i '/^\/product$/d; /^\/system_ext$/d' "$cfg"
        echo "  Cleaned DSU skip_mount entries in $cfg"
    fi
done

python3 - "$STAGE/system_root" "$STAGE/system_ext_root" "$STAGE/product_root" <<'PY'
import sys, re
from pathlib import Path

roots = [Path(p) for p in sys.argv[1:]]
prop_files = [
    roots[0] / "my_manifest/build.prop",
    roots[0] / "my_product/build.prop",
    roots[0] / "system/build.prop",
    roots[1] / "etc/build.prop",
    roots[2] / "etc/build.prop",
]
pat = re.compile(
    r'^(ro\.product(?:\.[a-z_]+)?\.model|ro\.vendor\.oplus\.market\.name|ro\.oplus\.market\.name|ro\.vendor\.oplus\.market\.enname)=.*$',
    re.M,
)
for pf in prop_files:
    if not pf.is_file():
        continue
    txt = pf.read_text(encoding="utf-8", errors="ignore")
    new_txt, n = pat.subn(r'\1=Redmi K90 Ultra', txt)
    if pf == roots[0] / "my_manifest/build.prop":
        for k in ("ro.product.model", "ro.vendor.oplus.market.name", "ro.oplus.market.name"):
            if not re.search(rf'^{re.escape(k)}=', new_txt, re.M):
                new_txt += f"\n{k}=Redmi K90 Ultra\n"
                n += 1
    if n > 0:
        pf.write_text(new_txt, encoding="utf-8", newline="\n")
        print(f"  Updated {n} model/marketname props in {pf.name}")
PY

echo "== [3/6] Pack EROFS images (lz4hc,9, preserving all UID/GID/mode/security.selinux xattrs) =="
mkfs.erofs -zlz4hc,9 -T 1230768000 --mount-point=/ "$OUT_PARTS/system_a.img" "$STAGE/system_root"
mkfs.erofs -zlz4hc,9 -T 1230768000 --mount-point=/system_ext "$OUT_PARTS/system_ext_a.img" "$STAGE/system_ext_root"
mkfs.erofs -zlz4hc,9 -T 1230768000 --mount-point=/product "$OUT_PARTS/product_a.img" "$STAGE/product_root"
mkfs.erofs -zlz4hc,9 -T 1230768000 --mount-point=/mi_ext "$OUT_PARTS/mi_ext_a.img" "$STAGE/mi_ext_empty"
ls -lh "$OUT_PARTS/"

echo "== [3.5/6] Verify critical SELinux xattrs inside packed system_a.img =="
CHK_MNT="$STAGE/chk_sys_mnt"
mkdir -p "$CHK_MNT"
mount -t erofs -o ro,loop "$OUT_PARTS/system_a.img" "$CHK_MNT"
for check_pair in \
    ".:u:object_r:rootfs:s0" \
    "system:u:object_r:system_file:s0" \
    "my_stock:u:object_r:system_file:s0" \
    "product:u:object_r:rootfs:s0" \
    "system_ext:u:object_r:rootfs:s0" \
    "system/bin/init:u:object_r:init_exec:s0"; do
    rel="${check_pair%%:*}"
    exp="${check_pair#*:}"
    got=$(getfattr --only-values -n security.selinux "$CHK_MNT/$rel" 2>/dev/null | tr -d '\0')
    echo "  xattr /$rel = $got (expected $exp)"
    [ "$got" = "$exp" ] || { umount "$CHK_MNT"; die "SELinux label mismatch on /$rel: got '$got' expected '$exp'"; }
done
umount "$CHK_MNT"
echo "EROFS SELINUX XATTR VERIFY OK!"

echo "== [4/6] Assemble Virtual A/B super.img with lpmake.py =="
RAW_SUPER="$BASE/super_raw.img"
python3 "$REPO/scripts/lpmake.py" \
    --device-size "$SUPER_SIZE" \
    --metadata-size 65536 \
    --metadata-slots 3 \
    --block-size 4096 \
    --alignment 1048576 \
    --group-a-max "$GROUP_MAX" \
    --group-b-max "$GROUP_MAX" \
    --virtual-ab \
    --part "odm_a:1:$STOCK_PARTS/odm_a.img" \
    --part "system_a:1:$OUT_PARTS/system_a.img" \
    --part "system_dlkm_a:1:$STOCK_PARTS/system_dlkm_a.img" \
    --part "system_ext_a:1:$OUT_PARTS/system_ext_a.img" \
    --part "product_a:1:$OUT_PARTS/product_a.img" \
    --part "mi_ext_a:1:$OUT_PARTS/mi_ext_a.img" \
    --part "vendor_a:1:$STOCK_PARTS/vendor_a.img" \
    --part "vendor_dlkm_a:1:$STOCK_PARTS/vendor_dlkm_a.img" \
    --part "mi_product_a:1:$STOCK_PARTS/mi_product_a.img" \
    --part "odm_b:2" \
    --part "system_b:2" \
    --part "system_dlkm_b:2" \
    --part "system_ext_b:2" \
    --part "product_b:2" \
    --part "mi_ext_b:2" \
    --part "vendor_b:2" \
    --part "vendor_dlkm_b:2" \
    --part "mi_product_b:2" \
    -o "$RAW_SUPER"

echo "== [5/6] Verify assembled super.img metadata with lpunpack.py =="
VERIFY_DIR="$STAGE/verify_unpack"
python3 "$REPO/scripts/lpunpack.py" "$RAW_SUPER" "$VERIFY_DIR" | grep -E "geo magic|hdr magic|group |PART |DONE "
for p in system_a system_ext_a product_a odm_a vendor_a; do
    test -s "$VERIFY_DIR/${p}.img" || die "Verify failed: missing ${p}.img"
done
echo "LPUNPACK VERIFY OK!"

echo "== [6/6] Convert to sparse & compress super.img.zst inside WSL ext4, then export safely to E: =="
SPARSE_SUPER="$BASE/super_sparse.img"
ZST_WSL="$BASE/super.img.zst"
img2simg "$RAW_SUPER" "$SPARSE_SUPER"
rm -f "$RAW_SUPER"
zstd -T4 -3 --force "$SPARSE_SUPER" -o "$ZST_WSL"
rm -f "$SPARSE_SUPER"
sync
echo 3 > /proc/sys/vm/drop_caches
dd if="$ZST_WSL" of="$RELEASE_DIR/images/super.img.zst" bs=16M status=none
rm -f "$ZST_WSL"

cp -a "$STOCK_ROM/images/vbmeta.img" "$RELEASE_DIR/images/vbmeta.img"
cp -a "$STOCK_ROM/images/vbmeta_system.img" "$RELEASE_DIR/images/vbmeta_system.img"
cp -a "$STOCK_ROM/images/boot.img" "$RELEASE_DIR/images/boot.img"
cp -a "$STOCK_ROM/images/init_boot.img" "$RELEASE_DIR/images/init_boot.img"
if [ ! -f "$RELEASE_DIR/bin/windows/fastboot.exe" ]; then
    cp -a "$STOCK_ROM/bin/." "$RELEASE_DIR/bin/"
fi
if [ -d "$STOCK_ROM/windows-driver(驱动)" ] && [ ! -d "$RELEASE_DIR/windows-driver(驱动)" ]; then
    cp -a "$STOCK_ROM/windows-driver(驱动)" "$RELEASE_DIR/"
fi

ls -lh "$RELEASE_DIR/images/"
echo "RELEASE_ROM_BUILD_OK"
