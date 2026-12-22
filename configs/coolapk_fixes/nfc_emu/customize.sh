ui_print "- MuneotOS 门禁卡模拟 (NFC UID 模拟器) v1.4 分发版"
ui_print "- 正在初始化 /data/adb/muneot_nfc ..."
mkdir -p /data/adb/muneot_nfc
if [ ! -f /odm/etc/libnfc-nxp.conf ]; then
    ui_print "! 警告：未找到 /odm/etc/libnfc-nxp.conf（可能非 NXP NFC 芯片或路径不兼容）"
elif [ ! -s /data/adb/muneot_nfc/libnfc-nxp.conf.orig ]; then
    if ! grep -q " /odm/etc/libnfc-nxp.conf " /proc/mounts 2>/dev/null; then
        cp -f /odm/etc/libnfc-nxp.conf /data/adb/muneot_nfc/libnfc-nxp.conf.orig
        ui_print "- 已备份原厂 /odm/etc/libnfc-nxp.conf"
    fi
fi
[ -f /data/adb/muneot_nfc/cards.tsv ] || : > /data/adb/muneot_nfc/cards.tsv
set_perm "$MODPATH/muneot_nfc.sh" 0 0 0755
set_perm "$MODPATH/post-fs-data.sh" 0 0 0755
set_perm "$MODPATH/uninstall.sh" 0 0 0755
if [ -d "$MODPATH/system" ]; then
    set_perm_recursive "$MODPATH/system" 0 0 0755 0644
    ui_print "- 已内置桌面应用「门禁卡」(system/app/MuneotNfcEmu)"
fi
ui_print "- 安装完成！请重启手机使内置桌面应用「门禁卡」生效。"
ui_print "- 首次打开「门禁卡」前，请在 KernelSU / Magisk / APatch 超级用户中为其授予 Root 权限。"
ui_print "- 也可直接在 KernelSU 管理器的模块 [WebUI] 中管理/切换门禁卡。"
ui_print "- 支持贴卡自动扫描 4 字节(8 位) 或 7 字节(14 位) UID，热切换无需重启。"
ui_print "- 仅适用于未加密普通 UID 门禁卡（加密扇区/交通卡需回原厂 HyperOS）。"
