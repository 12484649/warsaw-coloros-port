#!/bin/bash
# Build multi-partition DSU image set: ColorOS (Ace 6 PLQ110_17.0.1.200) for Redmi K90 Ultra (warsaw)
# Run from ace6_vm/ . Requires: erofs-utils (mkfs.erofs, fsck.erofs), python3, attr
set -euo pipefail
cd "$(dirname "$0")/.."   # ace6_vm/
SYS=extract/system
mkdir -p dsu ref

# 1. Reference extraction of system_ext/product (for file_contexts only; images shipped byte-identical)
[ -d ref/system_ext/etc ] || { mkdir -p ref/system_ext; fsck.erofs --extract=ref/system_ext images/system_ext.img; }
[ -d ref/product/etc ]    || { mkdir -p ref/product;    fsck.erofs --extract=ref/product    images/product.img; }

# 2. Embed my_* contents into system rootfs (warsaw fstab has no my_* mounts)
for p in my_stock my_product my_region my_bigball my_carrier my_engineering my_heytap my_manifest; do
  if [ -z "$(ls -A $SYS/$p 2>/dev/null)" ]; then
    echo "extract $p"
    fsck.erofs --extract=$SYS/$p images/$p.img
  fi
done
# my_company/my_preload/my_reserve: no donor partitions, left as empty mountpoint dirs

# 3. Host runtime tags files with user.hatch_tainted* xattrs (removal is EPERM).
#    Hide them from mkfs.erofs with an LD_PRELOAD listxattr filter (dsu/nohatch.c).
[ -f dsu/nohatch.so ] || gcc -shared -fPIC -o dsu/nohatch.so dsu/nohatch.c -ldl

# 4. Combined file_contexts: generic my_* -> system_file first (specific donor entries win by stem length),
#    then plat + system_ext + product contexts from donor.
{
  echo '/my_(stock|product|region|bigball|carrier|engineering|heytap|manifest|company|preload|reserve)(/.*)? u:object_r:system_file:s0'
  cat $SYS/system/etc/selinux/plat_file_contexts
  cat ref/system_ext/etc/selinux/system_ext_file_contexts
  cat ref/product/etc/selinux/product_file_contexts
} > dsu/combined_file_contexts.txt

# 5. Rebuild system EROFS (lz4 like stock; selinux labels from file_contexts; ownership/modes from extracted tree)
LD_PRELOAD=$PWD/dsu/nohatch.so mkfs.erofs -zlz4 --quiet --file-contexts=dsu/combined_file_contexts.txt -L system \
  dsu/system_dsu.img $SYS

# 6. Ship system_ext/product byte-identical to stock
cp -f images/system_ext.img dsu/system_ext.img
cp -f images/product.img    dsu/product.img

ls -lh dsu/*.img; md5sum dsu/*.img

# 7. Optional AVB variant: hashtree footer (AOSP testkey) in case first-stage init
#    insists on an AVBf footer on the DSU system partition. Keep both; try plain first.
if [ -f ../tools/avbtool.py ] && [ -f ../tools/testkey_rsa2048.pem ]; then
  cp -f dsu/system_dsu.img dsu/system_dsu_avb.img
  SZ=$(stat -c%s dsu/system_dsu_avb.img)
  PS=$(( (SZ + 134217728 + 4095) / 4096 * 4096 ))
  python3 ../tools/avbtool.py add_hashtree_footer --image dsu/system_dsu_avb.img \
    --partition_size $PS --partition_name system \
    --key ../tools/testkey_rsa2048.pem --algorithm SHA256_RSA2048 \
    --hash_algorithm sha256 --do_not_generate_fec
  ls -lh dsu/system_dsu_avb.img; md5sum dsu/system_dsu_avb.img
fi
