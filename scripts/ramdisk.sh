#!/bin/bash
cd /mnt/e/museeee/reference_dada
mkdir -p out/ramdisk
python3 - <<'PY'
d=open('images/init_boot.img','rb').read()
open('out/ramdisk/init_ramdisk','wb').write(d[4096:4096+2588279])
d=open('images/vendor_boot.img','rb').read()
open('out/ramdisk/vendor_ramdisk','wb').write(d[4096:4096+37122089])
PY
file out/ramdisk/*
for f in out/ramdisk/init_ramdisk out/ramdisk/vendor_ramdisk; do
  echo "== $f"
  (lz4 -dc $f 2>/dev/null || zstd -dc $f 2>/dev/null || gzip -dc $f 2>/dev/null || cat $f) | cpio -t 2>/dev/null | head -60
done
