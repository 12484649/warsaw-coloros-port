#!/bin/bash
apt-get install -y lz4 >/dev/null 2>&1; echo apt_rc=$?
cd /mnt/e/museeee/reference_dada
mkdir -p out/vendor_rd && cd out/vendor_rd
lz4 -dc ../ramdisk/vendor_ramdisk 2>/dev/null | cpio -idm 2>/dev/null
find . -maxdepth 3 | head -80
echo "== fstab files"; ls -la first_stage_ramdisk/etc/ 2>/dev/null; ls etc/ 2>/dev/null
cat first_stage_ramdisk/fstab.qcom 2>/dev/null || cat fstab.qcom 2>/dev/null || find . -name 'fstab*' -exec echo {} \; -exec cat {} \;
