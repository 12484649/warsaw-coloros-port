#!/bin/bash
cd /mnt/e/museeee/reference_dada
mkdir -p out/props
for p in system_a system_ext_a product_a vendor_a odm_a; do
  for path in /build.prop /system/build.prop /etc/build.prop; do
    fsck.erofs --path=$path --extract=out/props/${p}$(echo $path|tr / _) parts/$p.img 2>/dev/null && echo "$p $path OK"
  done
done
ls -la out/props/
for f in out/props/*; do echo "== $f"; cat "$f" 2>/dev/null | head -60; done
