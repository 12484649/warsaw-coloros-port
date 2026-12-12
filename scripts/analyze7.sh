#!/bin/bash
cd /mnt/e/museeee/reference_dada/out/top
echo "== system root"; ls -la system_a
echo "== system my_* sizes"; du -sh system_a/my_* 2>/dev/null
echo "== system my_product top"; ls system_a/my_product 2>/dev/null | head -30
echo "== odm top sizes"; du -sh odm_a/* 2>/dev/null
echo "== odm app"; ls odm_a/app 2>/dev/null | head -50
echo "== vendor odm link"; ls -la vendor_a/odm vendor_a/odm_dlkm 2>/dev/null
echo "== vendor etc fstab"; ls vendor_a/etc/fstab* odm_a/etc/fstab* 2>/dev/null; cat vendor_a/etc/fstab.* 2>/dev/null | head -60
