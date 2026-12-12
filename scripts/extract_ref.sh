#!/bin/bash
set -x
mkdir -p /mnt/e/museeee/reference_dada
cd /mnt/e/museeee/reference_dada
python3 - <<'PY'
import zipfile
z=zipfile.ZipFile('/mnt/e/museeee/Xiaomi15_ColorOS17.0.0.107_V6.zip')
for n in ['images/super.img.zst','images/boot.img','images/init_boot.img','images/vendor_boot.img','images/vbmeta.img','images/vbmeta_system.img','images/dtbo.img','Windows-Flash.bat']:
    z.extract(n,'.')
    print('extracted',n)
PY
which zstd || apt-get install -y zstd
zstd -d -f images/super.img.zst -o super.img
ls -la super.img
which lpunpack || apt-get install -y android-sdk-libsparse-utils || true
