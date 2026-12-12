#!/bin/bash
cd /mnt/e/museeee
mkdir -p donor_x
for p in system_ext product; do
  rm -rf donor_x/$p
  fsck.erofs --extract=donor_x/$p ace6/images/$p.img >/dev/null 2>&1; echo "$p extract rc=$?"
done
R=reference_dada/out
echo "== sysext init diff donor vs ref"; diff <(ls donor_x/system_ext/etc/init) <(ls $R/x/sysext_init)
echo "== product init diff"; diff <(ls donor_x/product/etc/init) <(ls $R/x/prod_init)
echo "== sysext prop diff"; diff donor_x/system_ext/etc/build.prop $R/props/system_ext_a_etc_build.prop | head -40
echo "== product prop diff"; diff donor_x/product/etc/build.prop $R/props/product_a_etc_build.prop | head -40
md5sum donor_x/system_ext/etc/selinux/system_ext_sepolicy.cil $R/x/sysext_selinux/system_ext_sepolicy.cil
echo "== sysext top diff"; diff <(ls donor_x/system_ext) <(ls reference_dada/out/top/system_ext_a)
echo "== product top diff"; diff <(ls donor_x/product) <(ls reference_dada/out/top/product_a)
