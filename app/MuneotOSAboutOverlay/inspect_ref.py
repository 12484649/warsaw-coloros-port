#!/usr/bin/env python3
import os, struct, subprocess, zipfile

os.makedirs("/tmp/chk_v34", exist_ok=True)
os.makedirs("/tmp/about_ref", exist_ok=True)
subprocess.run(["mount", "-o", "ro,loop", "/root/build/v34/v34.img", "/tmp/chk_v34"], stderr=subprocess.DEVNULL)
try:
    apk = "/tmp/chk_v34/system/system_ext/priv-app/Settings/Settings.apk"
    zf = zipfile.ZipFile(apk)
    targets = [
        "res/raw/about_device_easter_egg_video.mp4",
        "res/drawable/about_device_top_video_last_frame_17.webp",
        "res/drawable/about_device_top_video_placeholder_17.webp",
    ]
    for t in targets:
        data = zf.read(t)
        out = "/tmp/about_ref/" + os.path.basename(t)
        with open(out, "wb") as f:
            f.write(data)
        print(f"EXTRACTED: {t} ({len(data)} bytes)")
        if t.endswith(".webp"):
            # VP8X / VP8L / VP8 header dimension check
            hdr = data[:30]
            print("  WEBP chunk:", hdr[12:16])
            if hdr[12:16] == b"VP8X":
                w = 1 + int.from_bytes(hdr[24:27], "little")
                h = 1 + int.from_bytes(hdr[27:30], "little")
                print(f"  WEBP size: {w}x{h}")
            elif hdr[12:16] == b"VP8 ":
                w = struct.unpack("<H", hdr[26:28])[0] & 0x3FFF
                h = struct.unpack("<H", hdr[28:30])[0] & 0x3FFF
                print(f"  WEBP size: {w}x{h}")
            elif hdr[12:16] == b"VP8L":
                bits = struct.unpack("<I", hdr[21:25])[0]
                w = (bits & 0x3FFF) + 1
                h = ((bits >> 14) & 0x3FFF) + 1
                print(f"  WEBP size: {w}x{h}")
finally:
    subprocess.run(["umount", "/tmp/chk_v34"], stderr=subprocess.DEVNULL)
