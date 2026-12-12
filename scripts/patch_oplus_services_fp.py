#!/usr/bin/env python3
"""Patch FingerprintServiceProviderExtImpl.getEnrollmentTotalTimes(I)I in oplus-services.jar
to return 20 immediately instead of querying OPLUS binder transaction 1019 (which fails with -74
on Xiaomi mfp-daemon and yields total=0, blocking NewFingerEnrollActivity from ever completing).
"""
from __future__ import annotations

import hashlib
import struct
import sys
import zlib
from pathlib import Path

TARGET_CLASS = b"Lcom/android/server/biometrics/sensors/fingerprint/aidl/FingerprintServiceProviderExtImpl;"
TARGET_METHOD = b"getEnrollmentTotalTimes"
TARGET_SHORTY = b"II"  # (I)I
RETURN_TOTAL = 20


def read_uleb128(buf: bytes, off: int) -> tuple[int, int]:
    val = 0
    shift = 0
    while True:
        b = buf[off]
        off += 1
        val |= (b & 0x7F) << shift
        if (b & 0x80) == 0:
            return val, off
        shift += 7


def get_string(buf: bytes, str_ids_off: int, idx: int) -> bytes:
    data_off = struct.unpack_from("<I", buf, str_ids_off + idx * 4)[0]
    _, pos = read_uleb128(buf, data_off)
    end = buf.index(0, pos)
    return buf[pos:end]


def patch_dex(data: bytes) -> bytes:
    if data[:4] != b"dex\n":
        raise ValueError("Not a DEX file")

    str_ids_size, str_ids_off = struct.unpack_from("<II", data, 56)
    type_ids_size, type_ids_off = struct.unpack_from("<II", data, 64)
    proto_ids_size, proto_ids_off = struct.unpack_from("<II", data, 72)
    method_ids_size, method_ids_off = struct.unpack_from("<II", data, 88)
    class_defs_size, class_defs_off = struct.unpack_from("<II", data, 96)

    def type_desc(type_idx: int) -> bytes:
        sidx = struct.unpack_from("<I", data, type_ids_off + type_idx * 4)[0]
        return get_string(data, str_ids_off, sidx)

    def proto_shorty(proto_idx: int) -> bytes:
        sidx = struct.unpack_from("<I", data, proto_ids_off + proto_idx * 12)[0]
        return get_string(data, str_ids_off, sidx)

    # Locate target class_def
    class_data_off = None
    for i in range(class_defs_size):
        base = class_defs_off + i * 32
        c_idx = struct.unpack_from("<I", data, base)[0]
        if type_desc(c_idx) == TARGET_CLASS:
            class_data_off = struct.unpack_from("<I", data, base + 24)[0]
            break

    if not class_data_off:
        raise ValueError(f"Class not found: {TARGET_CLASS.decode()}")

    # Parse class_data_item
    off = class_data_off
    static_fields, off = read_uleb128(data, off)
    instance_fields, off = read_uleb128(data, off)
    direct_methods, off = read_uleb128(data, off)
    virtual_methods, off = read_uleb128(data, off)

    for _ in range(static_fields + instance_fields):
        _, off = read_uleb128(data, off)
        _, off = read_uleb128(data, off)

    target_code_off = None
    for count in (direct_methods, virtual_methods):
        midx = 0
        for _ in range(count):
            diff, off = read_uleb128(data, off)
            _, off = read_uleb128(data, off)
            code_off, off = read_uleb128(data, off)
            midx += diff
            _, proto_idx, name_idx = struct.unpack_from("<HHI", data, method_ids_off + midx * 8)
            if get_string(data, str_ids_off, name_idx) == TARGET_METHOD and proto_shorty(proto_idx) == TARGET_SHORTY:
                target_code_off = code_off
                break
        if target_code_off is not None:
            break

    if not target_code_off:
        raise ValueError(f"Method {TARGET_METHOD.decode()}(I)I not found in {TARGET_CLASS.decode()}")

    regs_size, ins_size, outs_size, tries_size, debug_off, insns_size = struct.unpack_from(
        "<HHHHII", data, target_code_off
    )
    if regs_size < 1 or insns_size < 3:
        raise ValueError(f"Unexpected code_item: regs={regs_size}, insns={insns_size}")

    insns_off = target_code_off + 16
    out = bytearray(data)

    # Clear tries_size and debug_info_off so ART verifier sees a clean 3-unit method body
    struct.pack_into("<H", out, target_code_off + 6, 0)
    struct.pack_into("<I", out, target_code_off + 8, 0)

    # const/16 v0, 20 (0x0013, 0x0014); return v0 (0x000f); pad remaining units with nop (0x0000)
    struct.pack_into("<HHH", out, insns_off, 0x0013, RETURN_TOTAL, 0x000F)
    for u in range(3, insns_size):
        struct.pack_into("<H", out, insns_off + u * 2, 0x0000)

    # Recompute SHA-1 signature [12..32) over [32..) and Adler-32 checksum [8..12) over [12..)
    sha1 = hashlib.sha1(out[32:]).digest()
    out[12:32] = sha1
    adler = zlib.adler32(out[12:]) & 0xFFFFFFFF
    struct.pack_into("<I", out, 8, adler)

    print(
        f"Patched {TARGET_CLASS.decode()}->{TARGET_METHOD.decode()}(I)I "
        f"@ code_off=0x{target_code_off:x} (insns_off=0x{insns_off:x}, "
        f"regs={regs_size}, old_tries={tries_size}, insns={insns_size}) -> return {RETURN_TOTAL}"
    )
    return bytes(out)


def verify_dex(patched: bytes) -> None:
    if hashlib.sha1(patched[32:]).digest() != patched[12:32]:
        raise ValueError("SHA-1 verification failed")
    if (zlib.adler32(patched[12:]) & 0xFFFFFFFF) != struct.unpack_from("<I", patched, 8)[0]:
        raise ValueError("Adler-32 verification failed")
    print("Verify oplus-services classes.dex checksums: OK")


def main() -> None:
    if len(sys.argv) != 3:
        sys.exit(f"Usage: {sys.argv[0]} <in.dex> <out.dex>")
    in_path, out_path = Path(sys.argv[1]), Path(sys.argv[2])
    patched = patch_dex(in_path.read_bytes())
    verify_dex(patched)
    out_path.write_bytes(patched)
    print(f"Wrote {out_path} ({len(patched):,} bytes)")


if __name__ == "__main__":
    main()
