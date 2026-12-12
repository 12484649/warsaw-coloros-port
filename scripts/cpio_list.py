d=open('/mnt/e/museeee/reference_dada/out/ramdisk/vendor.cpio','rb').read()
off=0; count=0
while off+110<=len(d):
    hdr=d[off:off+110]
    if hdr[:6] not in (b'070701',b'070702'):
        print('bad at',off,hdr[:20]); break
    f=[int(hdr[6+i*8:14+i*8],16) for i in range(13)]
    namesize,filesize=f[11],f[6]
    name=d[off+110:off+110+namesize-1].decode(errors='replace')
    data_off=(off+110+namesize+3)&~3
    if count<40 or 'fstab' in name or 'prop' in name:
        print(name,filesize)
    if 'fstab' in name and filesize>0:
        print(d[data_off:data_off+filesize].decode(errors='replace'))
    if name=='TRAILER!!!': break
    count+=1
    off=(data_off+filesize+3)&~3
print('total',count)
