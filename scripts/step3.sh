#!/bin/bash
cd /mnt/e/museeee/reference_dada
zstd -d -f --progress images/super.img.zst -o super.img
ls -la super.img
