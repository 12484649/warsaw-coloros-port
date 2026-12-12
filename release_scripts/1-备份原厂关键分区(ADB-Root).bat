@echo off
setlocal enabledelayedexpansion
TITLE Redmi K90 Ultra 原厂关键分区备份工具 (ADB Root)
color 0E

set "ADB=%~dp0bin\windows\adb.exe"
set "OUT=%~dp0backup_stock"
mkdir "%OUT%" 2>nul

echo ============================================================================
echo  刷入正式包前强烈建议先在原厂 HyperOS (已开 USB 调试 + Root) 备份关键分区！
echo  备份目录: %OUT%
echo ============================================================================
echo.
"%ADB%" wait-for-device
for %%p in (vbmeta_a vbmeta_b vbmeta_system_a vbmeta_system_b boot_a init_boot_a vendor_boot_a dtbo_a persist modemst1 modemst2 fsg fsc devinfo) do (
    echo 正在备份 %%p ...
    "%ADB%" shell "su -c 'dd if=/dev/block/by-name/%%p of=/data/local/tmp/%%p.img bs=4M 2>/dev/null && chmod 644 /data/local/tmp/%%p.img'"
    "%ADB%" pull "/data/local/tmp/%%p.img" "%OUT%\%%p.img"
    "%ADB%" shell "su -c 'rm -f /data/local/tmp/%%p.img'"
)
echo.
echo 全部关键分区备份完成！请妥善保管 backup_stock 文件夹。
dir "%OUT%"
pause
