@echo off
setlocal enabledelayedexpansion
TITLE Redmi K90 Ultra ColorOS 17 正式线刷包 [请勿点击窗口文字区域，卡住按回车恢复]
color 0B

if exist "%~dp0bin\windows" set "PATH=%~dp0bin\windows;%PATH%"
if not exist "%~dp0bin\windows\fastboot.exe" (
    echo [错误] 未找到 bin\windows\fastboot.exe，请先将刷机包完整解压为文件夹！
    pause
    exit /b 1
)

echo ========================================================================================
echo ========================================================================================
echo.
echo  [刷前必读]
echo   1. 请先运行 1-备份原厂关键分区(ADB-Root).bat 备份原厂关键分区，并自行备份重要个人数据。
echo   2. 本包【不改动】原厂 boot / init_boot / vendor_boot / dtbo / recovery / 基带，刷入 super、vbmeta 及纯净原厂 boot 与 init_boot（清除旧 Root 痕迹）。
echo   3. 请将手机关机后长按 音量- 加 电源键 进入 FASTBOOT 模式，使用原装数据线连接电脑。
echo   4. 解压 super.img.zst 需当前磁盘预留约 12 GB 可用空间；刷机前请关闭其他手机助手或工具箱。
echo ========================================================================================
echo.

echo [1/5] 正在检测 Fastboot 设备与机型锁状态，如卡在这里请确认手机已进 Fastboot 并装好驱动...
fastboot getvar product > "%TEMP%\fb_prod.tmp" 2>&1
set "DEV_PROD="
for /f "tokens=2 delims=: " %%a in ('findstr /i "product:" "%TEMP%\fb_prod.tmp"') do set "DEV_PROD=%%a"
del /f /q "%TEMP%\fb_prod.tmp" >nul 2>&1

if /i not "!DEV_PROD!"=="warsaw" (
    echo [安全拦截] 检测到机型为 "!DEV_PROD!"，不是 Redmi K90 Ultra warsaw！已中止刷入。
    pause
    exit /b 1
)

fastboot getvar unlocked > "%TEMP%\fb_unlk.tmp" 2>&1
set "DEV_UNLOCK="
for /f "tokens=2 delims=: " %%a in ('findstr /i "unlocked:" "%TEMP%\fb_unlk.tmp"') do set "DEV_UNLOCK=%%a"
del /f /q "%TEMP%\fb_unlk.tmp" >nul 2>&1

if /i not "!DEV_UNLOCK!"=="yes" (
    echo [安全拦截] 检测到 Bootloader 未解锁 unlocked=!DEV_UNLOCK!！已中止刷入。
    pause
    exit /b 1
)
echo [通过] 已确认目标设备: warsaw，Bootloader 已解锁
echo.

if exist "%~dp0images\super.img.zst" (
    if not exist "%~dp0images\super.img" (
        echo [2/5] 正在解压 images\super.img.zst 到 images\super.img，请稍候...
        zstd -d "%~dp0images\super.img.zst" -o "%~dp0images\super.img"
        if errorlevel 1 (
            echo [错误] super.img.zst 解压失败，请检查磁盘剩余空间！
            pause
            exit /b 1
        )
    )
)
if not exist "%~dp0images\super.img" (
    echo [错误] 缺少 images\super.img！
    pause
    exit /b 1
)

echo.
echo 请选择刷入模式：
echo   [Y] 首次从 HyperOS 刷入 ColorOS 17，清除 userdata 与 metadata，绝不清除 FRP
echo   [N] 本地优化无损升级，保留全部应用与个人数据，仅更新 super 与 vbmeta
set /p wipeData="请输入 Y 或 N 并回车: "
echo.

echo [3/5] 正在刷入 super 分区，请勿断开数据线，约需 1-3 分钟...
fastboot flash super "%~dp0images\super.img"
if errorlevel 1 (
    echo [失败] super 分区刷入失败！请检查数据线或 USB 接口后重试，或运行回滚脚本。
    pause
    exit /b 1
)

echo.
echo [4/5] 正在刷入 vbmeta_a 关闭 dm-verity 校验 与 vbmeta_system_a...
fastboot --disable-verity --disable-verification flash vbmeta_a "%~dp0images\vbmeta.img"
if errorlevel 1 (
    echo [失败] vbmeta_a 刷入失败！
    pause
    exit /b 1
)
fastboot flash vbmeta_system_a "%~dp0images\vbmeta_system.img"
if errorlevel 1 (
    echo [失败] vbmeta_system_a 刷入失败！
    pause
    exit /b 1
)
echo.
echo [4.2/5] 正在刷入纯净原厂 boot_a 与 init_boot_a 恢复无 Root 原厂内核...
fastboot flash boot_a "%~dp0images\boot.img"
if errorlevel 1 (
    echo [失败] boot_a 刷入失败！
    pause
    exit /b 1
)
fastboot flash init_boot_a "%~dp0images\init_boot.img"
if errorlevel 1 (
    echo [失败] init_boot_a 刷入失败！
    pause
    exit /b 1
)

if /i "!wipeData!"=="y" (
    echo.
    echo [4.5/5] 首次刷机：正在清除 userdata 与 metadata，保留 FRP...
    fastboot erase userdata
    if errorlevel 1 (
        echo [警告] erase userdata 返回异常，请检查！
        pause
        exit /b 1
    )
    fastboot erase metadata
    if errorlevel 1 (
        echo [警告] erase metadata 返回异常，请检查！
        pause
        exit /b 1
    )
)

echo.
echo [5/5] 正在锁定 A 槽并重启手机...
fastboot set_active a
if errorlevel 1 (
    echo [失败] set_active a 失败！
    pause
    exit /b 1
)
fastboot reboot
echo.
echo ========================================================================================
echo  刷入完成！手机正在重启进入 ColorOS 17，首次开机约 1-2 分钟。
echo  如需回退原厂 HyperOS 4，进入 Fastboot 运行 9-一键回滚原厂HyperOS.bat 即可。
echo ========================================================================================
pause
exit /b 0
