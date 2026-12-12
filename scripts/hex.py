f=open('/mnt/e/museeee/reference_dada/super.img','rb')
for off in [0,4096,8192,12288,16384,20480,65536]:
    f.seek(off); d=f.read(64)
    print(off,d[:4],d.hex())
