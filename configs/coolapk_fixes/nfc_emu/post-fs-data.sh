#!/system/bin/sh
MODDIR=${0%/*}
# Run before vendor.nfc_hal_service starts so the bind-mounted config is picked up cleanly.
sh "$MODDIR/muneot_nfc.sh" boot >/dev/null 2>&1 || true
