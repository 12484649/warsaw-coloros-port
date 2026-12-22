#!/system/bin/sh
if grep -q " /odm/etc/libnfc-nxp.conf " /proc/mounts 2>/dev/null; then
    umount /odm/etc/libnfc-nxp.conf 2>/dev/null || umount -l /odm/etc/libnfc-nxp.conf 2>/dev/null || true
fi
rm -rf /data/adb/muneot_nfc
