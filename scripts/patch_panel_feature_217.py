import argparse
import hashlib
import struct
from pathlib import Path

SOURCE_SHA256 = "29efd16158b7592dc0ec3387198633d25876952f7f483b4300c2acdff3602e2c"
EXPECTED_OUT_SHA256 = "54ed981b070154065ce811e3c6343488fbb105277d7b97ae8193f93d4ff159c1"

# ELF file offset, original ARM64 instruction, replacement instruction.
# Makes getDisplayPanelFeatureValue(feature=217/0xD9) return [0x0E] (SmoothTransition|Panoramic|PanoramicAllDay).
PATCH = (
    (0x2108C, 0xB40001B6, 0xB4000216),  # Empty vector skips the store.
    (0x210A8, 0xD503201F, 0xB9401BB8),  # Reload the original feature ID.
    (0x210BC, 0xB9000017, 0x7103671F),  # cmp w24, #217
    (0x210C0, 0xF85C83B7, 0x528001C8),  # mov w8, #14
    (0x210C4, 0x910063A8, 0x1A970117),  # csel w23, w8, w23, eq
    (0x210C8, 0x9400DE67, 0xB9000017),  # str w23, [x0]
    # Repack the original logging setup in place.
    (0x210CC, 0xF10002DF, 0xF85C83B7),
    (0x210D0, 0x90FFFF01, 0x910063A8),
    (0x210D4, 0x9110DC21, 0x100314C9),
    (0x210D8, 0xA900A7E8, 0xF10002DF),
    (0x210DC, 0xD100A3A9, 0x70F01AC1),
    (0x210E0, 0xD503201F, 0xA900A7E8),
    (0x210E4, 0x1004F288, 0xD100A3A9),
    (0x210E8, 0x9A9703EA, 0x1004F268),
    (0x210EC, 0xA901A3E9, 0x9A9703EA),
    (0x210F0, 0x9100E3E8, 0xA901A3E9),
    (0x210F4, 0xD503201F, 0x9100E3E8),
)


def patch(original: bytes) -> bytes:
    if hashlib.sha256(original).hexdigest() != SOURCE_SHA256:
        raise ValueError("Unexpected SHA-256. This patch targets one exact ELF.")

    patched = bytearray(original)
    for offset, expected, replacement in PATCH:
        actual, = struct.unpack_from("<I", original, offset)
        if actual != expected:
            raise ValueError(f"Unexpected instruction at file offset {offset:#x}")
        struct.pack_into("<I", patched, offset, replacement)
    result = bytes(patched)
    if hashlib.sha256(result).hexdigest() != EXPECTED_OUT_SHA256:
        raise ValueError("Unexpected output SHA-256 after patching.")
    return result


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()

    args.output.parent.mkdir(parents=True, exist_ok=True)
    result = patch(args.source.read_bytes())
    args.output.write_bytes(result)
    print(f"PATCH_OK SHA-256 {hashlib.sha256(result).hexdigest()}  {args.output}")


if __name__ == "__main__":
    main()
