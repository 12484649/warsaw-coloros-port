#!/bin/bash
cd /mnt/e/museeee/reference_dada
lz4 -dc out/ramdisk/vendor_ramdisk > out/ramdisk/vendor.cpio 2>/dev/null; echo rc=$?; ls -la out/ramdisk/vendor.cpio
head -c 200 out/ramdisk/vendor.cpio; echo
python3 - <<'PY'
d=open('out/ramdisk/vendor.cpio','rb').read()
print(len(d))
# find fstab strings
import re
for m in re.finditer(rb'fstab[^\0]{0,40}',d):
    print(m.start(),m.group()[:60])
    if m.start()>2000000: break
PY
