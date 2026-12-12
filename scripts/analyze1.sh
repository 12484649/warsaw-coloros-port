#!/bin/bash
cd /mnt/e/museeee/reference_dada
mkdir -p out
for f in parts/*.img images/vbmeta.img images/vbmeta_system.img images/boot.img images/init_boot.img images/vendor_boot.img; do
  echo "== $f $(stat -c%s $f)"
  file $f
  python3 /mnt/e/museeee/avbtool.py info_image --image $f 2>&1 | head -30
done > out/avb_info.txt 2>&1
cat out/avb_info.txt
