#!/usr/bin/env python3
"""Patch OplusDisplayBrightnessExponentModel.getBacklightFromBrightness(F)F
in configs/coolapk_fixes/ltw/oplus-services.jar so brightness <= AOD_BRIGHTNESS
does NOT bypass col1 lookup with a raw linear pass-through.

Unique 1-of-1 match in classes.dex @ 0x4e6d3c:
  15 00 80 3f  const/high16 v0, 1.0f
  0f 00        return v0
  60 00 c7 6c  sget v0, OplusBrightnessConstants.AOD_BRIGHTNESS  <-- patch target (0x4e6d42)
  2e 00 03 00  cmpg-float v0, v3, v0
  3c 00 04 00  if-gtz v0, +4
  01 30        move v0, v3
  28 06        goto +6

Replacement at 0x4e6d42:
  12 00        const/4 v0, 0  (0.0f)
  00 00        nop
"""
from __future__ import annotations

import hashlib
import shutil
import struct
import sys
import zipfile
import zlib
from pathlib import Path

JAR_PATH = Path("/mnt/e/museeee/warsaw-coloros-port/configs/coolapk_fixes/ltw/oplus-services.jar")
BACKUP_PATH = Path(
    "/mnt/c/Users/36019/.gemini/antigravity/brain/87d0b4d5-099a-4179-8fd6-e02b110a203b/scratch/oplus-services.jar.bak_pre_aod_bypass"
)

FULL_ORIG = bytes.fromhex("1500803f0f006000c76c2e0003003c00040001302806")
PATCH_OFFSET_IN_SEQ = 6
TARGET_OFFSET = 0x4E6D3C
OLD_INSN = bytes.fromhex("6000c76c")
NEW_INSN = bytes.fromhex("12000000")
FULL_PATCHED = FULL_ORIG[:PATCH_OFFSET_IN_SEQ] + NEW_INSN + FULL_ORIG[PATCH_OFFSET_IN_SEQ + 4 :]


def fix_dex_headers(dex: bytearray) -> None:
    sha1 = hashlib.sha1(dex[32:]).digest()
    dex[12:32] = sha1
    adler = zlib.adler32(dex[12:]) & 0xFFFFFFFF
    dex[8:12] = struct.pack("<I", adler)


def verify_dex_headers(dex: bytes) -> None:
    expected_sha1 = hashlib.sha1(dex[32:]).digest()
    actual_sha1 = dex[12:32]
    assert actual_sha1 == expected_sha1, "DEX SHA-1 mismatch"
    expected_adler = zlib.adler32(dex[12:]) & 0xFFFFFFFF
    (actual_adler,) = struct.unpack("<I", dex[8:12])
    assert actual_adler == expected_adler, f"DEX Adler-32 mismatch: {actual_adler:#x} != {expected_adler:#x}"


def main() -> int:
    if not JAR_PATH.is_file():
        print(f"ERROR: missing {JAR_PATH}", file=sys.stderr)
        return 1

    BACKUP_PATH.parent.mkdir(parents=True, exist_ok=True)
    if not BACKUP_PATH.exists():
        shutil.copy2(JAR_PATH, BACKUP_PATH)
        print(f"Backed up original JAR -> {BACKUP_PATH} ({BACKUP_PATH.stat().st_size} B)")
    else:
        print(f"Backup already exists -> {BACKUP_PATH} ({BACKUP_PATH.stat().st_size} B)")

    orig_sha256 = hashlib.sha256(JAR_PATH.read_bytes()).hexdigest()
    print(f"Input JAR SHA-256: {orig_sha256}")

    tmp_jar = JAR_PATH.with_suffix(".jar.tmp")
    with zipfile.ZipFile(JAR_PATH, "r") as zin:
        dex_raw = zin.read("classes.dex")
        count = dex_raw.count(FULL_ORIG)
        if count != 1:
            raise AssertionError(f"Expected exactly 1 match for FULL_ORIG, found {count}")
        pos = dex_raw.find(FULL_ORIG)
        assert pos == TARGET_OFFSET, f"Match offset {pos:#x} != expected {TARGET_OFFSET:#x}"
        assert dex_raw[pos + PATCH_OFFSET_IN_SEQ : pos + PATCH_OFFSET_IN_SEQ + 4] == OLD_INSN

        dex = bytearray(dex_raw)
        dex[pos + PATCH_OFFSET_IN_SEQ : pos + PATCH_OFFSET_IN_SEQ + 4] = NEW_INSN
        fix_dex_headers(dex)
        verify_dex_headers(dex)
        print(
            f"Patched classes.dex @ {pos + PATCH_OFFSET_IN_SEQ:#x}: "
            f"{OLD_INSN.hex()} -> {NEW_INSN.hex()} (SHA-1 & Adler-32 updated)"
        )

        with zipfile.ZipFile(tmp_jar, "w") as zout:
            for item in zin.infolist():
                zi = zipfile.ZipInfo(filename=item.filename, date_time=item.date_time)
                zi.compress_type = item.compress_type
                zi.external_attr = item.external_attr
                zi.internal_attr = item.internal_attr
                zi.create_system = item.create_system
                zi.flag_bits = item.flag_bits
                zi.extra = item.extra
                zi.comment = item.comment
                data = bytes(dex) if item.filename == "classes.dex" else zin.read(item.filename)
                zout.writestr(zi, data, compress_type=item.compress_type)

    shutil.move(str(tmp_jar), str(JAR_PATH))

    # Full verification of output JAR
    with zipfile.ZipFile(JAR_PATH, "r") as zchk:
        bad = zchk.testzip()
        assert bad is None, f"testzip() failed on {bad}"
        chk_dex = zchk.read("classes.dex")
        verify_dex_headers(chk_dex)
        assert chk_dex.count(FULL_ORIG) == 0, "Original sequence still present"
        assert chk_dex.count(FULL_PATCHED) == 1, "Patched sequence count != 1"
        assert chk_dex.find(FULL_PATCHED) == TARGET_OFFSET

    new_sha256 = hashlib.sha256(JAR_PATH.read_bytes()).hexdigest()
    print(f"Verified output JAR SHA-256: {new_sha256}")
    print("PATCH_AOD_BYPASS_OK")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
