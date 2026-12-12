#!/usr/bin/env python3
"""Pure-Python AOSP-compliant LP metadata (v10.2) Virtual A/B super.img builder.
Produces a raw super.img matching Android liblp (geometry + primary/backup headers & tables
with SHA-256 checksums) and verifies alignment & bounds before writing.
"""
from __future__ import annotations

import argparse
import hashlib
import os
import struct
import sys
from pathlib import Path

LP_METADATA_GEOMETRY_MAGIC = 0x616C4467
LP_METADATA_GEOMETRY_SIZE = 4096
LP_METADATA_HEADER_MAGIC = 0x414C5030
LP_METADATA_MAJOR_VERSION = 10
LP_METADATA_MINOR_VERSION = 2
LP_METADATA_HEADER_SIZE = 256  # v10.2 header size
LP_SECTOR_SIZE = 512

LP_HEADER_FLAG_VIRTUAL_AB_DEVICE = 0x1
LP_PARTITION_ATTR_NONE = 0x0
LP_GROUP_FLAG_NONE = 0x0
LP_TARGET_TYPE_LINEAR = 0


def align_up(val: int, align: int) -> int:
    return (val + align - 1) // align * align


def pack_name(name: str) -> bytes:
    raw = name.encode("ascii")
    if len(raw) > 35:
        raise ValueError(f"Name too long: {name}")
    return raw.ljust(36, b"\x00")


def build_geometry(metadata_max_size: int, slot_count: int, logical_block_size: int) -> bytes:
    # struct LpMetadataGeometry (52 bytes): magic, struct_size, checksum[32], max_size, slot_count, lbs
    struct_size = 52
    pre = struct.pack(
        "<II32sIII",
        LP_METADATA_GEOMETRY_MAGIC,
        struct_size,
        b"\x00" * 32,
        metadata_max_size,
        slot_count,
        logical_block_size,
    )
    ck = hashlib.sha256(pre).digest()
    geo = struct.pack(
        "<II32sIII",
        LP_METADATA_GEOMETRY_MAGIC,
        struct_size,
        ck,
        metadata_max_size,
        slot_count,
        logical_block_size,
    )
    return geo.ljust(LP_METADATA_GEOMETRY_SIZE, b"\x00")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--device-size", type=int, required=True)
    ap.add_argument("--metadata-size", type=int, default=65536)
    ap.add_argument("--metadata-slots", type=int, default=3)
    ap.add_argument("--block-size", type=int, default=4096)
    ap.add_argument("--alignment", type=int, default=1048576)
    ap.add_argument("--group-a-max", type=int, required=True)
    ap.add_argument("--group-b-max", type=int, required=True)
    ap.add_argument("--virtual-ab", action="store_true")
    ap.add_argument("--part", action="append", default=[], help="name:group_idx[:img_path]")
    ap.add_argument("-o", "--output", required=True)
    args = ap.parse_args()

    meta_area = 4096 + 2 * LP_METADATA_GEOMETRY_SIZE + 2 * args.metadata_size * args.metadata_slots
    first_usable_byte = align_up(meta_area, args.alignment)
    first_logical_sector = first_usable_byte // LP_SECTOR_SIZE

    # Parse partitions
    part_entries: list[bytes] = []
    extent_entries: list[bytes] = []
    write_plan: list[tuple[int, Path, int]] = []  # (byte_offset, path, padded_size)

    cur_byte = first_usable_byte
    group_totals = {0: 0, 1: 0, 2: 0}

    for spec in args.part:
        fields = spec.split(":", 2)
        pname = fields[0]
        gidx = int(fields[1])
        img_path = Path(fields[2]) if len(fields) == 3 and fields[2] else None

        if img_path is not None:
            raw_size = img_path.stat().st_size
            if raw_size == 0:
                part_entries.append(struct.pack("<36sIIII", pack_name(pname), LP_PARTITION_ATTR_NONE, 0, 0, gidx))
                continue
            padded_size = align_up(raw_size, args.block_size)
            cur_byte = align_up(cur_byte, args.alignment)
            start_sector = cur_byte // LP_SECTOR_SIZE
            num_sectors = padded_size // LP_SECTOR_SIZE
            first_ext = len(extent_entries)
            extent_entries.append(struct.pack("<QIQI", num_sectors, LP_TARGET_TYPE_LINEAR, start_sector, 0))
            part_entries.append(struct.pack("<36sIIII", pack_name(pname), LP_PARTITION_ATTR_NONE, first_ext, 1, gidx))
            write_plan.append((cur_byte, img_path, padded_size))
            cur_byte += padded_size
            group_totals[gidx] = group_totals.get(gidx, 0) + padded_size
        else:
            part_entries.append(struct.pack("<36sIIII", pack_name(pname), LP_PARTITION_ATTR_NONE, 0, 0, gidx))

    if cur_byte > args.device_size:
        raise SystemExit(f"ERROR: super overflow! need {cur_byte:,} B > device_size {args.device_size:,} B")
    if group_totals[1] > args.group_a_max:
        raise SystemExit(f"ERROR: group A overflow! need {group_totals[1]:,} B > max {args.group_a_max:,} B")

    print(f"Group A used: {group_totals[1]:,} / {args.group_a_max:,} B ({group_totals[1]/1024/1024:.1f} MiB)")
    print(f"Super used:   {cur_byte:,} / {args.device_size:,} B ({cur_byte/1024/1024:.1f} MiB)")

    # Groups table (48 bytes each: name[36], flags u32, maximum_size u64)
    group_entries = [
        struct.pack("<36sIQ", pack_name("default"), LP_GROUP_FLAG_NONE, 0),
        struct.pack("<36sIQ", pack_name("qti_dynamic_partitions_a"), LP_GROUP_FLAG_NONE, args.group_a_max),
        struct.pack("<36sIQ", pack_name("qti_dynamic_partitions_b"), LP_GROUP_FLAG_NONE, args.group_b_max),
    ]

    # BlockDevices table (64 bytes each: first_logical_sector u64, alignment u32, alignment_offset u32,
    # size u64, partition_name[36], flags u32)
    bdev_entries = [
        struct.pack(
            "<QIIQ36sI",
            first_logical_sector,
            args.alignment,
            0,
            args.device_size,
            pack_name("super"),
            0,
        )
    ]

    parts_blob = b"".join(part_entries)
    exts_blob = b"".join(extent_entries)
    grps_blob = b"".join(group_entries)
    bdev_blob = b"".join(bdev_entries)

    part_off = 0
    ext_off = part_off + len(parts_blob)
    grp_off = ext_off + len(exts_blob)
    bdev_off = grp_off + len(grps_blob)
    tables = parts_blob + exts_blob + grps_blob + bdev_blob
    tables_checksum = hashlib.sha256(tables).digest()

    if LP_METADATA_HEADER_SIZE + len(tables) > args.metadata_size:
        raise SystemExit("ERROR: LP metadata exceeds metadata_size")

    flags = LP_HEADER_FLAG_VIRTUAL_AB_DEVICE if args.virtual_ab else 0

    def pack_header(ck: bytes) -> bytes:
        base = struct.pack(
            "<IHHI32sI32sIIIIIIIIIIII",
            LP_METADATA_HEADER_MAGIC,
            LP_METADATA_MAJOR_VERSION,
            LP_METADATA_MINOR_VERSION,
            LP_METADATA_HEADER_SIZE,
            ck,
            len(tables),
            tables_checksum,
            part_off, len(part_entries), 52,
            ext_off, len(extent_entries), 24,
            grp_off, len(group_entries), 48,
            bdev_off, len(bdev_entries), 64,
        )
        # v10.2 extra field: flags (u32) at offset 128, rest zero up to 256
        return base + struct.pack("<I", flags) + b"\x00" * (LP_METADATA_HEADER_SIZE - len(base) - 4)

    hdr_zero = pack_header(b"\x00" * 32)
    hdr = pack_header(hashlib.sha256(hdr_zero).digest())
    meta_slot = (hdr + tables).ljust(args.metadata_size, b"\x00")
    geo = build_geometry(args.metadata_size, args.metadata_slots, args.block_size)

    out_path = Path(args.output)
    with open(out_path, "wb") as f:
        # Allocate logical file size (sparse on ext4)
        f.truncate(args.device_size)
        # Primary + backup geometry at 4096 and 8192
        f.seek(4096)
        f.write(geo)
        f.write(geo)
        # Primary metadata slots (12288 ..) + backup metadata slots
        for _ in range(args.metadata_slots * 2):
            f.write(meta_slot)
        # Write partition payloads
        for offset, img_path, padded_size in write_plan:
            print(f"  Writing {img_path.name} ({padded_size/1024/1024:.1f} MiB) @ 0x{offset:x}...", flush=True)
            f.seek(offset)
            with open(img_path, "rb") as src:
                while True:
                    chunk = src.read(16 * 1024 * 1024)
                    if not chunk:
                        break
                    f.write(chunk)

    print(f"LPMAKE_OK: {out_path} ({os.path.getsize(out_path):,} bytes)")


if __name__ == "__main__":
    main()
