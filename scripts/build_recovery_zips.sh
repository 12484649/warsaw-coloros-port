#!/bin/bash
set -euo pipefail
export LC_ALL=C

# Builds two distinct recovery flashable ZIPs from an unpacked release directory:
#   1) MuneotOS-warsaw-<VER>-FIRST.zip  (full OS4.0.8.0 firmware + boot/init_boot/vendor_boot/dtbo/vbmeta + super.img.zst)
#   2) MuneotOS-warsaw-<VER>-UPDATE.zip (ONLY super.img.zst + helpers; preserves boot/init_boot/Root/data)
#
# Uses Python zipfile (ZIP_STORED, ZIP64 enabled) so no external zip CLI is required and >4GB super.img.zst works reliably.
# Usage: bash scripts/build_recovery_zips.sh [RELEASE_DIR] [VERSION] [OUT_DIR]

REPO="$(cd "$(dirname "$0")/.." && pwd)"
RELEASE_DIR="${1:-/mnt/e/museeee/Warsaw_ColorOS17_V1_Flash}"
VER="${2:-V2.0.0}"
OUT_DIR="${3:-$RELEASE_DIR/recovery_zips}"

UPD_FIRST="$REPO/release_scripts/META-INF/com/google/android/update-binary.first"
UPD_UPDATE="$REPO/release_scripts/META-INF/com/google/android/update-binary.update"
UPD_SCRIPT="$REPO/release_scripts/META-INF/com/google/android/updater-script"

die() { printf '%s\n' "$*" >&2; exit 1; }

command -v python3 >/dev/null || die "Missing python3"
for f in "$UPD_FIRST" "$UPD_UPDATE" "$UPD_SCRIPT" \
         "$RELEASE_DIR/images/super.img.zst" \
         "$RELEASE_DIR/bin/android/zstd" \
         "$RELEASE_DIR/bin/android/sparse2raw"; do
    test -s "$f" || die "Missing required input: $f"
done

mkdir -p "$OUT_DIR"

python3 - "$RELEASE_DIR" "$OUT_DIR" "$VER" "$UPD_FIRST" "$UPD_UPDATE" "$UPD_SCRIPT" <<'PY'
import sys, pathlib, zipfile

rel = pathlib.Path(sys.argv[1])
out_dir = pathlib.Path(sys.argv[2])
ver = sys.argv[3]
upd_first = pathlib.Path(sys.argv[4])
upd_update = pathlib.Path(sys.argv[5])
upd_script = pathlib.Path(sys.argv[6])

fw_imgs = [
    "abl.elf", "xbl_s.melf", "xbl_config.elf", "cpucp_dtbs.elf", "shrm.elf",
    "aop.mbn", "aop_devcfg.mbn", "tz.mbn", "devcfg.mbn", "featenabler.mbn",
    "hypvmperformance.mbn", "uefi.elf", "uefi_sec.mbn", "spu_service.mbn",
    "NON-HLOS.bin", "MODEM-FW.bin", "BTFM.bin", "idmanager.mbn", "dspso.bin",
    "keymint.mbn", "qupv3fw.elf", "multi_image.mbn", "multi_image_qti.mbn",
    "cpucp.elf", "pdp_cdb.elf", "sdi.mbn", "dcd.mbn", "pdp.elf",
    "XblRamdump.elf", "imagefv.elf", "pvmfw.img", "init_boot.img", "vendor_boot.img",
    "dtbo.img", "vm-bootsys.img", "boot.img", "recovery.img", "vbmeta.img", "vbmeta_system.img",
    "xbl_sc_test_mode.bin", "logfs_ufs_8mb.bin", "storsec.mbn", "tools.fv",
]

def add_file(zf, src, arc, mode=0o644):
    st = src.stat()
    zi = zipfile.ZipInfo(arc)
    zi.compress_type = zipfile.ZIP_STORED
    zi.create_system = 3  # Unix
    zi.external_attr = (0o100000 | mode) << 16
    with src.open("rb") as fin, zf.open(zi, "w", force_zip64=True) as fout:
        while True:
            buf = fin.read(16 * 1024 * 1024)
            if not buf:
                break
            fout.write(buf)

def build_one(mode_name, upd_bin):
    out_zip = out_dir / f"MuneotOS-warsaw-{ver}-{mode_name}.zip"
    if mode_name == "FIRST":
        for name in fw_imgs:
            p = rel / "images" / name
            if not p.is_file() or p.stat().st_size == 0:
                raise SystemExit(f"Missing firmware image: {p}")

    tmp_zip = out_zip.with_suffix(".zip.tmp")
    with zipfile.ZipFile(tmp_zip, "w", compression=zipfile.ZIP_STORED, allowZip64=True) as zf:
        add_file(zf, upd_bin, "META-INF/com/google/android/update-binary", 0o755)
        add_file(zf, upd_script, "META-INF/com/google/android/updater-script", 0o644)
        zi = zipfile.ZipInfo("META-INF/muneot_mode")
        zi.compress_type = zipfile.ZIP_STORED
        zi.create_system = 3
        zi.external_attr = (0o100000 | 0o644) << 16
        zf.writestr(zi, (mode_name + "\n").encode("utf-8"))

        add_file(zf, rel / "bin/android/zstd", "bin/android/zstd", 0o755)
        add_file(zf, rel / "bin/android/sparse2raw", "bin/android/sparse2raw", 0o755)
        add_file(zf, rel / "images/super.img.zst", "images/super.img.zst", 0o644)

        if mode_name == "FIRST":
            for name in fw_imgs:
                add_file(zf, rel / "images" / name, f"images/{name}", 0o644)

    tmp_zip.replace(out_zip)
    print(f"BUILT: {out_zip} ({out_zip.stat().st_size / (1024**3):.2f} GiB)")

build_one("FIRST", upd_first)
build_one("UPDATE", upd_update)
print("RECOVERY_ZIPS_OK")
PY
