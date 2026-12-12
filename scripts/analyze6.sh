#!/bin/bash
cd /mnt/e/museeee/reference_dada
mkdir -p out/top
for p in system_a odm_a vendor_a system_ext_a product_a; do
  rm -rf out/top/$p
  fsck.erofs --path=/ --extract=out/top/$p parts/$p.img >/dev/null 2>&1 &
done
wait
for p in system_a odm_a vendor_a system_ext_a product_a; do echo "== $p"; ls -la out/top/$p 2>/dev/null | head -40; done
