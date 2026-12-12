#!/bin/bash
cd /mnt/e/museeee/reference_dada
for p in /my_stock /my_region /my_product/build.prop /odm /product /system_ext /vendor /system/etc/init/hw/init.rc; do
  fsck.erofs --path=$p parts/system_a.img >/dev/null 2>&1 && echo "system $p EXISTS" || echo "system $p NO"
done
echo "== odm etc sizes"; du -sh out/top/odm_a/etc/* 2>/dev/null | sort -rh | head -20
echo "== odm lib64 count"; ls out/top/odm_a/lib64 | wc -l; ls out/top/odm_a/lib64 | head -30
echo "== vendor etc sizes"; du -sh out/top/vendor_a/etc/* 2>/dev/null | sort -rh | head
