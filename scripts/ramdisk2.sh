#!/bin/bash
cd /mnt/e/museeee/reference_dada
which lz4 unlz4 busybox
lz4 -dc out/ramdisk/init_ramdisk 2>&1 | head -c 200; echo
python3 -c "import lz4; print('py-lz4 ok')" 2>&1
