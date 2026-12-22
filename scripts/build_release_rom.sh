#!/bin/bash
set -euo pipefail
export LC_ALL=C

REPO=/mnt/e/museeee/warsaw-coloros-port
STOCK_ROM="/mnt/e/museeee/K90U 4.0.11.0[862DE]"
BASE=/root/build/release_base
STOCK_PARTS="$BASE/stock_parts"
OUT_PARTS="$BASE/coloros_parts"
V34_IMG=/root/build/v34/v34.img
RELEASE_DIR="/mnt/e/museeee/Warsaw_ColorOS17_V1_Flash"

# K90U (warsaw) physical super partition size = 11,274,289,152 bytes (10.50 GiB)
SUPER_SIZE=11274289152
GROUP_MAX=11265900544

die() { printf '%s\n' "$*" >&2; exit 1; }

for f in "$V34_IMG" "$REPO/scripts/lpmake.py" "$REPO/scripts/lpunpack.py" \
         "$STOCK_PARTS/odm_a.img" "$STOCK_PARTS/vendor_a.img" \
         "$STOCK_PARTS/vendor_dlkm_a.img" "$STOCK_PARTS/system_dlkm_a.img" \
         "$STOCK_PARTS/mi_product_a.img"; do
    test -s "$f" || die "Missing required input: $f"
done

mkdir -p "$OUT_PARTS" "$RELEASE_DIR/images" "$RELEASE_DIR/bin"
STAGE=$(mktemp -d "$BASE/stage.XXXXXX")
MNT="$STAGE/v34_mnt"
mkdir -p "$MNT"

cleanup() {
    mountpoint -q "$MNT" 2>/dev/null && umount "$MNT" || true
    rm -rf -- "$STAGE"
}
trap cleanup EXIT

echo "== [1/6] Mount verified v34.img & split into system / system_ext / product trees (preserving xattrs) =="
mount -o ro,loop "$V34_IMG" "$MNT"

mkdir -p "$STAGE/system_root" "$STAGE/system_ext_root" "$STAGE/product_root" "$STAGE/mi_ext_empty"

echo "  Copying system_ext (removing crash-looping dpmserviceapp & legacy DsuFanControl/dsu_fand)..."
cp -a "$MNT/system/system_ext/." "$STAGE/system_ext_root/"
rm -rf "$STAGE/system_ext_root/priv-app/dpmserviceapp" \
       "$STAGE/system_ext_root/app/DsuFanControl" \
       "$STAGE/system_ext_root/bin/dsu_fand" \
       "$STAGE/system_ext_root/etc/init/dsu_fand.rc"
echo "  Copying product..."
cp -a "$MNT/system/product/." "$STAGE/product_root/"
echo "  Copying system root (excluding product, system_ext, and /my_stock/del-app bloatware)..."
# Copy top-level entries cleanly
for item in "$MNT"/*; do
    base=$(basename "$item")
    if [ "$base" = "lost+found" ] || [ "$base" = "product" ] || [ "$base" = "system_ext" ]; then
        continue
    elif [ "$base" = "system" ]; then
        mkdir -p "$STAGE/system_root/system"
        chmod 0755 "$STAGE/system_root/system"
        for sub in "$item"/*; do
            sbase=$(basename "$sub")
            if [ "$sbase" = "system_ext" ] || [ "$sbase" = "product" ]; then
                # Standard AOSP dynamic-partition layout: /system/product -> /product, /system/system_ext -> /system_ext
                ln -s "/$sbase" "$STAGE/system_root/system/$sbase"
                setfattr -h -n security.selinux -v "u:object_r:system_file:s0" "$STAGE/system_root/system/$sbase"
            else
                cp -a "$sub" "$STAGE/system_root/system/"
            fi
        done
    elif [ "$base" = "my_stock" ]; then
        mkdir -p "$STAGE/system_root/my_stock"
        chmod 0755 "$STAGE/system_root/my_stock"
        for sub in "$item"/*; do
            sbase=$(basename "$sub")
            if [ "$sbase" = "del-app" ]; then
                mkdir -p "$STAGE/system_root/my_stock/del-app"
                chmod 0755 "$STAGE/system_root/my_stock/del-app"
                continue
            fi
            cp -a "$sub" "$STAGE/system_root/my_stock/"
        done
    else
        cp -a "$item" "$STAGE/system_root/"
    fi
done

# Explicitly apply required SELinux labels on all newly created root/system/mountpoint directories (fail fast if setfattr fails!)
command -v setfattr >/dev/null || die "Missing setfattr (install attr package)"
setfattr -n security.selinux -v "u:object_r:rootfs:s0" "$STAGE/system_root"
setfattr -n security.selinux -v "u:object_r:system_file:s0" "$STAGE/system_root/system"
setfattr -n security.selinux -v "u:object_r:system_file:s0" "$STAGE/system_root/my_stock"
setfattr -n security.selinux -v "u:object_r:system_file:s0" "$STAGE/system_root/my_stock/del-app"
setfattr -n security.selinux -v "u:object_r:system_file:s0" "$STAGE/mi_ext_empty"

# Create real top-level mountpoint directories required by warsaw vendor_boot fstab.qcom
for mp in product system_ext mi_ext mi_product cust mipatch opconfig opcust; do
    rm -rf "$STAGE/system_root/$mp"
    mkdir -p "$STAGE/system_root/$mp"
    chmod 0755 "$STAGE/system_root/$mp"
    setfattr -n security.selinux -v "u:object_r:rootfs:s0" "$STAGE/system_root/$mp"
done

umount "$MNT"

echo "== [2/6] Remove DSU-only skip_mount.cfg entries & set model=PLQ110 / market=OnePlus Ace 6 / V2.0.0 =="
for cfg in "$STAGE/system_root/system/etc/init/config/skip_mount.cfg" \
           "$STAGE/system_root/system/etc/init/hw/skip_mount.cfg" \
           "$STAGE/system_root/etc/init/config/skip_mount.cfg"; do
    if [ -f "$cfg" ]; then
        sed -i '/^\/product$/d; /^\/system_ext$/d' "$cfg"
        echo "  Cleaned DSU skip_mount entries in $cfg"
    fi
done

python3 - "$STAGE/system_root" "$STAGE/system_ext_root" "$STAGE/product_root" <<'PY'
import sys, re
from pathlib import Path

roots = [Path(p) for p in sys.argv[1:]]
prop_files = [
    roots[0] / "my_manifest/build.prop",
    roots[0] / "my_product/build.prop",
    roots[0] / "system/build.prop",
    roots[1] / "etc/build.prop",
    roots[2] / "etc/build.prop",
]
pat_model = re.compile(r'^(ro\.product(?:\.[a-z_]+)?\.model)=.*$', re.M)
pat_mkt_cn = re.compile(
    r'^(ro\.vendor\.oplus\.market\.name|ro\.oplus\.market\.name|ro\.product(?:\.[a-z_]+)?\.marketname)=.*$',
    re.M,
)
pat_mkt_en = re.compile(r'^(ro\.vendor\.oplus\.market\.enname)=.*$', re.M)
pat_disp = re.compile(
    r'^(ro\.build\.display\.id\.show|ro\.build\.display\.id)=.*$',
    re.M,
)
for pf in prop_files:
    if not pf.is_file():
        continue
    txt = pf.read_text(encoding="utf-8", errors="ignore")
    new_txt, n1 = pat_model.subn(r'\1=PLQ110', txt)
    new_txt, n4 = pat_mkt_cn.subn(r'\1=一加 Ace 6', new_txt)
    new_txt, n4e = pat_mkt_en.subn(r'\1=OnePlus Ace 6', new_txt)
    new_txt, n5 = pat_disp.subn(r'\1=MuneotOS V2.0.0', new_txt)
    n = n1 + n4 + n4e + n5
    if pf == roots[0] / "my_manifest/build.prop":
        ensure = [
            ("ro.product.model", "PLQ110"),
            ("ro.vendor.oplus.market.name", "一加 Ace 6"),
            ("ro.oplus.market.name", "一加 Ace 6"),
            ("ro.vendor.oplus.market.enname", "OnePlus Ace 6"),
            ("ro.build.display.id.show", "MuneotOS V2.0.0"),
            ("ro.build.display.id", "MuneotOS V2.0.0"),
            ("ro.soc.model", "SM8750"),
            ("ro.product.cpuinfo", "SM8750"),
            ("ro.product.oplus.cpuinfo", "SM8750"),
        ]
        for k, v in ensure:
            if not re.search(rf'^{re.escape(k)}=', new_txt, re.M):
                new_txt += f"\n{k}={v}\n"
                n += 1
    if pf == roots[0] / "system/build.prop":
        if re.search(r'^ro\.oplus\.display\.aod\.brightness=', new_txt, re.M):
            new_txt = re.sub(r'^ro\.oplus\.display\.aod\.brightness=.*$', 'ro.oplus.display.aod.brightness=3800', new_txt, flags=re.M)
        else:
            new_txt += "\nro.oplus.display.aod.brightness=3800\n"
        n += 1
    if pf == roots[0] / "my_product/build.prop":
        bt_props = [
            ("persist.bluetooth.a2dp_aac_abr.enable", "true"),
            ("persist.vendor.bluetooth.3rd.lhdcv5.support", "true"),
            ("persist.oplus.a2dp_small_volume", "true"),
            ("ro.oplus.audio.support.a2dp_lea_delay_optimize", "true"),
            ("ro.bluetooth.a2dp_offload.supported", "true"),
            ("persist.bluetooth.a2dp_offload.disabled", "false"),
            ("persist.bluetooth.a2dp_offload.cap", "sbc-aac-aptx-aptxhd-ldac-lhdc"),
            ("persist.vendor.qcom.bluetooth.a2dp_offload_cap", "sbc-aptx-aptxtws-aptxhd-aac-ldac-lhdcv5"),
            ("persist.vendor.qcom.bluetooth.a2dp_offload_codec_extensibility", "false"),
            ("ro.oplus.audio.support.low_latency_game_effect", "false"),
            ("ro.oplus.audio.support.low_latency_game_effect.show_ui", "false"),
            ("ro.oplus.audio.game_low_latency", "false"),
            ("ro.oplus.audio.support.low_latency_game", "false"),
            ("ro.oplus.audio.effect.type", "none"),
            ("persist.dbg.ims_volte_enable", "1"),
            ("persist.dbg.volte_avail_ovr", "1"),
            ("persist.dbg.vt_avail_ovr", "1"),
            ("persist.dbg.wfc_avail_ovr", "1"),
            ("persist.dbg.allow_ims_off", "0"),
            ("persist.radio.volte.dan_support", "true"),
            ("ro.telephony.default_network", "26,26"),
            ("ro.oplus.radio.auto_nr_mode", "3"),
            ("ro.oplus.radio.auto_nr_mode_sub", "3"),
            ("persist.sys.oplus.radio.default_sa", "true"),
            ("ro.soc.model", "SM8750"),
            ("ro.product.cpuinfo", "SM8750"),
            ("ro.product.oplus.cpuinfo", "SM8750"),
        ]
        for k, v in bt_props:
            if re.search(rf'^{re.escape(k)}=', new_txt, re.M):
                new_txt = re.sub(rf'^{re.escape(k)}=.*$', f'{k}={v}', new_txt, flags=re.M)
            else:
                new_txt += f"\n{k}={v}\n"
            n += 1
    if pf == roots[1] / "etc/build.prop":
        se_bt_props = [
            ("bluetooth.profile.a2dp.source.enabled", "true"),
            ("persist.bluetooth.a2dp.lhdc", "true"),
            ("persist.sys.horae.enable", "0"),
        ]
        for k, v in se_bt_props:
            if re.search(rf'^{re.escape(k)}=', new_txt, re.M):
                new_txt = re.sub(rf'^{re.escape(k)}=.*$', f'{k}={v}', new_txt, flags=re.M)
            else:
                new_txt += f"\n{k}={v}\n"
            n += 1
    if n > 0:
        pf.write_text(new_txt, encoding="utf-8", newline="\n")
        print(f"  Updated {n} model/display props in {pf.name}")
PY

OVL_APK="$REPO/app/MuneotOSAboutOverlay/MuneotOSAboutOverlay.apk"
AOD_OVL_APK="$REPO/app/MuneotOSAodOverlay/MuneotOSAodOverlay.apk"
mkdir -p "$STAGE/product_root/overlay/config"
{
    echo "<config>"
    if [ -f "$OVL_APK" ]; then
        cp -f "$OVL_APK" "$STAGE/product_root/overlay/MuneotOSAboutOverlay.apk"
        chmod 0644 "$STAGE/product_root/overlay/MuneotOSAboutOverlay.apk"
        setfattr -n security.selinux -v "u:object_r:system_file:s0" "$STAGE/product_root/overlay/MuneotOSAboutOverlay.apk"
        echo '    <overlay package="com.muneotos.about.overlay" mutable="false" enabled="true" />'
    fi
    if [ -f "$AOD_OVL_APK" ]; then
        cp -f "$AOD_OVL_APK" "$STAGE/product_root/overlay/MuneotOSAodOverlay.apk"
        chmod 0644 "$STAGE/product_root/overlay/MuneotOSAodOverlay.apk"
        setfattr -n security.selinux -v "u:object_r:system_file:s0" "$STAGE/product_root/overlay/MuneotOSAodOverlay.apk"
        echo '    <overlay package="com.muneotos.aod.overlay" mutable="false" enabled="true" />'
    fi
    echo "</config>"
} > "$STAGE/product_root/overlay/config/config.xml"
chmod 0755 "$STAGE/product_root/overlay/config"
chmod 0644 "$STAGE/product_root/overlay/config/config.xml"
setfattr -n security.selinux -v "u:object_r:system_file:s0" "$STAGE/product_root/overlay/config"
setfattr -n security.selinux -v "u:object_r:system_file:s0" "$STAGE/product_root/overlay/config/config.xml"
echo "  Installed static overlays + overlay/config/config.xml into /product/overlay/"

# Fix normal & auto brightness curve in system_ext/etc/display_brightness_config_default.xml:
# 1) min: 222 -> 2
# 2) Recalibrate col1 (mPanelBrightness, drives SurfaceControl backlight float in oplus-services.jar)
#    and col3 (nits) for levels 1..8191 using perceptual curve 0.04*t + 0.96*t^2.2
#    so manual slider 0..100% spreads low-end luminance smoothly while preserving col1[8191]=8191.000
#    and untouched HBM rows 8192..10239.
DISP_BRT_XML="$STAGE/system_ext_root/etc/display_brightness_config_default.xml"
if [ -f "$DISP_BRT_XML" ]; then
    python3 - "$DISP_BRT_XML" <<'PY'
import sys, re
from pathlib import Path

p = Path(sys.argv[1])
txt = p.read_text(encoding="utf-8")
txt = txt.replace('<brightness_table max="8191" min="222">', '<brightness_table max="8191" min="2">', 1)

def _curve(x):
    return 0.04 * x + 0.96 * (x ** 2.2)

def recal_table(m):
    header, body = m.group(1), m.group(2)
    out = []
    for line in body.splitlines():
        lm = re.match(r'^(\s*<level>\s*)(\d+)(\s*,\s*)(\d+)(\s*,\s*)([0-9.]+)(\s*,\s*[0-9.]+\s*</level>\s*)$', line)
        if lm:
            lvl = int(lm.group(2))
            if 1 <= lvl <= 8191:
                t = (lvl - 1) / 8190.0
                curve = _curve(t)
                col1 = 1.0 + 8190.0 * curve
                hw = max(1, min(2047, round(1 + 2046.0 * curve)))
                nits = 2.0 + 484.183 * _curve(curve)
                line = f"{lm.group(1)}{col1:.3f}{lm.group(3)}{hw}{lm.group(5)}{nits:.5f}{lm.group(7)}"
        out.append(line)
    return f"{header}\n" + "\n".join(out) + "\n    </brightness_table>"

new_txt, cnt = re.subn(
    r'(<brightness_table max="8191" min="2">)(.*?)</brightness_table>',
    recal_table,
    txt,
    count=1,
    flags=re.S,
)
assert cnt == 1, "Failed to match brightness_table in display_brightness_config_default.xml"
p.write_text(new_txt, encoding="utf-8", newline="\n")
print("  Recalibrated display_brightness_config_default.xml (min=2, col1=curve(t), nits=curve(curve(t)))")
PY
fi

PANEL_BRIDGE_BIN="$REPO/configs/panel/vendor.oplus.hardware.displaypanelfeature-service"
if [ -f "$PANEL_BRIDGE_BIN" ]; then
    cp -f "$PANEL_BRIDGE_BIN" "$STAGE/system_ext_root/bin/vendor.oplus.hardware.displaypanelfeature-service"
    chown 0:2000 "$STAGE/system_ext_root/bin/vendor.oplus.hardware.displaypanelfeature-service"
    chmod 0755 "$STAGE/system_ext_root/bin/vendor.oplus.hardware.displaypanelfeature-service"
    setfattr -n security.selinux -v "u:object_r:dsu_disppanel_exec:s0" "$STAGE/system_ext_root/bin/vendor.oplus.hardware.displaypanelfeature-service"
    echo "  Installed patched OplusPanelBridge (feature 217 -> 0x0E) into /system_ext/bin/"
fi

# P0 Screen Recorder internal-audio soft reboot fix: Android 17 V6 libaudiopolicy.so (64-bit & 32-bit)
AUDIO_FIX_DIR="$REPO/configs/coolapk_fixes/audio"
if [ -f "$AUDIO_FIX_DIR/lib64/libaudiopolicy.so" ] && [ -f "$AUDIO_FIX_DIR/lib/libaudiopolicy.so" ]; then
    cp -f "$AUDIO_FIX_DIR/lib64/libaudiopolicy.so" "$STAGE/system_root/system/lib64/libaudiopolicy.so"
    cp -f "$AUDIO_FIX_DIR/lib/libaudiopolicy.so" "$STAGE/system_root/system/lib/libaudiopolicy.so"
    chown 0:0 "$STAGE/system_root/system/lib64/libaudiopolicy.so" "$STAGE/system_root/system/lib/libaudiopolicy.so"
    chmod 0644 "$STAGE/system_root/system/lib64/libaudiopolicy.so" "$STAGE/system_root/system/lib/libaudiopolicy.so"
    setfattr -n security.selinux -v "u:object_r:system_lib_file:s0" "$STAGE/system_root/system/lib64/libaudiopolicy.so"
    setfattr -n security.selinux -v "u:object_r:system_lib_file:s0" "$STAGE/system_root/system/lib/libaudiopolicy.so"
    echo "  Installed Android 17 V6 libaudiopolicy.so (64-bit + 32-bit) for screen recorder internal audio"
fi

# Bluetooth A2DP audioserver SIGABRT fix: NOP PlaybackThread::ioConfigChanged_l call (event 9 / BAD_VALUE)
# at file offset 0x9D1F4 in /system_ext/lib64/libaudioflingerextimpl.so (preserves flag clear + mutex unlock).
AF_EXT_SO="$STAGE/system_ext_root/lib64/libaudioflingerextimpl.so"
if [ ! -f "$AF_EXT_SO" ]; then
    echo "ERROR: Missing $AF_EXT_SO for Bluetooth AudioFlinger event 9 NOP patch" >&2
    exit 1
fi
python3 - "$AF_EXT_SO" <<'PY'
import hashlib, sys
from pathlib import Path

ORIG_SHA256 = "d8007e946b2e72a6c13818c4446dc205f280dd625c71110cdaae116fe4b9ae62"
PATCHED_SHA256 = "e48a7cd876b462a3cdf9d5907fbe979f961067e06b5770986c30ed242f73292c"
OFF = 0x9D1F4
ORIG_BYTES = bytes.fromhex("31d00094")
PATCH_BYTES = bytes.fromhex("1f2003d5")

p = Path(sys.argv[1])
data = bytearray(p.read_bytes())
cur_sha = hashlib.sha256(data).hexdigest()
if cur_sha == PATCHED_SHA256:
    print("  libaudioflingerextimpl.so already patched (0x9D1F4 NOP)")
elif cur_sha == ORIG_SHA256:
    if bytes(data[OFF:OFF + 4]) != ORIG_BYTES:
        raise SystemExit(f"Unexpected bytes at {OFF:#x}: {data[OFF:OFF + 4].hex()}")
    data[OFF:OFF + 4] = PATCH_BYTES
    new_sha = hashlib.sha256(data).hexdigest()
    if new_sha != PATCHED_SHA256:
        raise SystemExit(f"Post-patch SHA-256 mismatch: {new_sha}")
    p.write_bytes(data)
    print("  Patched libaudioflingerextimpl.so @ 0x9D1F4 (31d00094 -> 1f2003d5, SHA-256 verified)")
else:
    raise SystemExit(f"Refusing to patch unknown libaudioflingerextimpl.so SHA-256: {cur_sha}")
PY
chown 0:0 "$AF_EXT_SO"
chmod 0644 "$AF_EXT_SO"
setfattr -n security.selinux -v "u:object_r:system_lib_file:s0" "$AF_EXT_SO"

# ColorOS Native Touch AIDL bridge (warsaw_touch_bridge -> IOplusTouch/default V2 -> Xiaomi ITouchFeature mode 14)
TOUCH_FIX_BIN="$REPO/configs/coolapk_fixes/touch/warsaw_touch_bridge"
if [ -f "$TOUCH_FIX_BIN" ]; then
    cp -f "$TOUCH_FIX_BIN" "$STAGE/system_ext_root/bin/warsaw_touch_bridge"
    chown 0:2000 "$STAGE/system_ext_root/bin/warsaw_touch_bridge"
    chmod 0755 "$STAGE/system_ext_root/bin/warsaw_touch_bridge"
    setfattr -n security.selinux -v "u:object_r:hal_oplus_touch_aidl_default_exec:s0" "$STAGE/system_ext_root/bin/warsaw_touch_bridge"

    cat > "$STAGE/system_ext_root/etc/init/warsaw_touch_bridge.rc" <<'TOUCHRC'
service warsaw_touch_bridge /system_ext/bin/warsaw_touch_bridge
    class hal
    user system
    group system
    seclabel u:r:hal_oplus_touch_aidl_default:s0
    interface aidl vendor.oplus.hardware.touch.IOplusTouch/default
    task_profiles ServiceCapacityLow
TOUCHRC
    chown 0:0 "$STAGE/system_ext_root/etc/init/warsaw_touch_bridge.rc"
    chmod 0644 "$STAGE/system_ext_root/etc/init/warsaw_touch_bridge.rc"
    setfattr -n security.selinux -v "u:object_r:system_file:s0" "$STAGE/system_ext_root/etc/init/warsaw_touch_bridge.rc"

    mkdir -p "$STAGE/system_ext_root/etc/vintf/manifest"
    cat > "$STAGE/system_ext_root/etc/vintf/manifest/manifest_touch_aidl.xml" <<'TOUCHVINTF'
<manifest version="1.0" type="framework">
    <hal format="aidl">
        <name>vendor.oplus.hardware.touch</name>
        <version>2</version>
        <fqname>IOplusTouch/default</fqname>
    </hal>
</manifest>
TOUCHVINTF
    chown 0:0 "$STAGE/system_ext_root/etc/vintf/manifest/manifest_touch_aidl.xml"
    chmod 0644 "$STAGE/system_ext_root/etc/vintf/manifest/manifest_touch_aidl.xml"
    setfattr -n security.selinux -v "u:object_r:system_file:s0" "$STAGE/system_ext_root/etc/vintf/manifest/manifest_touch_aidl.xml"

    SE_FC="$STAGE/system_ext_root/etc/selinux/system_ext_file_contexts"
    if [ -f "$SE_FC" ] && ! grep -q '/warsaw_touch_bridge' "$SE_FC"; then
        echo "/(system_ext|system/system_ext)/bin/warsaw_touch_bridge u:object_r:hal_oplus_touch_aidl_default_exec:s0" >> "$SE_FC"
    fi
    echo "  Installed warsaw_touch_bridge (IOplusTouch/default V2 -> Xiaomi ITouchFeature mode 14)"
fi

# ColorOS Native Fan AIDL bridge (k90_oplus_misc_fan -> IOplusMisc/default) + feature XMLs + config
FAN_FIX_DIR="$REPO/configs/coolapk_fixes/fan"
if [ -f "$FAN_FIX_DIR/k90_oplus_misc_fan" ]; then
    cp -f "$FAN_FIX_DIR/k90_oplus_misc_fan" "$STAGE/system_ext_root/bin/warsaw_fan_misc_bridge"
    chown 0:2000 "$STAGE/system_ext_root/bin/warsaw_fan_misc_bridge"
    chmod 0755 "$STAGE/system_ext_root/bin/warsaw_fan_misc_bridge"
    setfattr -n security.selinux -v "u:object_r:dsu_fan_bridge_exec:s0" "$STAGE/system_ext_root/bin/warsaw_fan_misc_bridge"

    cat > "$STAGE/system_ext_root/etc/init/warsaw_fan_misc_bridge.rc" <<'FANRC'
on post-fs-data
    rm /data/oplus/os/fan_configs_v2.xml
    chown system system /sys/devices/platform/soc/soc:xiaomi_fan/pwm_duty
    chown system system /sys/devices/platform/soc/soc:xiaomi_fan/target_level
    chmod 0660 /sys/devices/platform/soc/soc:xiaomi_fan/pwm_duty
    chmod 0660 /sys/devices/platform/soc/soc:xiaomi_fan/target_level

service warsaw_fan_misc_bridge /system_ext/bin/warsaw_fan_misc_bridge
    class late_start
    user system
    group system readproc
    seclabel u:r:dsu_fan_bridge:s0
    interface aidl vendor.oplus.hardware.misc.IOplusMisc/default
    disabled
    oneshot

on property:sys.boot_completed=1
    chown system system /sys/devices/platform/soc/soc:xiaomi_fan/pwm_duty
    chown system system /sys/devices/platform/soc/soc:xiaomi_fan/target_level
    chmod 0660 /sys/devices/platform/soc/soc:xiaomi_fan/pwm_duty
    chmod 0660 /sys/devices/platform/soc/soc:xiaomi_fan/target_level
    start warsaw_fan_misc_bridge
FANRC
    chown 0:0 "$STAGE/system_ext_root/etc/init/warsaw_fan_misc_bridge.rc"
    chmod 0644 "$STAGE/system_ext_root/etc/init/warsaw_fan_misc_bridge.rc"
    setfattr -n security.selinux -v "u:object_r:system_file:s0" "$STAGE/system_ext_root/etc/init/warsaw_fan_misc_bridge.rc"

    SE_CIL="$STAGE/system_ext_root/etc/selinux/system_ext_sepolicy.cil"
    if [ -f "$SE_CIL" ] && ! grep -q '(allow init vendor_sysfs_xm_power' "$SE_CIL"; then
        cat >> "$SE_CIL" <<'FANCIL'
(allow init vendor_sysfs_xm_power (dir (getattr search open read)))
(allow init vendor_sysfs_xm_power (file (setattr getattr open read write)))
(allow dsu_fan_bridge sysfs (dir (getattr search open read)))
(allow dsu_fan_bridge sysfs (lnk_file (getattr read)))
(allow dsu_fan_bridge vendor_sysfs_xm_power (dir (getattr search open read)))
(allow dsu_fan_bridge vendor_sysfs_xm_power (file (getattr open read write)))
FANCIL
    fi
    if [ -f "$SE_CIL" ] && ! grep -q '(allow dsu_color_mode_sync settings_service' "$SE_CIL"; then
        cat >> "$SE_CIL" <<'V161CIL'
(allow dsu_color_mode_sync settings_service (service_manager (find)))
(allow system_server dsu_color_mode_sync (fd (use)))
(allow system_server dsu_color_mode_sync (fifo_file (read write getattr)))
(allow stats dsu_charger_service (service_manager (find)))
(allow stats dsu_charger (binder (call)))
V161CIL
        echo "  Added V1.6.1 SELinux rules (dsu_color_mode_sync + stats -> dsu_charger)"
    fi

# LOVE_HP V2.0-Stable native scheduler & thermal_message tuning daemon (rootless, SELinux=Enforcing)
SCHED_FIX_DIR="$REPO/configs/coolapk_fixes/sched"
if [ -f "$SCHED_FIX_DIR/muneot_sched_tune" ]; then
    cp -f "$SCHED_FIX_DIR/muneot_sched_tune" "$STAGE/system_ext_root/bin/muneot_sched_tune"
    chown 0:2000 "$STAGE/system_ext_root/bin/muneot_sched_tune"
    chmod 0755 "$STAGE/system_ext_root/bin/muneot_sched_tune"
    setfattr -n security.selinux -v "u:object_r:muneot_sched_tune_exec:s0" "$STAGE/system_ext_root/bin/muneot_sched_tune"

    if [ -d "$SCHED_FIX_DIR/8elite" ]; then
        mkdir -p "$STAGE/system_ext_root/etc/muneot_sched/8elite"
        cp -rf "$SCHED_FIX_DIR/8elite/." "$STAGE/system_ext_root/etc/muneot_sched/8elite/"
        find "$STAGE/system_ext_root/etc/muneot_sched" -type d | while read -r d; do
            chown 0:0 "$d"
            chmod 0755 "$d"
            setfattr -n security.selinux -v "u:object_r:system_file:s0" "$d"
        done
        find "$STAGE/system_ext_root/etc/muneot_sched" -type f | while read -r f; do
            chown 0:0 "$f"
            chmod 0644 "$f"
            setfattr -n security.selinux -v "u:object_r:system_file:s0" "$f"
        done
    fi

    cat > "$STAGE/system_ext_root/etc/init/muneot_sched_tune.rc" <<'SCHEDRC'
on property:sys.boot_completed=1
    start muneot_sched_tune

service muneot_sched_tune /system_ext/bin/muneot_sched_tune
    class late_start
    user root
    group root
    seclabel u:r:muneot_sched_tune:s0
    disabled
    oneshot
SCHEDRC
    chown 0:0 "$STAGE/system_ext_root/etc/init/muneot_sched_tune.rc"
    chmod 0644 "$STAGE/system_ext_root/etc/init/muneot_sched_tune.rc"
    setfattr -n security.selinux -v "u:object_r:system_file:s0" "$STAGE/system_ext_root/etc/init/muneot_sched_tune.rc"

    SE_FC="$STAGE/system_ext_root/etc/selinux/system_ext_file_contexts"
    if [ -f "$SE_FC" ] && ! grep -q '/muneot_sched_tune' "$SE_FC"; then
        echo "/(system_ext|system/system_ext)/bin/muneot_sched_tune u:object_r:muneot_sched_tune_exec:s0" >> "$SE_FC"
    fi

    SE_CIL="$STAGE/system_ext_root/etc/selinux/system_ext_sepolicy.cil"
    if [ -f "$SE_CIL" ] && ! grep -q '(type muneot_sched_tune)' "$SE_CIL"; then
        cat >> "$SE_CIL" <<'SCHEDCIL'
(type muneot_sched_tune)
(roletype object_r muneot_sched_tune)
(type muneot_sched_tune_exec)
(roletype object_r muneot_sched_tune_exec)
(typeattributeset domain (muneot_sched_tune))
(typeattributeset file_type (muneot_sched_tune_exec))
(typeattributeset exec_type (muneot_sched_tune_exec))
(typeattributeset system_file_type (muneot_sched_tune_exec))
(allow init muneot_sched_tune_exec (file (getattr open read execute map)))
(allow init muneot_sched_tune (process (transition rlimitinh siginh)))
(dontaudit init muneot_sched_tune (process (noatsecure)))
(allow muneot_sched_tune muneot_sched_tune_exec (file (getattr open read execute map entrypoint)))
(typetransition init muneot_sched_tune_exec process muneot_sched_tune)
(allow muneot_sched_tune shell_exec (file (getattr open read execute map execute_no_trans)))
(allow muneot_sched_tune toolbox_exec (file (getattr open read execute map execute_no_trans)))
(allow muneot_sched_tune system_file (file (getattr open read execute map execute_no_trans)))
(allow muneot_sched_tune adb_data_file (dir (getattr search)))
(allow muneot_sched_tune sysfs (dir (getattr search open read)))
(allow muneot_sched_tune sysfs (file (getattr open read write setattr)))
(allow muneot_sched_tune sysfs (lnk_file (getattr read)))
(allow muneot_sched_tune sysfs_thermal (dir (getattr search open read)))
(allow muneot_sched_tune sysfs_thermal (file (getattr open read write setattr)))
(allow muneot_sched_tune sysfs_thermal (lnk_file (getattr read)))
(allow muneot_sched_tune sysfs_devices_system_cpu (dir (getattr search open read)))
(allow muneot_sched_tune sysfs_devices_system_cpu (file (getattr open read write setattr)))
(allow muneot_sched_tune vendor_sysfs_graphics (dir (getattr search open read)))
(allow muneot_sched_tune vendor_sysfs_graphics (file (getattr open read)))
(allow muneot_sched_tune proc (dir (getattr search open read)))
(allow muneot_sched_tune proc (file (getattr open read write setattr)))
(allow muneot_sched_tune proc_sched (file (getattr open read write setattr)))
(allow muneot_sched_tune self (capability (chown fowner fsetid)))
SCHEDCIL
    fi
    echo "  Installed muneot_sched_tune + 8elite configs + init.rc + SELinux rules"
fi

    AUDIOX_XML="$STAGE/system_root/my_product/etc/permissions/oplus.product.features_audiox.xml"
    if [ -f "$AUDIOX_XML" ]; then
        printf '<oplus-config>
</oplus-config>
' > "$AUDIOX_XML"
        chown 0:0 "$AUDIOX_XML"
        chmod 0644 "$AUDIOX_XML"
        setfattr -n security.selinux -v "u:object_r:system_file:s0" "$AUDIOX_XML"
        echo "  Cleared oplus.product.features_audiox.xml (stop 3s AudioxService loop)"
    fi

    # Fix false charging overheat lockout: horae misses /proc/shell-temp on Xiaomi kernel
    # and falls back to a hot charging/PMIC thermal zone (~61C -> thermalLevel 18 -> High Temp Mode kills apps).
    # Keep horae disabled and explicitly stopped on boot_completed even on dirty upgrades.
    HORAE_RC="$STAGE/system_ext_root/etc/init/horae.rc"
    if [ -f "$HORAE_RC" ]; then
        cat > "$HORAE_RC" <<'HORAERC'
service horae /system_ext/bin/horae
    class hal
    user system
    group system readproc root
    disabled

on property:sys.boot_completed=1
    stop horae
HORAERC
        chown 0:0 "$HORAE_RC"
        chmod 0644 "$HORAE_RC"
        setfattr -n security.selinux -v "u:object_r:system_file:s0" "$HORAE_RC"
        echo "  Disabled horae in /system_ext/etc/init/horae.rc (prevent false 61C charging overheat lockout)"
    fi

    # Redirect sys_thermal_config.xml away from mmw_ific0 (-273000) to battery (thermal_zone59)
    THERM_CFG="$STAGE/system_root/my_stock/etc/ThermalServiceConfig/sys_thermal_config.xml"
    if [ -f "$THERM_CFG" ]; then
        sed -i 's|/sys/class/thermal/thermal_zone84/temp|/sys/class/thermal/thermal_zone59/temp|g' "$THERM_CFG"
        chown 0:0 "$THERM_CFG"
        chmod 0644 "$THERM_CFG"
        setfattr -n security.selinux -v "u:object_r:system_file:s0" "$THERM_CFG"
        echo "  Updated sys_thermal_config.xml thermal_heat_path -> thermal_zone59 (battery)"
    fi

    # Strip Ace 6 stock extra_v3 feature (force Fan Orchestrator v2) + 4 cold-start app flicker features
    EXT_FEAT="$STAGE/system_root/my_product/etc/extension/com.oplus.oplus-feature.xml"
    if [ -f "$EXT_FEAT" ]; then
        sed -i '/oplus\.misc\.fan\.extra_v3\.support/d; /oplus\.software\.display\.adfr_v32_lp/d; /oplus\.software\.starting_window_app_snapshot_support/d; /oplus\.software\.adaptive_smooth_animation/d; /oplus\.software\.performance\.app_extreme_high_refresh/d' "$EXT_FEAT"
        chown 0:0 "$EXT_FEAT"
        chmod 0644 "$EXT_FEAT"
        setfattr -n security.selinux -v "u:object_r:system_file:s0" "$EXT_FEAT"
        echo "  Stripped extra_v3 + 4 cold-start flicker features from com.oplus.oplus-feature.xml"
    fi

    # V1.6.3 P0: Remove 1435_CableWireless (collides with CMCC 46000/46007 carrierId=1435, forcing config_oplus_show_5g_pref=false)
    if [ -d "$STAGE/system_root/my_product/etc/extension/1435_CableWireless" ]; then
        rm -rf "$STAGE/system_root/my_product/etc/extension/1435_CableWireless"
        echo "  Removed my_product/etc/extension/1435_CableWireless (fix CMCC 5G drop to 4G)"
    fi
    # V1.6.3 P0b: Explicitly enable config_oplus_show_5g_pref=true & fiveg_visible=1 in my_region/etc/extension/oplus_carrier_config.xml
    # (FiveGDemand.isSupport5GByCarrier reads config_oplus_show_5g_pref via CarrierConfigManager; missing key defaults to false and forces LTE-only mode 22)
    REG_CC="$STAGE/system_root/my_region/etc/extension/oplus_carrier_config.xml"
    if [ -f "$REG_CC" ] && ! grep -q 'config_oplus_show_5g_pref' "$REG_CC"; then
        sed -i 's|</carrier_config>|\t<boolean name="config_oplus_show_5g_pref" value="true"/>\n\t<int name="fiveg_visible" value="1"/>\n</carrier_config>|' "$REG_CC"
        chown 0:0 "$REG_CC"
        chmod 0644 "$REG_CC"
        setfattr -n security.selinux -v "u:object_r:system_file:s0" "$REG_CC"
        echo "  Enabled config_oplus_show_5g_pref=true & fiveg_visible=1 in my_region/etc/extension/oplus_carrier_config.xml"
    fi

    # V1.6.3 P1: Strip Ace 6 hardware-only Wi-Fi HAL/SLA/SmartAssistant features & disable SMART_ASSISTANT_FEATURE
    CONN_FEAT="$STAGE/system_root/my_product/etc/permissions/oplus.features.connectivity.xml"
    if [ -f "$CONN_FEAT" ]; then
        sed -i -E '/oplus\.software\.wlan\.(dual_sta|routerboost|connection_selfcure_v3|seamless_switch|dynamic_pcie_gen_switch|smart_antenna|rssi_issue_tracker|vbat|smart_ht40|gtx_controller|power\.limitation|sar\.txduty|download_dbs_or_mcc|dynamic_edcca_v2|qoe_estimate|game_chip)/d' "$CONN_FEAT"
        chown 0:0 "$CONN_FEAT"
        chmod 0644 "$CONN_FEAT"
        setfattr -n security.selinux -v "u:object_r:system_file:s0" "$CONN_FEAT"
        echo "  Cleaned Ace 6 Wi-Fi HAL/SLA features in oplus.features.connectivity.xml"
    fi
    CONN_COMMON="$STAGE/system_root/my_product/etc/permissions/com.oplus.product.connectivity.common.features.xml"
    if [ -f "$CONN_COMMON" ]; then
        sed -i -E '/oplus\.software\.wlan\.(assistant|connection_selfcure|seamless_switch|dual_sta|roam_opt|qoe_roaming)/d' "$CONN_COMMON"
        chown 0:0 "$CONN_COMMON"
        chmod 0644 "$CONN_COMMON"
        setfattr -n security.selinux -v "u:object_r:system_file:s0" "$CONN_COMMON"
        echo "  Cleaned Wi-Fi assistant/selfcure/SLA features in com.oplus.product.connectivity.common.features.xml"
    fi
    WIFI_SMART_XML="$STAGE/system_ext_root/etc/connectivity_wifi_smartassistant.xml"
    if [ -f "$WIFI_SMART_XML" ]; then
        sed -i 's|<SMART_ASSISTANT_FEATURE>true</SMART_ASSISTANT_FEATURE>|<SMART_ASSISTANT_FEATURE>false</SMART_ASSISTANT_FEATURE>|g' "$WIFI_SMART_XML"
        chown 0:0 "$WIFI_SMART_XML"
        chmod 0644 "$WIFI_SMART_XML"
        setfattr -n security.selinux -v "u:object_r:system_file:s0" "$WIFI_SMART_XML"
        echo "  Disabled SMART_ASSISTANT_FEATURE in connectivity_wifi_smartassistant.xml"
    fi
    NETD_STUB="$REPO/configs/coolapk_fixes/oplus_netd_stub/liboplusNetd.so"
    if [ -f "$NETD_STUB" ]; then
        mkdir -p "$STAGE/system_ext_root/lib64/oplusex/com.oplus.NetworkAssistSys"
        cp -f "$NETD_STUB" "$STAGE/system_ext_root/lib64/oplusex/com.oplus.NetworkAssistSys/liboplusNetd.so"
        chown 0:0 "$STAGE/system_ext_root/lib64/oplusex/com.oplus.NetworkAssistSys/liboplusNetd.so"
        chmod 0644 "$STAGE/system_ext_root/lib64/oplusex/com.oplus.NetworkAssistSys/liboplusNetd.so"
        setfattr -n security.selinux -v "u:object_r:system_lib_file:s0" "$STAGE/system_ext_root/lib64/oplusex/com.oplus.NetworkAssistSys/liboplusNetd.so"
        echo "  Installed safe liboplusNetd.so no-op stub (silence 3s OplusNetd dlopen spam)"
    fi
    GPU_PANEL="$STAGE/system_root/my_product/etc/extension/sys_graphics_game_gpu_control_panel.json"
    if [ -f "$GPU_PANEL" ]; then
        printf '{}
' > "$GPU_PANEL"
        chown 0:0 "$GPU_PANEL"
        chmod 0644 "$GPU_PANEL"
        setfattr -n security.selinux -v "u:object_r:system_file:s0" "$GPU_PANEL"
        echo "  Cleared sys_graphics_game_gpu_control_panel.json (prevent GameGpuControlPanel crash)"
    fi
    MY_PROD_PROP="$STAGE/system_root/my_product/build.prop"
    if [ -f "$MY_PROD_PROP" ]; then
        if grep -q '^ro\.oplus\.display\.screenhole\.positon=' "$MY_PROD_PROP"; then
            sed -i 's/^ro\.oplus\.display\.screenhole\.positon=.*/ro.oplus.display.screenhole.positon=599,45:673,119/' "$MY_PROD_PROP"
        else
            printf '
ro.oplus.display.screenhole.positon=599,45:673,119
' >> "$MY_PROD_PROP"
        fi
        chown 0:0 "$MY_PROD_PROP"
        chmod 0644 "$MY_PROD_PROP"
        setfattr -n security.selinux -v "u:object_r:system_file:s0" "$MY_PROD_PROP"
        echo "  Set K90U Fluid Cloud punch-hole ro.oplus.display.screenhole.positon=599,45:673,119"
    fi

    # Engineer & MixLut3D AIDL stubs (prevent SecrecyService ANR in exsystemservice & SurfaceFlinger deadlock)
    if [ -f "$FAN_FIX_DIR/k90_oplus_engineer_stub" ] && [ -f "$FAN_FIX_DIR/k90_oplus_mixlut_stub" ]; then
        cp -f "$FAN_FIX_DIR/k90_oplus_engineer_stub" "$STAGE/system_ext_root/bin/vendor-oplus-hardware-engineer-V1-service"
        cp -f "$FAN_FIX_DIR/k90_oplus_mixlut_stub" "$STAGE/system_ext_root/bin/k90_oplus_mixlut_stub"
        chown 0:2000 "$STAGE/system_ext_root/bin/vendor-oplus-hardware-engineer-V1-service" "$STAGE/system_ext_root/bin/k90_oplus_mixlut_stub"
        chmod 0755 "$STAGE/system_ext_root/bin/vendor-oplus-hardware-engineer-V1-service" "$STAGE/system_ext_root/bin/k90_oplus_mixlut_stub"
        setfattr -n security.selinux -v "u:object_r:dsu_engineer_exec:s0" "$STAGE/system_ext_root/bin/vendor-oplus-hardware-engineer-V1-service"
        setfattr -n security.selinux -v "u:object_r:dsu_engineer_exec:s0" "$STAGE/system_ext_root/bin/k90_oplus_mixlut_stub"

        cat > "$STAGE/system_ext_root/etc/init/dsu-oplus-engineer.rc" <<'ENGRC'
service dsu-oplus-engineer /system/system_ext/bin/vendor-oplus-hardware-engineer-V1-service
    class main
    user system
    group system
    seclabel u:r:dsu_engineer:s0
    interface aidl vendor.oplus.hardware.engineer.IEngineer/default
    disabled
    oneshot

service k90-oplus-mixlut-stub /system/system_ext/bin/k90_oplus_mixlut_stub
    class main
    user system
    group system
    seclabel u:r:dsu_engineer:s0
    interface aidl vendor.oplus.hardware.display.MixLut3D.IMixLut3D/default
    disabled
    oneshot

on post-fs-data
    start dsu-oplus-engineer
    start k90-oplus-mixlut-stub
ENGRC
        chown 0:0 "$STAGE/system_ext_root/etc/init/dsu-oplus-engineer.rc"
        chmod 0644 "$STAGE/system_ext_root/etc/init/dsu-oplus-engineer.rc"
        setfattr -n security.selinux -v "u:object_r:system_file:s0" "$STAGE/system_ext_root/etc/init/dsu-oplus-engineer.rc"

        cat > "$STAGE/system_ext_root/etc/vintf/manifest/dsu-oplus-engineer.xml" <<'ENGVINTF'
<manifest version="9.0" type="framework">
    <hal format="aidl">
        <name>vendor.oplus.hardware.engineer</name>
        <version>1</version>
        <fqname>IEngineer/default</fqname>
    </hal>
    <hal format="aidl">
        <name>vendor.oplus.hardware.display.MixLut3D</name>
        <version>1</version>
        <fqname>IMixLut3D/default</fqname>
    </hal>
</manifest>
ENGVINTF
        chown 0:0 "$STAGE/system_ext_root/etc/vintf/manifest/dsu-oplus-engineer.xml"
        chmod 0644 "$STAGE/system_ext_root/etc/vintf/manifest/dsu-oplus-engineer.xml"
        setfattr -n security.selinux -v "u:object_r:system_file:s0" "$STAGE/system_ext_root/etc/vintf/manifest/dsu-oplus-engineer.xml"

        SE_SVC="$STAGE/system_ext_root/etc/selinux/system_ext_service_contexts"
        if [ -f "$SE_SVC" ] && ! grep -q 'IMixLut3D/default' "$SE_SVC"; then
            echo "vendor.oplus.hardware.display.MixLut3D.IMixLut3D/default u:object_r:dsu_engineer_service:s0" >> "$SE_SVC"
        fi
        if [ -f "$SE_CIL" ] && ! grep -q '(allow dsu_engineer binder_device' "$SE_CIL"; then
            cat >> "$SE_CIL" <<'ENGCIL'
(allow dsu_engineer binder_device (chr_file (ioctl read write open map getattr)))
(allow dsu_engineer kmsg_device (chr_file (write open getattr)))
(allow dsu_engineer dsu_engineer_service (service_manager (find)))
(allow surfaceflinger dsu_engineer_service (service_manager (find)))
(allow surfaceflinger dsu_engineer (binder (call transfer)))
(allow dsu_engineer surfaceflinger (binder (call transfer)))
(allow system_app dsu_engineer_service (service_manager (find)))
(allow system_app dsu_engineer (binder (call transfer)))
(allow dsu_engineer system_app (binder (call transfer)))
ENGCIL
        fi
        echo "  Installed k90_oplus_engineer_stub (IEngineer/default) + k90_oplus_mixlut_stub (IMixLut3D/default)"
    fi

    mkdir -p "$STAGE/system_root/my_product/etc/permissions" "$STAGE/system_root/my_product/etc/fan_configs"
    for fxml in oplus.feature.fan.xml oplus.feature.fan_pm.xml; do
        if [ -f "$FAN_FIX_DIR/$fxml" ]; then
            cp -f "$FAN_FIX_DIR/$fxml" "$STAGE/system_root/my_product/etc/permissions/$fxml"
            chown 0:0 "$STAGE/system_root/my_product/etc/permissions/$fxml"
            chmod 0644 "$STAGE/system_root/my_product/etc/permissions/$fxml"
            setfattr -n security.selinux -v "u:object_r:system_file:s0" "$STAGE/system_root/my_product/etc/permissions/$fxml"
        fi
    done
    if [ -f "$FAN_FIX_DIR/fan_configs_v2.xml" ]; then
        cp -f "$FAN_FIX_DIR/fan_configs_v2.xml" "$STAGE/system_root/my_product/etc/fan_configs/fan_configs_v2.xml"
        chown 0:0 "$STAGE/system_root/my_product/etc/fan_configs/fan_configs_v2.xml"
        chmod 0644 "$STAGE/system_root/my_product/etc/fan_configs/fan_configs_v2.xml"
        setfattr -n security.selinux -v "u:object_r:system_file:s0" "$STAGE/system_root/my_product/etc/fan_configs/fan_configs_v2.xml"
    fi
    echo "  Installed ColorOS native fan AIDL bridge (k90_oplus_misc_fan) + feature XMLs + fan_configs_v2.xml"
fi

# Round 10-11: Debloat non-essential preloads, keep only Oplus/Breeno Keyboard, restore FileManager, replace Browser with Via
rm -rf "$STAGE/system_root/my_product/del-app/HeytapReader" \
       "$STAGE/system_root/my_product/app/BaiduInput_U_Product" \
       "$STAGE/system_root/my_product/del-app/SogouInput_U_Product_Del" \
       "$STAGE/system_root/my_stock/app/Instant" \
       "$STAGE/system_root/my_stock/app/Pictorial" \
       "$STAGE/system_root/my_stock/priv-app/LinktoWindows" \
       "$STAGE/system_root/my_stock/app/ChildrenSpace" \
       "$STAGE/system_root/my_stock/app/OplusOperationManual" \
       "$STAGE/system_root/my_stock/app/Browser" \
       "$STAGE/system_root/my_product/priv-app/OVoiceManagerService"
if [ -f "$REPO/configs/coolapk_fixes/apps/FileManager.apk" ]; then
    mkdir -p "$STAGE/system_root/my_stock/del-app/FileManager"
    chown 0:0 "$STAGE/system_root/my_stock/del-app/FileManager"
    chmod 0755 "$STAGE/system_root/my_stock/del-app/FileManager"
    setfattr -n security.selinux -v "u:object_r:system_file:s0" "$STAGE/system_root/my_stock/del-app/FileManager"
    cp -f "$REPO/configs/coolapk_fixes/apps/FileManager.apk" "$STAGE/system_root/my_stock/del-app/FileManager/FileManager.apk"
    chown 0:0 "$STAGE/system_root/my_stock/del-app/FileManager/FileManager.apk"
    chmod 0644 "$STAGE/system_root/my_stock/del-app/FileManager/FileManager.apk"
    setfattr -n security.selinux -v "u:object_r:system_file:s0" "$STAGE/system_root/my_stock/del-app/FileManager/FileManager.apk"
    echo "  Restored /my_stock/del-app/FileManager/FileManager.apk"
fi
if [ -f "$REPO/configs/coolapk_fixes/apps/ViaBrowser.apk" ]; then
    rm -rf "$STAGE/system_root/my_stock/app/ViaBrowser"
    mkdir -p "$STAGE/system_root/system/app/ViaBrowser"
    chown 0:0 "$STAGE/system_root/system/app/ViaBrowser"
    chmod 0755 "$STAGE/system_root/system/app/ViaBrowser"
    setfattr -n security.selinux -v "u:object_r:system_file:s0" "$STAGE/system_root/system/app/ViaBrowser"
    cp -f "$REPO/configs/coolapk_fixes/apps/ViaBrowser.apk" "$STAGE/system_root/system/app/ViaBrowser/ViaBrowser.apk"
    chown 0:0 "$STAGE/system_root/system/app/ViaBrowser/ViaBrowser.apk"
    chmod 0644 "$STAGE/system_root/system/app/ViaBrowser/ViaBrowser.apk"
    setfattr -n security.selinux -v "u:object_r:system_file:s0" "$STAGE/system_root/system/app/ViaBrowser/ViaBrowser.apk"
    # Rebind stock browser desktop shortcuts & system browser configs to Via (mark.via / mark.via.Shell)
    for ws in "$STAGE/system_root/my_product/etc/launcher/default_workspace.xml" \
              "$STAGE/system_root/my_product/etc/launcher/default_workspace_simple.xml"; do
        if [ -f "$ws" ]; then
            sed -i \
                -e 's|launcher:className="com.android.browser.BrowserActivity"|launcher:className="mark.via.Shell"|g' \
                -e 's|launcher:packageName="com.heytap.browser"|launcher:packageName="mark.via"|g' \
                -e 's|launcher:packageName="com.coloros.browser"|launcher:packageName="mark.via"|g' \
                "$ws"
            chown 0:0 "$ws"
            chmod 0644 "$ws"
            setfattr -n security.selinux -v "u:object_r:system_file:s0" "$ws"
        fi
    done
    for cfg in "$STAGE/system_root/my_product/etc/refresh_rate_config.xml" \
               "$STAGE/system_root/my_product/etc/sys_dynamic_frame_config.xml" \
               "$STAGE/system_root/my_stock/etc/extension/sys_hans_hardcoded_app_type_list.xml" \
               "$STAGE/system_root/my_stock/etc/extension/sys_memory_nirvana_config.xml" \
               "$STAGE/system_ext_root/etc/app_launch_opt_list.xml" \
               "$STAGE/system_ext_root/etc/connectivity_wifi_qoe.xml" \
               "$STAGE/system_ext_root/etc/connectivity_wifi_smartassistant.xml"; do
        if [ -f "$cfg" ]; then
            sed -i 's|com\.heytap\.browser|mark.via|g' "$cfg"
            chown 0:0 "$cfg"
            chmod 0644 "$cfg"
            setfattr -n security.selinux -v "u:object_r:system_file:s0" "$cfg"
        fi
    done
    if [ -f "$STAGE/system_root/my_stock/applist/applist.txt" ]; then
        sed -i 's|com\.heytap\.browser:Browser\.apk::false|mark.via:ViaBrowser.apk::false|g' "$STAGE/system_root/my_stock/applist/applist.txt"
        chown 0:0 "$STAGE/system_root/my_stock/applist/applist.txt"
        chmod 0644 "$STAGE/system_root/my_stock/applist/applist.txt"
        setfattr -n security.selinux -v "u:object_r:system_file:s0" "$STAGE/system_root/my_stock/applist/applist.txt"
    fi
    echo "  Installed /system/app/ViaBrowser/ViaBrowser.apk (mark.via) & updated applist.txt + launcher/refresh_rate/HANS/QoE configs"
fi
if [ -f "$REPO/configs/coolapk_fixes/apps/MuneotLog.apk" ]; then
    mkdir -p "$STAGE/system_root/system/priv-app/MuneotLog"
    chown 0:0 "$STAGE/system_root/system/priv-app/MuneotLog"
    chmod 0755 "$STAGE/system_root/system/priv-app/MuneotLog"
    setfattr -n security.selinux -v "u:object_r:system_file:s0" "$STAGE/system_root/system/priv-app/MuneotLog"
    cp -f "$REPO/configs/coolapk_fixes/apps/MuneotLog.apk" "$STAGE/system_root/system/priv-app/MuneotLog/MuneotLog.apk"
    chown 0:0 "$STAGE/system_root/system/priv-app/MuneotLog/MuneotLog.apk"
    chmod 0644 "$STAGE/system_root/system/priv-app/MuneotLog/MuneotLog.apk"
    setfattr -n security.selinux -v "u:object_r:system_file:s0" "$STAGE/system_root/system/priv-app/MuneotLog/MuneotLog.apk"
    cat > "$STAGE/system_root/system/etc/permissions/privapp-permissions-muneotlog.xml" <<'EOF'
<?xml version="1.0" encoding="utf-8"?>
<permissions>
    <privapp-permissions package="com.muneotos.loggrabber">
        <permission name="android.permission.READ_LOGS" />
    </privapp-permissions>
</permissions>
EOF
    chown 0:0 "$STAGE/system_root/system/etc/permissions/privapp-permissions-muneotlog.xml"
    chmod 0644 "$STAGE/system_root/system/etc/permissions/privapp-permissions-muneotlog.xml"
    setfattr -n security.selinux -v "u:object_r:system_file:s0" "$STAGE/system_root/system/etc/permissions/privapp-permissions-muneotlog.xml"
    echo "  Installed /system/priv-app/MuneotLog (with READ_LOGS privapp-permissions)"
fi

# Native fast-charge refresh. The prebuilt uses the bionic link recipe in build_v34.sh.
XMCHGSHIM_PREBUILT="$REPO/configs/coolapk_fixes/xmchgshim/xmchgshim"
if [ -f "$XMCHGSHIM_PREBUILT" ]; then
    XMCHGSHIM_BIN="$STAGE/system_ext_root/bin/xmchgshim"
    install -o 0 -g 2000 -m 0755 "$XMCHGSHIM_PREBUILT" "$XMCHGSHIM_BIN"
    setfattr -n security.selinux -v "u:object_r:dsu_charger_exec:s0" "$XMCHGSHIM_BIN"
    echo "  Installed native xmchgshim prebuilt"
fi

FASTCHG_RC="$STAGE/system_ext_root/etc/init/muneot_fastchg_uevent.rc"
cat > "$FASTCHG_RC" <<'FASTCHGRC'
on boot
    chown system system /sys/class/power_supply/battery/uevent
    chmod 0664 /sys/class/power_supply/battery/uevent

on property:sys.boot_completed=1
    chown system system /sys/class/power_supply/battery/uevent
    chmod 0664 /sys/class/power_supply/battery/uevent
FASTCHGRC
chown 0:0 "$FASTCHG_RC"
chmod 0644 "$FASTCHG_RC"
setfattr -n security.selinux -v "u:object_r:system_file:s0" "$FASTCHG_RC"

SE_CIL="$STAGE/system_ext_root/etc/selinux/system_ext_sepolicy.cil"
while IFS= read -r rule; do
    if ! grep -Fxq -- "$rule" "$SE_CIL"; then
        printf '\n%s\n' "$rule" >> "$SE_CIL"
    fi
done <<'FASTCHGCIL'
(allow dsu_charger dsu_charger (netlink_kobject_uevent_socket (create bind read getattr getopt setopt)))
(allow dsu_charger vendor_sysfs_battery_supply (file (write)))
(allow init vendor_sysfs_battery_supply (dir (getattr search open read)))
(allow init vendor_sysfs_battery_supply (file (setattr getattr open read write)))
(allow horae dsu_charger_service (service_manager (find)))
(allow horae dsu_charger (binder (call transfer)))
(allow dsu_charger horae (binder (transfer)))
(allow midasd dsu_charger_service (service_manager (find)))
(allow midasd dsu_charger (binder (call transfer)))
(allow dsu_charger midasd (binder (transfer)))
FASTCHGCIL

# V1.6.4 + V2.0.0 LTW: Rootless WeChat Soter (stock Xiaomi SoterService + scoped oplus-framework.jar)
# layered with Redmi K90 Ultra (warsaw) lift-to-wake (xiaomi.sensor.pickup 33171036 + ccd_tilt(22) block).
SOTER_APK="$REPO/configs/coolapk_fixes/soter/SoterService.apk"
LTW_FW_JAR="$REPO/configs/coolapk_fixes/ltw/oplus-framework.jar"
LTW_SVC_JAR="$REPO/configs/coolapk_fixes/ltw/oplus-services.jar"
OPLUS_FW_JAR="$REPO/configs/coolapk_fixes/soter/oplus-framework.jar"
if [ -s "$LTW_FW_JAR" ]; then
    OPLUS_FW_JAR="$LTW_FW_JAR"
fi
test -s "$SOTER_APK" || die "Missing Xiaomi SoterService.apk: $SOTER_APK"
test -s "$OPLUS_FW_JAR" || die "Missing patched oplus-framework.jar: $OPLUS_FW_JAR"

SOTER_DIR="$STAGE/system_ext_root/app/SoterService"
rm -rf "$SOTER_DIR/oat"
mkdir -p "$SOTER_DIR"
chown 0:0 "$SOTER_DIR"
chmod 0755 "$SOTER_DIR"
setfattr -n security.selinux -v "u:object_r:system_file:s0" "$SOTER_DIR"
cp -f "$SOTER_APK" "$SOTER_DIR/SoterService.apk"
chown 0:0 "$SOTER_DIR/SoterService.apk"
chmod 0644 "$SOTER_DIR/SoterService.apk"
setfattr -n security.selinux -v "u:object_r:system_file:s0" "$SOTER_DIR/SoterService.apk"
echo "  Installed stock Xiaomi SoterService.apk into system_ext/app/SoterService (removed donor oat/)"

FW_DIR="$STAGE/system_root/system/framework"
rm -f "$FW_DIR/oplus-framework.jar.fsv_meta" \
      "$FW_DIR/boot-oplus-framework.vdex" \
      "$FW_DIR/boot-oplus-framework.vdex.fsv_meta" \
      "$FW_DIR/arm/boot-oplus-framework."* \
      "$FW_DIR/arm64/boot-oplus-framework."*
cp -f "$OPLUS_FW_JAR" "$FW_DIR/oplus-framework.jar"
chown 0:0 "$FW_DIR/oplus-framework.jar"
chmod 0644 "$FW_DIR/oplus-framework.jar"
setfattr -n security.selinux -v "u:object_r:system_file:s0" "$FW_DIR/oplus-framework.jar"
echo "  Installed patched oplus-framework.jar ($OPLUS_FW_JAR) & cleared stale boot-oplus-framework.* / .fsv_meta"

if [ -s "$LTW_SVC_JAR" ]; then
    rm -f "$FW_DIR/oplus-services.jar.fsv_meta" \
          "$FW_DIR/oat/arm/oplus-services."* \
          "$FW_DIR/oat/arm64/oplus-services."*
    cp -f "$LTW_SVC_JAR" "$FW_DIR/oplus-services.jar"
    chown 0:0 "$FW_DIR/oplus-services.jar"
    chmod 0644 "$FW_DIR/oplus-services.jar"
    setfattr -n security.selinux -v "u:object_r:system_file:s0" "$FW_DIR/oplus-services.jar"
    echo "  Installed LTW-patched oplus-services.jar & cleared stale oplus-services.{odex,vdex,art} / .fsv_meta"
fi

echo "== [2.9/6] Prepare Face Unlock fix: repack odm_a (drop 5 miface) + vendor_a (inject 7 facehal) =="
FACE_SRC="$REPO/configs/coolapk_fixes/facehal/ColorOS/vendor"
test -s "$FACE_SRC/bin/hw/android.hardware.biometrics.face-service.facehal" || die "Missing facehal source in $FACE_SRC"

ODM_MNT="$STAGE/odm_mnt"; VEND_MNT="$STAGE/vend_mnt"
mkdir -p "$ODM_MNT" "$VEND_MNT" "$STAGE/odm_root" "$STAGE/vendor_root"
mount -t erofs -o ro,loop "$STOCK_PARTS/odm_a.img" "$ODM_MNT"
cp -a --preserve=all "$ODM_MNT/." "$STAGE/odm_root/"
umount "$ODM_MNT"
for mf in     bin/hw/mifaced     etc/init/miface.rc     etc/init/miface_start_wait_mitee_boot_completed.rc     etc/vintf/manifest/android.hardware.biometrics.face-v4.xml     lib64/libmiface.so; do
    rm -f "$STAGE/odm_root/$mf"
done
echo "  Removed 5 miface conflict files from odm_root"

# Near-de-thermalize: replace throttled odm thermal-*.conf with thermal-nolimits*.conf
# Strictly preserve thermal-nolimits*.conf, thermal-chg-only*.conf, thermal-odm-map.conf, thermal-map-yanan.conf
NL_CONF="$STAGE/odm_root/etc/thermal-nolimits.conf"
NLY_CONF="$STAGE/odm_root/etc/thermal-nolimits-yanan.conf"
if [ -f "$NL_CONF" ] && [ -f "$NLY_CONF" ]; then
    replaced_cnt=0
    for tf in "$STAGE/odm_root/etc"/thermal-*.conf; do
        [ -f "$tf" ] || continue
        base="${tf##*/}"
        case "$base" in
            thermal-nolimits.conf|thermal-nolimits-yanan.conf|thermal-chg-only.conf|thermal-chg-only-yanan.conf|thermal-odm-map.conf|thermal-map-yanan.conf)
                continue
                ;;
            *-yanan.conf)
                src="$NLY_CONF"
                ;;
            *)
                src="$NL_CONF"
                ;;
        esac
        ctx=$(getfattr -h --only-values -n security.selinux "$tf" 2>/dev/null | tr -d '\0' || true)
        cp -f "$src" "$tf"
        chown 0:0 "$tf"
        chmod 0644 "$tf"
        if [ -n "$ctx" ]; then
            setfattr -n security.selinux -v "$ctx" "$tf"
        else
            setfattr -n security.selinux -v "u:object_r:vendor_configs_file:s0" "$tf"
        fi
        replaced_cnt=$((replaced_cnt + 1))
    done
    echo "  Near-de-thermalized $replaced_cnt odm thermal-*.conf files (preserved nolimits/chg-only/map)"
fi

mount -t erofs -o ro,loop "$STOCK_PARTS/vendor_a.img" "$VEND_MNT"
cp -a --preserve=all "$VEND_MNT/." "$STAGE/vendor_root/"
umount "$VEND_MNT"
# Set ro.soc.model=SM8750 so Settings config_processor_com.android.settings.xml resolves Snapdragon 8 Elite
VEND_PROP="$STAGE/vendor_root/build.prop"
if [ -f "$VEND_PROP" ]; then
    if grep -q '^ro\.soc\.model=' "$VEND_PROP"; then
        sed -i 's|^ro\.soc\.model=.*$|ro.soc.model=SM8750|' "$VEND_PROP"
    else
        printf '\nro.soc.model=SM8750\n' >> "$VEND_PROP"
    fi
    chown 0:0 "$VEND_PROP"
    chmod 0600 "$VEND_PROP"
    setfattr -n security.selinux -v "u:object_r:vendor_file:s0" "$VEND_PROP"
    echo "  Set ro.soc.model=SM8750 in vendor_root/build.prop (0600 0:0 u:object_r:vendor_file:s0)"
fi
cp -f "$FACE_SRC/bin/hw/android.hardware.biometrics.face-service.facehal" "$STAGE/vendor_root/bin/hw/"
chown 0:2000 "$STAGE/vendor_root/bin/hw/android.hardware.biometrics.face-service.facehal"
chmod 0755 "$STAGE/vendor_root/bin/hw/android.hardware.biometrics.face-service.facehal"
setfattr -n security.selinux -v "u:object_r:hal_allocator_default_exec:s0" "$STAGE/vendor_root/bin/hw/android.hardware.biometrics.face-service.facehal"

cp -f "$FACE_SRC/etc/init/android.hardware.biometrics.face-service.facehal.rc" "$STAGE/vendor_root/etc/init/"
cp -f "$FACE_SRC/etc/vintf/manifest/android.hardware.biometrics.face-service.facehal.xml" "$STAGE/vendor_root/etc/vintf/manifest/"
for vf in etc/init/android.hardware.biometrics.face-service.facehal.rc etc/vintf/manifest/android.hardware.biometrics.face-service.facehal.xml; do
    chown 0:0 "$STAGE/vendor_root/$vf"
    chmod 0644 "$STAGE/vendor_root/$vf"
    setfattr -n security.selinux -v "u:object_r:vendor_configs_file:s0" "$STAGE/vendor_root/$vf"
done

for vlib in libfacehal_jni.so libjni_stfaceunlock_api.so libtensorflowlite.so libtensorflowlite_gpu_delegate.so; do
    cp -f "$FACE_SRC/lib64/$vlib" "$STAGE/vendor_root/lib64/$vlib"
    chown 0:0 "$STAGE/vendor_root/lib64/$vlib"
    chmod 0644 "$STAGE/vendor_root/lib64/$vlib"
    setfattr -n security.selinux -v "u:object_r:vendor_file:s0" "$STAGE/vendor_root/lib64/$vlib"
done
echo "  Injected 7 facehal files + verified SELinux xattrs into vendor_root"

echo "== [3/6] Pack EROFS images (lz4hc,9, preserving all UID/GID/mode/security.selinux xattrs) =="
mkfs.erofs -zlz4hc,9 -T 1230768000 --mount-point=/ "$OUT_PARTS/system_a.img" "$STAGE/system_root"
mkfs.erofs -zlz4hc,9 -T 1230768000 --mount-point=/system_ext "$OUT_PARTS/system_ext_a.img" "$STAGE/system_ext_root"
mkfs.erofs -zlz4hc,9 -T 1230768000 --mount-point=/product "$OUT_PARTS/product_a.img" "$STAGE/product_root"
mkfs.erofs -zlz4hc,9 -T 1230768000 --mount-point=/mi_ext "$OUT_PARTS/mi_ext_a.img" "$STAGE/mi_ext_empty"
mkfs.erofs -zlz4hc,9 -T 1230768000 --mount-point=/odm "$OUT_PARTS/odm_a.img" "$STAGE/odm_root"
mkfs.erofs -zlz4hc,9 -T 1230768000 --mount-point=/vendor "$OUT_PARTS/vendor_a.img" "$STAGE/vendor_root"
ls -lh "$OUT_PARTS/"

echo "== [3.5/6] Verify critical SELinux xattrs inside packed system_a.img =="
CHK_MNT="$STAGE/chk_sys_mnt"
mkdir -p "$CHK_MNT"
mount -t erofs -o ro,loop "$OUT_PARTS/system_a.img" "$CHK_MNT"
for check_pair in \
    ".:u:object_r:rootfs:s0" \
    "system:u:object_r:system_file:s0" \
    "my_stock:u:object_r:system_file:s0" \
    "product:u:object_r:rootfs:s0" \
    "system_ext:u:object_r:rootfs:s0" \
    "system/product:u:object_r:system_file:s0" \
    "system/system_ext:u:object_r:system_file:s0" \
    "system/bin/init:u:object_r:init_exec:s0"; do
    rel="${check_pair%%:*}"
    exp="${check_pair#*:}"
    got=$(getfattr -h --only-values -n security.selinux "$CHK_MNT/$rel" 2>/dev/null | tr -d '\0')
    echo "  xattr /$rel = $got (expected $exp)"
    [ "$got" = "$exp" ] || { umount "$CHK_MNT"; die "SELinux label mismatch on /$rel: got '$got' expected '$exp'"; }
done
umount "$CHK_MNT"
mount -t erofs -o ro,loop "$OUT_PARTS/odm_a.img" "$CHK_MNT"
test ! -e "$CHK_MNT/bin/hw/mifaced" || { umount "$CHK_MNT"; die "odm_a still contains mifaced!"; }
test ! -e "$CHK_MNT/etc/vintf/manifest/android.hardware.biometrics.face-v4.xml" || { umount "$CHK_MNT"; die "odm_a still contains face-v4.xml!"; }
umount "$CHK_MNT"
mount -t erofs -o ro,loop "$OUT_PARTS/vendor_a.img" "$CHK_MNT"
got_face=$(getfattr -h --only-values -n security.selinux "$CHK_MNT/bin/hw/android.hardware.biometrics.face-service.facehal" 2>/dev/null | tr -d '\0')
echo "  xattr /vendor/bin/hw/facehal = $got_face"
[ "$got_face" = "u:object_r:hal_allocator_default_exec:s0" ] || { umount "$CHK_MNT"; die "vendor_a facehal xattr mismatch: $got_face"; }
umount "$CHK_MNT"
mount -t erofs -o ro,loop "$OUT_PARTS/system_a.img" "$CHK_MNT"
got_fw=$(getfattr -h --only-values -n security.selinux "$CHK_MNT/system/framework/oplus-framework.jar" 2>/dev/null | tr -d '\0')
[ "$got_fw" = "u:object_r:system_file:s0" ] || { umount "$CHK_MNT"; die "system_a oplus-framework.jar xattr mismatch: $got_fw"; }
cmp -s "$CHK_MNT/system/framework/oplus-framework.jar" "$OPLUS_FW_JAR" || { umount "$CHK_MNT"; die "system_a oplus-framework.jar bytes mismatch!"; }
test ! -e "$CHK_MNT/system/framework/arm64/boot-oplus-framework.oat" || { umount "$CHK_MNT"; die "system_a still contains stale boot-oplus-framework.oat!"; }
test ! -e "$CHK_MNT/system/framework/oplus-framework.jar.fsv_meta" || { umount "$CHK_MNT"; die "system_a still contains stale oplus-framework.jar.fsv_meta!"; }
if [ -s "$LTW_SVC_JAR" ]; then
    got_svc=$(getfattr -h --only-values -n security.selinux "$CHK_MNT/system/framework/oplus-services.jar" 2>/dev/null | tr -d '\0')
    [ "$got_svc" = "u:object_r:system_file:s0" ] || { umount "$CHK_MNT"; die "system_a oplus-services.jar xattr mismatch: $got_svc"; }
    cmp -s "$CHK_MNT/system/framework/oplus-services.jar" "$LTW_SVC_JAR" || { umount "$CHK_MNT"; die "system_a oplus-services.jar bytes mismatch!"; }
    test ! -e "$CHK_MNT/system/framework/oat/arm64/oplus-services.odex" || { umount "$CHK_MNT"; die "system_a still contains stale oplus-services.odex!"; }
    test ! -e "$CHK_MNT/system/framework/oplus-services.jar.fsv_meta" || { umount "$CHK_MNT"; die "system_a still contains stale oplus-services.jar.fsv_meta!"; }
fi
umount "$CHK_MNT"
mount -t erofs -o ro,loop "$OUT_PARTS/system_ext_a.img" "$CHK_MNT"
got_soter=$(getfattr -h --only-values -n security.selinux "$CHK_MNT/app/SoterService/SoterService.apk" 2>/dev/null | tr -d '\0')
[ "$got_soter" = "u:object_r:system_file:s0" ] || { umount "$CHK_MNT"; die "system_ext_a SoterService.apk xattr mismatch: $got_soter"; }
test ! -e "$CHK_MNT/app/SoterService/oat" || { umount "$CHK_MNT"; die "system_ext_a SoterService still contains oat/!"; }
cmp -s "$CHK_MNT/app/SoterService/SoterService.apk" "$SOTER_APK" || { umount "$CHK_MNT"; die "system_ext_a SoterService.apk bytes mismatch!"; }
umount "$CHK_MNT"
echo "EROFS SELINUX XATTR VERIFY OK!"

echo "== [4/6] Assemble Virtual A/B super.img with lpmake.py =="
RAW_SUPER="$BASE/super_raw.img"
python3 "$REPO/scripts/lpmake.py" \
    --device-size "$SUPER_SIZE" \
    --metadata-size 65536 \
    --metadata-slots 3 \
    --block-size 4096 \
    --alignment 1048576 \
    --group-a-max "$GROUP_MAX" \
    --group-b-max "$GROUP_MAX" \
    --virtual-ab \
    --part "odm_a:1:$OUT_PARTS/odm_a.img" \
    --part "system_a:1:$OUT_PARTS/system_a.img" \
    --part "system_dlkm_a:1:$STOCK_PARTS/system_dlkm_a.img" \
    --part "system_ext_a:1:$OUT_PARTS/system_ext_a.img" \
    --part "product_a:1:$OUT_PARTS/product_a.img" \
    --part "mi_ext_a:1:$OUT_PARTS/mi_ext_a.img" \
    --part "vendor_a:1:$OUT_PARTS/vendor_a.img" \
    --part "vendor_dlkm_a:1:$STOCK_PARTS/vendor_dlkm_a.img" \
    --part "mi_product_a:1:$STOCK_PARTS/mi_product_a.img" \
    --part "odm_b:2" \
    --part "system_b:2" \
    --part "system_dlkm_b:2" \
    --part "system_ext_b:2" \
    --part "product_b:2" \
    --part "mi_ext_b:2" \
    --part "vendor_b:2" \
    --part "vendor_dlkm_b:2" \
    --part "mi_product_b:2" \
    -o "$RAW_SUPER"

echo "== [5/6] Verify assembled super.img metadata with lpunpack.py =="
VERIFY_DIR="$STAGE/verify_unpack"
python3 "$REPO/scripts/lpunpack.py" "$RAW_SUPER" "$VERIFY_DIR" | grep -E "geo magic|hdr magic|group |PART |DONE "
for p in system_a system_ext_a product_a odm_a vendor_a; do
    test -s "$VERIFY_DIR/${p}.img" || die "Verify failed: missing ${p}.img"
done
echo "LPUNPACK VERIFY OK!"

echo "== [6/6] Convert to sparse & compress super.img.zst inside WSL ext4, then export safely to E: =="
SPARSE_SUPER="$BASE/super_sparse.img"
ZST_WSL="$BASE/super.img.zst"
img2simg "$RAW_SUPER" "$SPARSE_SUPER"
rm -f "$RAW_SUPER"
zstd -T4 -3 --force "$SPARSE_SUPER" -o "$ZST_WSL"
rm -f "$SPARSE_SUPER"
sync
echo 3 > /proc/sys/vm/drop_caches
dd if="$ZST_WSL" of="$RELEASE_DIR/images/super.img.zst" bs=16M status=none
rm -f "$ZST_WSL" "$RELEASE_DIR/images/super.img"

if [ -d "$STOCK_ROM/images" ]; then
    cp -a "$STOCK_ROM/images/boot.img" "$RELEASE_DIR/images/boot.img"
    cp -a "$STOCK_ROM/images/init_boot.img" "$RELEASE_DIR/images/init_boot.img"
fi
if [ -f "$REPO/configs/vbmeta/vbmeta_disabled.img" ] && [ -f "$REPO/configs/vbmeta/vbmeta_system_disabled.img" ]; then
    cp -f "$REPO/configs/vbmeta/vbmeta_disabled.img" "$RELEASE_DIR/images/vbmeta.img"
    cp -f "$REPO/configs/vbmeta/vbmeta_system_disabled.img" "$RELEASE_DIR/images/vbmeta_system.img"
    echo "  Installed verified unsigned flags=3 vbmeta.img & vbmeta_system.img into release images/"
fi
if [ ! -f "$RELEASE_DIR/bin/windows/fastboot.exe" ] && [ -d "$STOCK_ROM/bin" ]; then
    cp -a "$STOCK_ROM/bin/." "$RELEASE_DIR/bin/"
fi
if [ -d "$STOCK_ROM/windows-driver(驱动)" ] && [ ! -d "$RELEASE_DIR/windows-driver(驱动)" ]; then
    cp -a "$STOCK_ROM/windows-driver(驱动)" "$RELEASE_DIR/"
fi

ls -lh "$RELEASE_DIR/images/"
echo "RELEASE_ROM_BUILD_OK"
