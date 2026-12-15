@echo off
setlocal enabledelayedexpansion
cd /d "%~dp0"
title MuneotOS V1.6.4 - Redmi K90 Ultra (warsaw) ��ʽ��ˢ����

set "FB=%~dp0bin\windows\fastboot.exe"
set "ZSTD=%~dp0bin\windows\zstd.exe"
set "IMG=%~dp0images"

echo ====================================================================
echo   MuneotOS V1.6.4  ^|  Redmi K90 Ultra (warsaw) ��ʽ��ˢ��
echo ====================================================================
echo.
echo   [��ȫ˵��]
echo   - ˢ��ǰ��ȷ���ѽ��� Bootloader�����ڵ��԰�װ�� Fastboot ����
echo   - �״�ˢ�뽨����˫�� [1-����ԭ���ؼ�����] ��汾���ֿⱸ��
echo   - ���ű��������� persist / modemst / fsg / fsc / devinfo / frp
echo.
echo   ��ѡ��ˢ��ģʽ:
echo     [Y] �״�ȫ�°�װ [�Ƽ�: ͨˢ���ٷ� OS4.0.8.0 �ײ� + ����û�����]
echo     [N] ������������ [������ + �� Root: ������ϵͳ, ������ boot/init_boot]
echo.
set /p "WIPE_DATA=������ Y �� N �󰴻س�: "
if /i "%WIPE_DATA%"=="Y" goto :MODE_OK
if /i "%WIPE_DATA%"=="N" goto :MODE_OK
echo [����] ������Ч�������� Y �� N��
pause
exit /b 1

:MODE_OK
echo.
echo [1/6] ��� Fastboot �豸...
"%FB%" getvar product 2>&1 | findstr /i "warsaw" >nul
if errorlevel 1 (
    echo [����] δ��⵽ Redmi K90 Ultra �豸���뽫�ֻ����� Fastboot ģʽ�����ԣ�
    pause
    exit /b 1
)
"%FB%" getvar unlocked 2>&1 | findstr /i "yes" >nul
if errorlevel 1 (
    echo [����] ��⵽ Bootloader δ�������޷�ˢ�룡
    pause
    exit /b 1
)
echo   �豸У��ͨ��: Redmi K90 Ultra [warsaw] / BL �ѽ���

echo.
echo [2/6] ׼�� super.img ����...
if not exist "%IMG%\super.img" (
    if not exist "%IMG%\super.img.zst" (
        echo [����] ȱ�� images\super.img.zst �ļ���
        pause
        exit /b 1
    )
    echo   ���ڽ�ѹ super.img.zst�������ĵȴ�Լ 30-60 ��...
    "%ZSTD%" -d -f "%IMG%\super.img.zst" -o "%IMG%\super.img"
    if errorlevel 1 (
        echo [����] super.img.zst ��ѹʧ�ܣ��������ʣ��ռ��Ƿ���� 12 GB��
        pause
        exit /b 1
    )
) else (
    echo   ��⵽�ѽ�ѹ�� images\super.img��ֱ��ʹ�á�
)

echo.
echo [3/6] �л��� A ��λ��׼���ײ���У�����...
"%FB%" set_active a

if /i "%WIPE_DATA%"=="Y" goto :FLASH_FULL_FW

echo   [���� Root ����ģʽ] ������� boot / init_boot / vbmeta�������� super ϵͳ����...
goto :FLASH_SUPER

:FLASH_FULL_FW
echo   [�״�ͨˢģʽ] ����ͨˢ���ٷ� OS4.0.8.0 �����ײ�̼�...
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
"%FB%" flash xbl_sc_test_mode "%IMG%\xbl_sc_test_mode.bin" || goto :FAIL
"%FB%" flash logfs "%IMG%\logfs_ufs_8mb.bin" || goto :FAIL
"%FB%" flash storsec "%IMG%\storsec.mbn" || goto :FAIL
"%FB%" flash toolsfv "%IMG%\tools.fv" || goto :FAIL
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
echo [4/6] ����ˢ�� MuneotOS V1.6.4 ϵͳ���� super ���� [��ʱԼ 1-2 ����]...
"%FB%" flash super "%IMG%\super.img" || goto :FAIL

echo.
if /i "%WIPE_DATA%"=="Y" (
    echo [5/6] ��������û����� userdata �� metadata ...
    "%FB%" erase userdata || goto :FAIL
    "%FB%" erase metadata || goto :FAIL
) else (
    echo [5/6] ���� Root ����ģʽ������������ݣ�����ȫ��Ӧ�á������� Root��
)

echo.
echo [6/6] ˢ��ȫ����ɣ������������ MuneotOS V1.6.4 ...
"%FB%" set_active a
"%FB%" reboot
echo.
echo ====================================================================
echo   ˢ���ɹ����״ο���Լ�� 1-3 ���ӣ������ĵȴ���
echo ====================================================================
pause
exit /b 0

:FAIL
echo.
echo [����] ˢ������г����쳣������ֹ���������������������������ԡ�
pause
exit /b 1