#!/bin/bash
cd /mnt/e/museeee/reference_dada
mkdir -p out/x
extract() { # img path name
  rm -rf out/x/$3
  fsck.erofs --path=$2 --extract=out/x/$3 parts/$1.img >/dev/null 2>&1 && echo "OK $3" || echo "FAIL $3"
}
extract system_a /system/etc/init sys_init
extract system_a /system/etc/selinux sys_selinux
extract system_a /system/etc/vintf sys_vintf
extract system_ext_a /etc/init sysext_init
extract system_ext_a /etc/selinux sysext_selinux
extract product_a /etc/init prod_init
extract vendor_a /etc/init vendor_init
extract vendor_a /etc/selinux vendor_selinux
extract vendor_a /etc/vintf vendor_vintf
extract odm_a /etc/init odm_init
extract odm_a /etc/selinux odm_selinux
extract odm_a /etc/vintf odm_vintf
for d in out/x/*/; do echo "== $d"; find $d -maxdepth 2 | head -80; done
