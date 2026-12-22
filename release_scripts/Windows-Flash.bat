@echo off
setlocal enabledelayedexpansion
cd /d "%~dp0"
title MuneotOS V2.0.0 - Redmi K90 Ultra (warsaw) 正式版刷机工具

set "FB=%~dp0bin\windows\fastboot.exe"
set "ZSTD=%~dp0bin\windows\zstd.exe"
set "IMG=%~dp0images"
set "STAMP=%IMG%\.super_img.stamp"
set "TMP_SUPER=%IMG%\super.img.tmp"
set "SLOT_LOG=%TEMP%\muneot_slot_%RANDOM%.log"

echo ====================================================================
echo   MuneotOS V2.0.0  ^|  Redmi K90 Ultra (warsaw) 正式版线刷工具
echo ====================================================================
echo.
echo   [安全说明]
echo   - 刷机前请确认已解锁 Bootloader，并在电脑安装好 Fastboot 驱动。
echo   - 首次刷入建议先双击 [1-备份原厂关键分区(ADB-Root).bat] 留存备份。
echo   - 本脚本严禁触碰 persist / modemst / fsg / fsc / devinfo / frp。
echo   - 注意: [Y] 模式会同时刷入双槽位 recovery_ab (卡刷包不会覆盖 REC)。
echo.
echo   请选择刷机模式:
echo     [Y] 首次全新安装 (通刷官方 OS4.0.8.0 底包 + 刷 recovery_ab + 清除数据)
echo     [N] 保留数据升级 (保数据 + 保 A 槽 Root: 仅刷 super, 不动 boot/init_boot/recovery)
echo.
set /p "WIPE_DATA=请输入 Y 或 N 后按回车: "
if /i "%WIPE_DATA%"=="Y" goto :MODE_OK
if /i "%WIPE_DATA%"=="N" goto :MODE_OK
echo [错误] 输入无效，请输入 Y 或 N。
pause
exit /b 1

:MODE_OK
echo.
echo [1/6] 检测 Fastboot 设备...
"%FB%" getvar product 2>&1 | findstr /i "warsaw" >nul
if errorlevel 1 (
    echo [错误] 未检测到 Redmi K90 Ultra 设备，请将手机进入 Fastboot 模式后重试！
    pause
    exit /b 1
)
"%FB%" getvar unlocked 2>&1 | findstr /i "yes" >nul
if errorlevel 1 (
    echo [错误] 检测到 Bootloader 未解锁，无法刷入！
    pause
    exit /b 1
)
echo   设备校验通过: Redmi K90 Ultra [warsaw] / BL 已解锁

echo.
echo [2/6] 准备 super.img 镜像...
if not exist "%IMG%\super.img.zst" (
    if not exist "%IMG%\super.img" (
        echo [错误] 缺少 images\super.img.zst 或 images\super.img 文件！
        pause
        exit /b 1
    )
    echo   检测到 images\super.img（无 zst 压缩包），直接使用。
    goto :SUPER_READY
)
set "CUR_ZST="
for %%F in ("%IMG%\super.img.zst") do set "CUR_ZST=%%~zF_%%~tF"
set "CUR_RAW="
if exist "%IMG%\super.img" for %%F in ("%IMG%\super.img") do set "CUR_RAW=%%~zF"
set "CUR_STAMP=!CUR_ZST!_!CUR_RAW!"
set "OLD_STAMP="
if exist "%STAMP%" set /p "OLD_STAMP="<"%STAMP%"
if exist "%IMG%\super.img" if not "!CUR_RAW!"=="" if "!OLD_STAMP!"=="!CUR_STAMP!" (
    echo   检测到与当前 super.img.zst 匹配的已解压 super.img，跳过重复解压。
    goto :SUPER_READY
)
echo   正在解压 super.img.zst 到临时文件，请耐心等待约 30-60 秒...
if exist "%TMP_SUPER%" del /f /q "%TMP_SUPER%" >nul 2>&1
"%ZSTD%" -d -f "%IMG%\super.img.zst" -o "%TMP_SUPER%"
if errorlevel 1 (
    if exist "%TMP_SUPER%" del /f /q "%TMP_SUPER%" >nul 2>&1
    echo [错误] super.img.zst 解压失败，请检查磁盘剩余空间是否大于 12 GB！
    pause
    exit /b 1
)
move /y "%TMP_SUPER%" "%IMG%\super.img" >nul || goto :FAIL
for %%F in ("%IMG%\super.img") do set "CUR_RAW=%%~zF"
>"%STAMP%" echo !CUR_ZST!_!CUR_RAW!

:SUPER_READY
echo.
echo [3/6] 准备底层与校验分区...
if /i "%WIPE_DATA%"=="Y" goto :FLASH_FULL_FW

echo   [保留数据/Root 模式] 不刷写 boot / init_boot / vbmeta / recovery，仅更新 super 系统分区...
goto :FLASH_SUPER

:FLASH_FULL_FW
echo   [首次全新安装] 正在通刷官方 OS4.0.8.0 全套底层与 recovery_ab...
"%FB%" flash abl_ab "%IMG%\abl.elf" || goto :FAIL
"%FB%" flash xbl_ab "%IMG%\xbl_s.melf" || goto :FAIL
"%FB%" flash xbl_config_ab "%IMG%\xbl_config.elf" || goto :FAIL
"%FB%" flash cpucp_dtb_ab "%IMG%\cpucp_dtbs.elf" || goto :FAIL
"%FB%" flash shrm_ab "%IMG%\shrm.elf" || goto :FAIL
"%FB%" flash aop_ab "%IMG%\aop.mbn" || goto :FAIL
"%FB%" flash aop_config_ab "%IMG%\aop_devcfg.mbn" || goto :FAIL
"%FB%" flash tz_ab "%IMG%\tz.mbn" || goto :FAIL
"%FB%" flash devcfg_ab "%IMG%\devcfg.mbn" || goto :FAIL
"%FB%" flash featenabler_ab "%IMG%\featenabler.mbn" || goto :FAIL
"%FB%" flash hyp_ab "%IMG%\hypvmperformance.mbn" || goto :FAIL
"%FB%" flash uefi_ab "%IMG%\uefi.elf" || goto :FAIL
"%FB%" flash uefisecapp_ab "%IMG%\uefi_sec.mbn" || goto :FAIL
"%FB%" flash spuservice_ab "%IMG%\spu_service.mbn" || goto :FAIL
"%FB%" flash modem_ab "%IMG%\NON-HLOS.bin" || goto :FAIL
"%FB%" flash modemfirmware_ab "%IMG%\MODEM-FW.bin" || goto :FAIL
"%FB%" flash bluetooth_ab "%IMG%\BTFM.bin" || goto :FAIL
"%FB%" flash idmanager_ab "%IMG%\idmanager.mbn" || goto :FAIL
"%FB%" flash dsp_ab "%IMG%\dspso.bin" || goto :FAIL
"%FB%" flash keymaster_ab "%IMG%\keymint.mbn" || goto :FAIL
"%FB%" flash qupfw_ab "%IMG%\qupv3fw.elf" || goto :FAIL
"%FB%" flash multiimgoem_ab "%IMG%\multi_image.mbn" || goto :FAIL
"%FB%" flash multiimgqti_ab "%IMG%\multi_image_qti.mbn" || goto :FAIL
"%FB%" flash cpucp_ab "%IMG%\cpucp.elf" || goto :FAIL
"%FB%" flash pdp_cdb_ab "%IMG%\pdp_cdb.elf" || goto :FAIL
"%FB%" flash soccp_debug_ab "%IMG%\sdi.mbn" || goto :FAIL
"%FB%" flash soccp_dcd_ab "%IMG%\dcd.mbn" || goto :FAIL
"%FB%" flash pdp_ab "%IMG%\pdp.elf" || goto :FAIL
"%FB%" flash xbl_ramdump_ab "%IMG%\XblRamdump.elf" || goto :FAIL
"%FB%" flash imagefv_ab "%IMG%\imagefv.elf" || goto :FAIL
"%FB%" flash pvmfw_ab "%IMG%\pvmfw.img" || goto :FAIL
"%FB%" flash init_boot_ab "%IMG%\init_boot.img" || goto :FAIL
"%FB%" flash vendor_boot_ab "%IMG%\vendor_boot.img" || goto :FAIL
"%FB%" flash dtbo_ab "%IMG%\dtbo.img" || goto :FAIL
"%FB%" flash vm-bootsys_ab "%IMG%\vm-bootsys.img" || goto :FAIL
"%FB%" flash recovery_ab "%IMG%\recovery.img" || goto :FAIL
"%FB%" flash boot_ab "%IMG%\boot.img" || goto :FAIL
"%FB%" --disable-verity --disable-verification flash vbmeta_a "%IMG%\vbmeta.img" || goto :FAIL
"%FB%" --disable-verity --disable-verification flash vbmeta_b "%IMG%\vbmeta.img" || goto :FAIL
"%FB%" --disable-verity --disable-verification flash vbmeta_system_a "%IMG%\vbmeta_system.img" || goto :FAIL
"%FB%" --disable-verity --disable-verification flash vbmeta_system_b "%IMG%\vbmeta_system.img" || goto :FAIL

:FLASH_SUPER
echo.
echo [4/6] 正在刷入 MuneotOS V2.0.0 系统镜像 super 分区 (耗时约 1-5 分钟)...
"%FB%" flash super "%IMG%\super.img" || goto :FAIL

echo.
if /i "%WIPE_DATA%"=="Y" (
    echo [5/6] 正在清除用户数据 userdata 与 metadata ...
    "%FB%" erase userdata || goto :FAIL
    "%FB%" erase metadata || goto :FAIL
) else (
    echo [5/6] 保留数据/Root 模式：不清除数据，完整保留应用与 A 槽现有 Root。
)

echo.
echo [6/6] 刷机全部完成，切换并严格校验活动槽位 A 后重启 MuneotOS V2.0.0 ...
"%FB%" set_active a || goto :FAIL
"%FB%" getvar current-slot > "%SLOT_LOG%" 2>&1
if errorlevel 1 (
    type "%SLOT_LOG%"
    del /f /q "%SLOT_LOG%" >nul 2>&1
    echo [警告] getvar current-slot 失败，请手动确认槽位后再重启！
    pause
    exit /b 1
)
findstr /I /X /C:"current-slot: a" "%SLOT_LOG%" >nul
if errorlevel 1 (
    type "%SLOT_LOG%"
    del /f /q "%SLOT_LOG%" >nul 2>&1
    echo [警告] 回读槽位不是 current-slot: a，已中止自动重启！
    pause
    exit /b 1
)
del /f /q "%SLOT_LOG%" >nul 2>&1
"%FB%" reboot || goto :FAIL
echo.
echo ====================================================================
echo   刷机成功！首次开机约需 1-3 分钟，请耐心等待。
echo ====================================================================
pause
exit /b 0

:FAIL
if exist "%SLOT_LOG%" del /f /q "%SLOT_LOG%" >nul 2>&1
echo.
echo [错误] 刷机过程中出现异常，已中止！请检查连接与上方报错后重试。
pause
exit /b 1
