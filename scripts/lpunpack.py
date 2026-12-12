import struct, sys, os
# LP metadata: geometry at 4096, header at 8192 (primary)
path=sys.argv[1]; outdir=sys.argv[2]
os.makedirs(outdir,exist_ok=True)
f=open(path,'rb')
f.seek(4096); geo=f.read(52)
magic,struct_size,checksum,metadata_max_size,metadata_slot_count,logical_block_size=struct.unpack('<I I 32s I I I',geo[:52])
print('geo magic',hex(magic),'metadata_max',metadata_max_size,'slots',metadata_slot_count,'lbs',logical_block_size)
f.seek(12288); hdr=f.read(256)
(magic,major,minor,header_size,header_checksum,tables_size,tables_checksum,
 part_off,part_num,part_entry_size, ext_off,ext_num,ext_entry_size,
 grp_off,grp_num,grp_entry_size, blk_off,blk_num,blk_entry_size)=struct.unpack('<I H H I 32s I 32s I I I I I I I I I I I I',hdr[:128])
print('hdr magic',hex(magic),'ver',major,minor,'tables_size',tables_size)
print('partitions',part_num,'extents',ext_num,'groups',grp_num,'blockdev',blk_num)
tables_start=12288+header_size
def read_table(off,num,esz):
    f.seek(tables_start+off); return [f.read(esz) for _ in range(num)]
parts=read_table(part_off,part_num,part_entry_size)
exts=read_table(ext_off,ext_num,ext_entry_size)
grps=read_table(grp_off,grp_num,grp_entry_size)
for g in grps:
    name=g[:36].split(b'\0')[0].decode(); flags,maxsize=struct.unpack('<I Q',g[36:48])
    print('group',name,'max',maxsize)
ext_list=[]
for e in exts:
    num_sectors,target_type,target_data,target_source=struct.unpack('<Q I Q I',e[:24])
    ext_list.append((num_sectors,target_type,target_data,target_source))
for p in parts:
    name=p[:36].split(b'\0')[0].decode()
    attrs,first_ext,num_ext,group_idx=struct.unpack('<I I I I',p[36:52])
    total=sum(ext_list[first_ext+i][0] for i in range(num_ext))*512
    print('PART',name,'attrs',attrs,'extents',num_ext,'size',total,'group',group_idx)
    out=open(os.path.join(outdir,name+'.img'),'wb')
    written=0
    for i in range(num_ext):
        num_sectors,target_type,target_data,target_source=ext_list[first_ext+i]
        nbytes=num_sectors*512
        if target_type==0: # linear
            f.seek(target_data*512)
            remaining=nbytes
            while remaining>0:
                chunk=f.read(min(64*1024*1024,remaining))
                if not chunk: break
                out.write(chunk); remaining-=len(chunk); written+=len(chunk)
                if written%(512*1024*1024)<64*1024*1024:
                    print(name,written,flush=True)
        else:
            out.write(b'\0'*nbytes); written+=nbytes
    out.close()
    print('DONE',name,written,flush=True)
