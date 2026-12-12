#!/bin/bash
cd /mnt/e/museeee/reference_dada
python3 -c "import zipfile; zipfile.ZipFile('/mnt/e/museeee/Xiaomi15_ColorOS17.0.0.107_V6.zip').extract('images/super.img.zst','.')"
echo extracted_super
ls -la images/super.img.zst
which zstd || apt-get install -y zstd
zstd -d -f images/super.img.zst -o super.img
ls -la super.img
