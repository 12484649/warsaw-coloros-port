#!/bin/bash
cd /mnt/e/museeee/reference_dada
timeout 30 fsck.erofs -d6 --path=/system/etc/init parts/system_a.img 2>&1 | head -50
