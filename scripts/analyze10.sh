#!/bin/bash
cd /mnt/e/museeee/reference_dada
echo "== odm bin hw"; ls out/top/odm_a/bin/hw 2>/dev/null
echo "== system apex count"; ls out/top/system_a/apex 2>/dev/null | wc -l
echo "== sysext apex"; ls out/top/system_ext_a/apex
echo "== vendor bin oplus"; ls out/top/vendor_a/bin | grep -i oplus; ls out/top/vendor_a/bin/hw | grep -i oplus
echo "== odm etc init oplus count"; ls out/x/odm_init | grep -ci oplus
echo "== system etc mifod"; ls out/top/system_a/system/etc/mifod 2>/dev/null || fsck.erofs --path=/system/etc/mifod --extract=out/y/mifod parts/system_a.img >/dev/null 2>&1 && ls -la out/y/mifod
