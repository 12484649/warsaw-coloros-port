#!/bin/bash
cd /mnt/e/museeee/reference_dada
mkdir -p out/y
for spec in "system_a /init.environ.rc init_environ" "system_a /system/etc/linker.config.pb linker_pb" "system_a /my_product/build.prop my_product_prop" "system_a /my_stock/build.prop my_stock_prop" "system_a /my_manifest/build.prop my_manifest_prop" "odm_a /bin odm_bin" "vendor_a /etc/linker.config.pb vendor_linker_pb"; do
  set -- $spec
  rm -rf out/y/$3
  fsck.erofs --path=$2 --extract=out/y/$3 parts/$1.img >/dev/null 2>&1 && echo "OK $3" || echo "FAIL $3"
done
echo "== init.environ.rc"; cat out/y/init_environ
echo "== my_product prop head"; head -80 out/y/my_product_prop
echo "== odm bin"; ls out/y/odm_bin
tar czf out_y.tgz out/y
ls -la out_y.tgz
