import zipfile,os
os.makedirs('/mnt/e/museeee/reference_dada',exist_ok=True)
z=zipfile.ZipFile('/mnt/e/museeee/Xiaomi15_ColorOS17.0.0.107_V6.zip')
for n in ['images/boot.img','images/init_boot.img','images/vendor_boot.img','images/vbmeta.img','images/vbmeta_system.img','images/dtbo.img','Windows-Flash.bat']:
    z.extract(n,'/mnt/e/museeee/reference_dada'); print(n,flush=True)
