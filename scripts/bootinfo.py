import struct
for name in ['boot','init_boot','vendor_boot']:
    d=open(f'/mnt/e/museeee/reference_dada/images/{name}.img','rb').read(8192)
    print(name,d[:8])
    if d[:8]==b'ANDROID!':
        ks,ka,rs,ra,ss,sa,tags,page,ver,osv=struct.unpack('<IIIIIIIIII',d[8:48])
        print(' kernel',ks,'ramdisk',rs,'second',ss,'page',page,'hdrver',ver)
        print(' cmdline',d[64:576].split(b'\0')[0])
        if ver>=3:
            ks,rs,osv,hdrsize=struct.unpack('<IIII',d[8:24])
            print(' v3+ kernel',ks,'ramdisk',rs,'hdrsize',hdrsize)
            print(' cmdline',d[44:44+1536].split(b'\0')[0])
    if d[:8]==b'VNDRBOOT':
        ver,page,kaddr,ramaddr,ramdisk_size=struct.unpack('<IIIII',d[8:28])
        print(' vendor_boot ver',ver,'page',page,'ramdisk',ramdisk_size)
        print(' cmdline',d[28:28+2048].split(b'\0')[0])
        print(' name',d[2076:2092])
        # v4: header 2128, vendor_ramdisk_table_size etc
        if ver>=4:
            hdrsize,dtb_size,dtb_addr,table_size,entry_num,entry_size,bootconfig_size=struct.unpack('<IIQIIII',d[2092:2128])
            print(' hdrsize',hdrsize,'dtb',dtb_size,'table',table_size,entry_num,entry_size,'bootconfig',bootconfig_size)
