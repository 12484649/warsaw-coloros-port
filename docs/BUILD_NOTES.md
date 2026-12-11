# DSU image set v1 — ColorOS (Ace 6) on Redmi K90 Ultra (warsaw)

Built 2026-12-11 on Linux VM. Donor: OnePlus Ace 6 PLQ110_17.0.1.200(CN01),
ColorOS 17 / Android 17 (SDK 37), build CP2A.260605.016, security patch 2026-11-01.
Target: warsaw, HyperOS 4 / Android 17, same build id, slot _a, bootloader unlocked.
Reproduce: `./dsu/build_dsu.sh` from `ace6_vm/` (needs erofs-utils, gcc;
avbtool.py + testkey_rsa2048.pem in `../tools/` for the AVB variant).

## Outputs (ace6_vm/dsu/)

| file | bytes | md5 | notes |
|---|---|---|---|
| system_dsu.img | 7,813,488,640 | 1f7d9738b7db54ffabce5cfb6ab46b42 | rebuilt EROFS (lz4), donor system + embedded my_* |
| system_dsu_avb.img | 7,947,706,368 | 29f3f1e522cf30c8ffef9b636548173c | same + AVB hashtree footer (testkey) |
| system_ext.img | 932,556,800 | f522fdde2abbd9eba767273f3900dd09 | byte-identical to stock payload image |
| product.img | 168,960,000 | 3725c1210136e15128c7658b3c882bf2 | byte-identical to stock payload image |

Total DSU payload ≈ 8.9 GB (+ 8 GB sandbox userdata). Phone /data free ≈151 GB.

## Design

Multi-partition DSU (officially supported since Android 11): first-stage init
detects installed DSU partitions and temporarily replaces the on-device ones.
`system` via `gsi_tool install`, `system_ext`/`product` via
`gsi_tool create-partition`. warsaw kernel/vendor/odm stay untouched.

my_* partitions have no fstab entries on warsaw, so their contents are embedded
in the rebuilt system rootfs: /my_stock (7.1 GB extracted), /my_product (1.8 GB),
/my_region, /my_manifest, /my_bigball, /my_carrier, /my_engineering, /my_heytap.
my_company/my_preload/my_reserve have no donor partitions — left as empty dirs.

No skip_mount.cfg: that file is only for single-image flattening (system_ext/
product merged into system with symlinks). Here system_ext/product are real DSU
partitions, so first-stage init should mount them normally. If boot logs show
init skipping/failing those mounts, revisit.

## SELinux contexts

fsck.erofs extraction does NOT preserve security.selinux xattrs on this host
(verified with getfattr; only host `user.hatch_tainted*` tags present, removal
EPERM — hidden from mkfs.erofs via LD_PRELOAD listxattr filter, dsu/nohatch.c;
verified absent from final image). Ownership/modes ARE preserved from extraction.

Labels therefore come from `--file-contexts dsu/combined_file_contexts.txt` =
generic my_* rule + donor plat_file_contexts + system_ext_file_contexts +
product_file_contexts. Coverage:
- / and /system/**: donor plat contexts (init_exec, system_file, system_lib_file, …)
- /my_*/**: `u:object_r:system_file:s0` by default, except donor-specific
  entries that win by stem length (e.g. /my_manifest/build.prop and
  /my_product/etc/project_info.txt -> vendor_file, product_overlay -> system_file).
  Original my_* labels (likely oplus vendor/odm types) are NOT available and
  those types may not exist in warsaw's compiled policy, so system_file is the
  safe common denominator. Risk: oplus daemons/apps expecting vendor_file or
  oplus-specific types under /my_* may hit SELinux denials; check dmesg/logcat
  `avc: denied` on first boot and refine per-path.
- system_ext/product images keep their stock labels byte-identical.

Policy note: donor plat/system_ext/product CIL will be compiled against warsaw
vendor policy at boot (precompiled policy hash mismatch). oplus types referenced
by donor CIL but defined only in donor vendor/odm CIL can break policy compile —
top boot risk. Mitigation if needed: trim CIL / add stub type definitions, or
boot with SELinux permissive for bring-up only.

## build.prop

No changes in v1. system/build.prop keeps donor identity
(ro.product.system.device=ossi, brand/manufacturer=oplus, qssi fingerprint).
No ro.sf.lcd_density in donor system/system_ext/product props (it lives in
vendor/odm on both devices), so warsaw vendor density applies; Ace 6 panel
1272x2800 vs warsaw 1280x2772 are close enough for a boot test. Refresh-rate
props likewise vendor-side. Revisit after first boot (display cutout/density,
oplus feature props, fingerprint spoofing for apps).

## AVB

Stock donor system/system_ext/product images carry AVB hashtree footers.
system_ext/product keep theirs. Rebuilt system has two variants:
- system_dsu.img: no footer. Try first (bootloader unlocked; DSU standalone
  images are normally accepted when verified boot is disabled/unlocked).
- system_dsu_avb.img: `avbtool add_hashtree_footer --partition_name system
  --algorithm SHA256_RSA2048 --hash_algorithm sha256 --do_not_generate_fec
  --key testkey_rsa2048.pem --partition_size 7947706368` (image + 128 MiB).
  Use if first-stage init demands an AVBf footer / dm-verity table on
  system_gsi (observed on some OEMs). Note gsi_tool partition size must equal
  the exact file size so the footer sits at the end of the block device.
If neither boots and logs point at vbmeta, next step is flashing a
verification-disabled vbmeta (reversible with the 官改包 vbmeta) — not done here.

## Install commands (on phone, via adb; images pushed to /sdcard/dsu/ first)

Sizes must match exact file sizes. Order: install system first (creates DSU),
then create-partition for system_ext/product, then enable + reboot.
`gsi_tool` needs root shell (adb root or su). --no-reboot keeps control.

```sh
# sizes (bytes): system 7813488640 (avb variant 7947706368),
#                system_ext 932556800, product 168960000
adb push system_dsu.img system_ext.img product.img /sdcard/dsu/
adb shell
su   # or: adb root beforehand
gsi_tool install --userdata-size 8589934592 --install-dir /data/gsi/dsu \
  --gsi-size 7813488640 --no-reboot < /sdcard/dsu/system_dsu.img
gsi_tool create-partition --install-dir /data/gsi/dsu \
  --partition-name system_ext --size 932556800 < /sdcard/dsu/system_ext.img
gsi_tool create-partition --install-dir /data/gsi/dsu \
  --partition-name product --size 168960000 < /sdcard/dsu/product.img
gsi_tool enable --install-dir /data/gsi/dsu
reboot
```

Discard / return to HyperOS: reboot normally (DSU boot is one-shot unless
made sticky), then `gsi_tool disable --install-dir /data/gsi/dsu` /
discard from the DSU notification. Verify exact gsi_tool subcommands with
`gsi_tool --help` on device before running (flag spelling varies by build).

## Open risks / next steps

1. SELinux policy compile (donor CIL vs warsaw vendor policy) — likely first failure.
2. Missing donor odm content (1.9 GB in payload, not extracted): oplus HAL
   services/configs in odm will be absent; expect missing-service errors.
3. VINTF manifest/matrix mismatch (donor framework vs warsaw vendor HALs).
4. my_* labels = system_file (see above); oplus init .rc files referencing
   /my_* paths, oplus HAL stubs may be needed.
5. Fan, ultrasonic fingerprint, camera, D2 chip, Bose tuning: hardware
   adaptation stage, not in v1.
6. Before first DSU boot: verify `fastboot getvar unlocked`, charge >60%,
   ideally one known-good GSI DSU run to validate the DSU path itself.
