@echo off
setlocal enabledelayedexpansion
TITLE Redmi K90 Ultra 一键回滚原厂 HyperOS 4
color 0C

if exist "%~dp0bin\windows" set "PATH=%~dp0bin\windows;%PATH%"
set "STOCK_DIR=E:\museeee\K90U 4.0.11.0[862DE]\images"

echo ============================================================================
echo  Redmi K90 Ultra warsaw 一键回滚原厂 HyperOS 4 [Fastboot 模式]
echo  默认读取原厂镜像目录: %STOCK_DIR%
echo ============================================================================
echo.

fastboot getvar product > "%TEMP%\fb_prod.tmp" 2>&1
set "DEV_PROD="
for /f "tokens=2 delims=: " %%a in ('findstr /i "product:" "%TEMP%\fb_prod.tmp"') do set "DEV_PROD=%%a"
del /f /q "%TEMP%\fb_prod.tmp" >nul 2>&1

if /i not "!DEV_PROD!"=="warsaw" (
    echo [安全拦截] 检测到机型为 "!DEV_PROD!"，不是 warsaw！已中止。
    pause
    exit /b 1
)

if not exist "%STOCK_DIR%\super.img" (
    if exist "%STOCK_DIR%\super.img.zst" (
        echo 正在解压原厂 super.img.zst ...
        zstd -d "%STOCK_DIR%\super.img.zst" -o "%STOCK_DIR%\super.img"
        if errorlevel 1 (
            echo [错误] 解压失败！
            pause
            exit /b 1
        )
    ) else (
        echo [错误] 未找到原厂 super.img 或 super.img.zst，请检查 STOCK_DIR 路径！
        pause
        exit /b 1
    )
)

echo [1/3] 正在刷回原厂 super ...
fastboot flash super "%STOCK_DIR%\super.img"
if errorlevel 1 (
    echo [失败] super 回滚失败！
    pause
    exit /b 1
)

echo [2/3] 正在刷回原厂 vbmeta_a 与 vbmeta_system_a ...
if exist "%~dp0backup_stock\vbmeta_a.img" (
    fastboot flash vbmeta_a "%~dp0backup_stock\vbmeta_a.img"
) else (
    fastboot flash vbmeta_a "%STOCK_DIR%\vbmeta.img"
)
if errorlevel 1 (
    echo [失败] vbmeta_a 回滚失败！
    pause
    exit /b 1
)

if exist "%~dp0backup_stock\vbmeta_system_a.img" (
    fastboot flash vbmeta_system_a "%~dp0backup_stock\vbmeta_system_a.img"
) else (
    fastboot flash vbmeta_system_a "%STOCK_DIR%\vbmeta_system.img"
)
if errorlevel 1 (
    echo [失败] vbmeta_system_a 回滚失败！
    pause
    exit /b 1
)

set /p wipeBack="是否清除 userdata 与 metadata 以干净回到原厂系统？[Y/N]: "
if /i "!wipeBack!"=="y" (
    fastboot erase userdata
    fastboot erase metadata
)

echo [3/3] 锁定 A 槽并重启回原厂 HyperOS 4 ...
fastboot set_active a
fastboot reboot
echo 回滚完成！
pause
