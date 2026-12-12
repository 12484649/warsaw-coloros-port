import struct
d=open('/mnt/e/museeee/reference_dada/images/vendor_boot.img','rb').read()
page=4096
ramdisk_size=struct.unpack('<I',d[24:28])[0]
# v4 header fields after name[16] at 2076: header_size, dtb_size, dtb_addr, table_size, entry_num, entry_size, bootconfig_size
vals=struct.unpack_from('<IIQIIII',d,2096)
print('hdr fields',vals)
header_size,dtb_size=vals[0],vals[1]
table_size,entry_num,entry_size=vals[3],vals[4],vals[5]
ram_off=page
dtb_off=ram_off+ramdisk_size
table_off=dtb_off+dtb_size
print('ramdisk',ram_off,ramdisk_size,'dtb',dtb_off,dtb_size,'table',table_off)
for i in range(entry_num):
    e=d[table_off+i*entry_size:table_off+(i+1)*entry_size]
    size,offset,typ=struct.unpack('<III',e[:12])
    name=e[12:44].split(b'\0')[0]
    print(i,name,size,offset,typ)
    open(f'/mnt/e/museeee/reference_dada/out/ramdisk/vendor_frag{i}_{name.decode()}','wb').write(d[ram_off+offset:ram_off+offset+size])
