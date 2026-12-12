import zipfile,shutil,os,sys
z=zipfile.ZipFile('/mnt/e/museeee/Xiaomi15_ColorOS17.0.0.107_V6.zip')
src=z.open('images/super.img.zst')
dst=open('/mnt/e/museeee/reference_dada/images/super.img.zst','wb')
total=0
while True:
    chunk=src.read(64*1024*1024)
    if not chunk: break
    dst.write(chunk); total+=len(chunk)
    print(total,flush=True)
dst.close(); print('DONE',total,flush=True)
