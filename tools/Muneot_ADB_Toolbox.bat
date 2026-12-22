@echo off
setlocal enabledelayedexpansion
title Muneot 小白专属 ADB 与刷机工具箱 v1.2

:FIND_TOOLS
set "ADB="
set "FB="

if exist "%~dp0adb.exe" set "ADB=%~dp0adb.exe"
if not defined ADB if exist "%~dp0platform-tools\adb.exe" set "ADB=%~dp0platform-tools\adb.exe"
if not defined ADB if exist "%~dp0..\release_scripts\tools\adb.exe" set "ADB=%~dp0..\release_scripts\tools\adb.exe"
if not defined ADB if exist "E:\museeee\Warsaw_ColorOS17_V1_Flash\bin\windows\adb.exe" set "ADB=E:\museeee\Warsaw_ColorOS17_V1_Flash\bin\windows\adb.exe"
if not defined ADB (
    for /f "delims=" %%i in ('where adb.exe 2^>nul') do (
        if not defined ADB set "ADB=%%i"
    )
)

if exist "%~dp0fastboot.exe" set "FB=%~dp0fastboot.exe"
if not defined FB if exist "%~dp0platform-tools\fastboot.exe" set "FB=%~dp0platform-tools\fastboot.exe"
if not defined FB if exist "E:\museeee\Warsaw_ColorOS17_V1_Flash\bin\windows\fastboot.exe" set "FB=E:\museeee\Warsaw_ColorOS17_V1_Flash\bin\windows\fastboot.exe"
if not defined FB (
    for /f "delims=" %%i in ('where fastboot.exe 2^>nul') do (
        if not defined FB set "FB=%%i"
    )
)

if defined ADB if defined FB goto :MENU

:: 只要缺少 adb 或 fastboot，自动在线下载官方 platform-tools 到当前目录
cls
echo ============================================================
echo   [环境检测] 未检测到完整的 adb.exe / fastboot.exe
echo   正在自动从 Google 官方下载 Android Platform-Tools...
echo   保存目录: %~dp0platform-tools\
echo ============================================================
echo.
set "PT_ZIP=%TEMP%\platform-tools-latest-windows.zip"
set "PT_URL=https://dl.google.com/android/repository/platform-tools-latest-windows.zip"

powershell -NoProfile -ExecutionPolicy Bypass -Command "try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; Invoke-WebRequest -Uri '%PT_URL%' -OutFile '%PT_ZIP%' -UseBasicParsing; exit 0 } catch { Write-Host $_.Exception.Message; exit 1 }"
if errorlevel 1 (
    echo.
    echo [下载失败] 无法连接 Google 官方源，请检查网络/代理后重试，
    echo            或手动把 adb.exe 与 fastboot.exe 放到工具箱同目录。
    pause
    exit /b 1
)

echo.
echo   下载完成，正在解压到 %~dp0platform-tools\ ...
powershell -NoProfile -ExecutionPolicy Bypass -Command "Expand-Archive -Path '%PT_ZIP%' -DestinationPath '%~dp0' -Force"
del /f /q "%PT_ZIP%" 2>nul

if exist "%~dp0platform-tools\adb.exe" if exist "%~dp0platform-tools\fastboot.exe" (
    set "ADB=%~dp0platform-tools\adb.exe"
    set "FB=%~dp0platform-tools\fastboot.exe"
    echo   [成功] ADB 与 Fastboot 在线安装完成！
    ping -n 2 127.0.0.1 >nul
    goto :MENU
)

echo.
echo [错误] 解压后仍未找到 adb.exe / fastboot.exe，请手动检查目录。
pause
exit /b 1

:MENU
cls
echo ============================================================
echo        Muneot 小白专属 ADB 与刷机工具箱 v1.2
echo ============================================================
echo   ADB 路径: %ADB%
if defined FB (
    echo   FB  路径: %FB%
) else (
    echo   FB  路径: 未找到 fastboot.exe ^(Fastboot功能将不可用^)
)
echo ============================================================
echo   --- 日常 ADB 功能 (开机连接 USB调试) ---
echo   [1] 检查手机连接状态 (型号 / 系统版本 / 电量 / Root)
echo   [2] 一键安装 APK 软件 (支持拖入 .apk 文件)
echo   [3] 传文件到手机 (拖入文件存至手机 Download)
echo   [4] 手机截图并保存到电脑桌面
echo   [5] 重启手机 (正常重启 / Fastboot / Fastbootd / Recovery)
echo   [6] 搜索并卸载或停用应用 (可查包名)
echo   [7] 一键抓取系统日志到电脑桌面 (排错专用)
echo   [8] 无线 ADB 连接 (同一 Wi-Fi 免数据线)
echo   [9] 恢复默认分辨率与 DPI (改错显示一键救回)
echo.
echo   --- 刷机常用功能 (Fastboot / Recovery) ---
echo   [10] Fastboot 刷机状态检测 (机型 / BL解锁 / 当前A/B槽位)
echo   [11] 切换 A/B 活动槽位 (Slot A / Slot B)
echo   [12] 一键刷入 Boot / Init_Boot (Magisk/KSU 修补镜像)
echo   [13] 一键刷入 Recovery 或 ADB Sideload 卡刷包
echo   [14] Fastboot 清除用户数据 (换包必清 Data，带二次确认)
echo   [15] 进入手动命令行模式 (自由输入 adb / fastboot 命令)
echo   [0]  退出工具箱
echo ============================================================
set "CHOICE="
set /p "CHOICE=请输入数字 (0-15) 后按回车: "

if "%CHOICE%"=="1" goto :CHECK_DEVICE
if "%CHOICE%"=="2" goto :INSTALL_APK
if "%CHOICE%"=="3" goto :PUSH_FILE
if "%CHOICE%"=="4" goto :SCREENSHOT
if "%CHOICE%"=="5" goto :REBOOT_MENU
if "%CHOICE%"=="6" goto :APP_MANAGER
if "%CHOICE%"=="7" goto :GRAB_LOG
if "%CHOICE%"=="8" goto :WIFI_ADB
if "%CHOICE%"=="9" goto :RESET_DISPLAY
if "%CHOICE%"=="10" goto :FB_STATUS
if "%CHOICE%"=="11" goto :FB_SLOT
if "%CHOICE%"=="12" goto :FB_FLASH_BOOT
if "%CHOICE%"=="13" goto :FLASH_REC_SIDELOAD
if "%CHOICE%"=="14" goto :FB_WIPE_DATA
if "%CHOICE%"=="15" goto :SHELL_PROMPT
if "%CHOICE%"=="0" exit /b 0

echo.
echo [提示] 输入无效，请输入 0 到 15 之间的数字。
ping -n 2 127.0.0.1 >nul
goto :MENU

:: ------------------------------------------------------------
:: 公共检测子程序
:: ------------------------------------------------------------
:ENSURE_ADB
set "DEV_OK="
for /f "skip=1 tokens=1,2" %%a in ('"%ADB%" devices 2^>nul') do (
    if "%%b"=="device" set "DEV_OK=1"
    if "%%b"=="unauthorized" (
        echo.
        echo [警告] 手机已连接但未授权调试！请解锁手机并点击 [允许]。
        pause
        exit /b 1
    )
)
if not defined DEV_OK (
    echo.
    echo [错误] 未检测到已连接的 ADB 设备！请检查数据线与 [USB调试]。
    pause
    exit /b 1
)
exit /b 0

:ENSURE_FB
if not defined FB (
    echo.
    echo [错误] 未找到 fastboot.exe，无法执行 Fastboot 操作！
    pause
    exit /b 1
)
set "FB_OK="
for /f "tokens=1,2" %%a in ('"%FB%" devices 2^>nul') do (
    if /i "%%b"=="fastboot" set "FB_OK=1"
)
if not defined FB_OK (
    echo.
    echo [错误] 未检测到处于 Fastboot 模式的设备！
    echo 可先用主菜单 [5] 重启到 Bootloader，或关机按 音量下+电源键 进入。
    pause
    exit /b 1
)
exit /b 0

:: ------------------------------------------------------------
:: [1] 检查手机连接状态
:: ------------------------------------------------------------
:CHECK_DEVICE
cls
echo === [1] 手机连接状态检测 ===
call :ENSURE_ADB || goto :MENU
echo.
"%ADB%" devices -l
echo.
for /f "delims=" %%i in ('"%ADB%" shell getprop ro.product.marketname 2^>nul') do echo   设备名称: %%i
for /f "delims=" %%i in ('"%ADB%" shell getprop ro.product.model 2^>nul') do echo   设备型号: %%i
for /f "delims=" %%i in ('"%ADB%" shell getprop ro.build.display.id 2^>nul') do echo   系统版本: %%i
for /f "delims=" %%i in ('"%ADB%" shell getprop ro.build.version.release 2^>nul') do echo   Android : %%i
for /f "delims=" %%i in ('"%ADB%" shell getprop ro.boot.slot_suffix 2^>nul') do echo   当前槽位: %%i
for /f "delims=" %%i in ('"%ADB%" shell getenforce 2^>nul') do echo   SELinux : %%i
"%ADB%" shell "su -c id" >nul 2>&1
if errorlevel 1 (
    echo   Root状态: 未获取 Root ^(免 Root 环境^)
) else (
    echo   Root状态: 已获取 Root 权限
)
echo.
"%ADB%" shell dumpsys battery | findstr /i "level status temperature"
echo.
pause
goto :MENU

:: ------------------------------------------------------------
:: [2] 一键安装 APK
:: ------------------------------------------------------------
:INSTALL_APK
cls
echo === [2] 一键安装 APK 软件 ===
call :ENSURE_ADB || goto :MENU
echo.
echo 请把 .apk 文件拖进窗口后按回车:
set "APK_PATH="
set /p "APK_PATH=APK 路径: "
if not defined APK_PATH goto :MENU
set "APK_PATH=%APK_PATH:"=%"
if not exist "%APK_PATH%" (
    echo [错误] 找不到文件: %APK_PATH%
    pause
    goto :MENU
)
"%ADB%" install -r -d "%APK_PATH%"
if errorlevel 1 (
    echo [失败] 安装未成功，可能是签名冲突或系统限制。
) else (
    echo [成功] APK 安装完成！
)
pause
goto :MENU

:: ------------------------------------------------------------
:: [3] 传文件到手机
:: ------------------------------------------------------------
:PUSH_FILE
cls
echo === [3] 传输文件到手机 Download 目录 ===
call :ENSURE_ADB || goto :MENU
echo.
echo 请把要发送的文件拖进窗口后按回车:
set "SRC_FILE="
set /p "SRC_FILE=文件路径: "
if not defined SRC_FILE goto :MENU
set "SRC_FILE=%SRC_FILE:"=%"
if not exist "%SRC_FILE%" (
    echo [错误] 文件不存在: %SRC_FILE%
    pause
    goto :MENU
)
"%ADB%" push "%SRC_FILE%" /sdcard/Download/
if errorlevel 1 (
    echo [失败] 传输失败，请检查手机是否已解锁屏幕。
) else (
    echo [成功] 已保存到手机 Download 目录！
)
pause
goto :MENU

:: ------------------------------------------------------------
:: [4] 截图并保存到电脑桌面
:: ------------------------------------------------------------
:SCREENSHOT
cls
echo === [4] 手机截图并保存到桌面 ===
call :ENSURE_ADB || goto :MENU
set "TS=%date:~0,4%%date:~5,2%%date:~8,2%_%time:~0,2%%time:~3,2%%time:~6,2%"
set "TS=%TS: =0%"
set "SHOT_PC=%USERPROFILE%\Desktop\Phone_Shot_%TS%.png"
"%ADB%" shell screencap -p /sdcard/Download/_tmp_shot.png
"%ADB%" pull /sdcard/Download/_tmp_shot.png "%SHOT_PC%"
"%ADB%" shell rm -f /sdcard/Download/_tmp_shot.png
if exist "%SHOT_PC%" (
    echo [成功] 已保存至: %SHOT_PC%
) else (
    echo [失败] 截图保存失败。
)
pause
goto :MENU

:: ------------------------------------------------------------
:: [5] 重启手机菜单
:: ------------------------------------------------------------
:REBOOT_MENU
cls
echo === [5] 重启手机选项 ===
echo.
echo   [1] 系统内 -> 正常重启手机
echo   [2] 系统内 -> 重启到 Bootloader ^(Fastboot 线刷模式^)
echo   [3] 系统内 -> 重启到 Fastbootd ^(用户空间动态分区模式^)
echo   [4] 系统内 -> 重启到 Recovery ^(卡刷/恢复模式^)
echo   [5] Fastboot 内 -> 重启回系统
echo   [6] Fastboot 内 -> 重启到 Fastbootd
echo   [7] Fastboot 内 -> 重启到 Recovery
echo   [0] 返回主菜单
echo.
set "RC="
set /p "RC=请选择 (0-7): "
if "%RC%"=="0" goto :MENU
if "%RC%"=="1" (call :ENSURE_ADB && "%ADB%" reboot && pause) & goto :MENU
if "%RC%"=="2" (call :ENSURE_ADB && "%ADB%" reboot bootloader && pause) & goto :MENU
if "%RC%"=="3" (call :ENSURE_ADB && "%ADB%" reboot fastboot && pause) & goto :MENU
if "%RC%"=="4" (call :ENSURE_ADB && "%ADB%" reboot recovery && pause) & goto :MENU
if "%RC%"=="5" (call :ENSURE_FB && "%FB%" reboot && pause) & goto :MENU
if "%RC%"=="6" (call :ENSURE_FB && "%FB%" reboot fastboot && pause) & goto :MENU
if "%RC%"=="7" (call :ENSURE_FB && "%FB%" reboot recovery && pause) & goto :MENU
goto :REBOOT_MENU

:: ------------------------------------------------------------
:: [6] 应用查询与卸载/停用
:: ------------------------------------------------------------
:APP_MANAGER
cls
echo === [6] 应用管理 ===
call :ENSURE_ADB || goto :MENU
echo.
echo   [1] 按关键词搜索已安装应用包名
echo   [2] 卸载应用 ^(当前用户^)
echo   [3] 冻结/停用应用 ^(随时可恢复^)
echo   [4] 恢复/启用已停用的应用
echo   [0] 返回主菜单
echo.
set "AC="
set /p "AC=请选择 (0-4): "
if "%AC%"=="0" goto :MENU
if "%AC%"=="1" (
    set "KW="
    set /p "KW=输入包名关键词 (直接回车列出全部第三方应用): "
    if not defined KW (
        "%ADB%" shell pm list packages -3
    ) else (
        "%ADB%" shell pm list packages | findstr /i "!KW!"
    )
    pause
    goto :APP_MANAGER
)
if "%AC%"=="2" (
    set "PKG="
    set /p "PKG=输入要卸载的完整包名: "
    if defined PKG "%ADB%" shell pm uninstall --user 0 "!PKG!"
    pause
    goto :APP_MANAGER
)
if "%AC%"=="3" (
    set "PKG="
    set /p "PKG=输入要停用的完整包名: "
    if defined PKG "%ADB%" shell pm disable-user --user 0 "!PKG!"
    pause
    goto :APP_MANAGER
)
if "%AC%"=="4" (
    set "PKG="
    set /p "PKG=输入要恢复启用的完整包名: "
    if defined PKG "%ADB%" shell pm enable "!PKG!"
    pause
    goto :APP_MANAGER
)
goto :APP_MANAGER

:: ------------------------------------------------------------
:: [7] 一键抓日志
:: ------------------------------------------------------------
:GRAB_LOG
cls
echo === [7] 一键抓取系统日志 ===
call :ENSURE_ADB || goto :MENU
set "TS=%date:~0,4%%date:~5,2%%date:~8,2%_%time:~0,2%%time:~3,2%%time:~6,2%"
set "TS=%TS: =0%"
set "LOG_PC=%USERPROFILE%\Desktop\Android_Log_%TS%.txt"
"%ADB%" logcat -d -v threadtime > "%LOG_PC%"
echo [成功] 日志已保存到桌面: %LOG_PC%
pause
goto :MENU

:: ------------------------------------------------------------
:: [8] 无线 ADB 连接
:: ------------------------------------------------------------
:WIFI_ADB
cls
echo === [8] 无线 ADB 调试 ===
echo.
echo   [1] 开启手机 5555 端口并自动连接 ^(需先插一次线^)
echo   [2] 输入 IP:端口 直接连接
echo   [3] 断开所有无线连接
echo   [0] 返回主菜单
echo.
set "WC="
set /p "WC=请选择 (0-3): "
if "%WC%"=="0" goto :MENU
if "%WC%"=="1" (
    call :ENSURE_ADB || goto :MENU
    for /f "tokens=9" %%a in ('"%ADB%" shell ip route ^| findstr /i "src"') do set "PHONE_IP=%%a"
    "%ADB%" tcpip 5555
    ping -n 3 127.0.0.1 >nul
    if defined PHONE_IP (
        echo 手机 IP: !PHONE_IP!
        "%ADB%" connect !PHONE_IP!:5555
    ) else (
        echo 已开启 5555 端口，请查看手机 Wi-Fi 详情 IP 后用 [2] 连接。
    )
    pause
    goto :WIFI_ADB
)
if "%WC%"=="2" (
    set "ADDR="
    set /p "ADDR=请输入 IP:端口 (如 192.168.1.100:5555): "
    if defined ADDR "%ADB%" connect !ADDR!
    pause
    goto :WIFI_ADB
)
if "%WC%"=="3" (
    "%ADB%" disconnect
    pause
    goto :WIFI_ADB
)
goto :WIFI_ADB

:: ------------------------------------------------------------
:: [9] 恢复默认分辨率与 DPI
:: ------------------------------------------------------------
:RESET_DISPLAY
cls
echo === [9] 恢复默认分辨率与 DPI ===
call :ENSURE_ADB || goto :MENU
"%ADB%" shell wm size
"%ADB%" shell wm density
set /p "CFM=确认恢复默认分辨率和 DPI 吗? (输入 Y 确认): "
if /i "%CFM%"=="Y" (
    "%ADB%" shell wm size reset
    "%ADB%" shell wm density reset
    echo [完成] 已恢复默认显示设置！
)
pause
goto :MENU

:: ------------------------------------------------------------
:: [10] Fastboot 刷机状态检测
:: ------------------------------------------------------------
:FB_STATUS
cls
echo === [10] Fastboot 刷机必备状态检测 ===
call :ENSURE_FB || goto :MENU
echo.
"%FB%" devices
echo.
echo --- 关键刷机参数 ---
"%FB%" getvar product 2>&1
"%FB%" getvar unlocked 2>&1
"%FB%" getvar current-slot 2>&1
"%FB%" getvar is-userspace 2>&1
"%FB%" getvar secure 2>&1
echo.
echo 提示:
echo   - unlocked: yes 代表 BL 已解锁，可以刷机
echo   - is-userspace: yes 代表当前在 Fastbootd ^(可刷动态分区^)
echo.
pause
goto :MENU

:: ------------------------------------------------------------
:: [11] 切换 A/B 槽位
:: ------------------------------------------------------------
:FB_SLOT
cls
echo === [11] 切换 A/B 活动槽位 ===
call :ENSURE_FB || goto :MENU
echo.
"%FB%" getvar current-slot 2>&1
echo.
echo   [1] 切换到 A 槽位 ^(set_active a^)
echo   [2] 切换到 B 槽位 ^(set_active b^)
echo   [0] 返回主菜单
echo.
set "SC="
set /p "SC=请选择 (0-2): "
if "%SC%"=="0" goto :MENU
if "%SC%"=="1" (
    "%FB%" set_active a
    pause
    goto :MENU
)
if "%SC%"=="2" (
    "%FB%" set_active b
    pause
    goto :MENU
)
goto :FB_SLOT

:: ------------------------------------------------------------
:: [12] 一键刷入 Boot / Init_Boot
:: ------------------------------------------------------------
:FB_FLASH_BOOT
cls
echo === [12] 一键刷入 Boot / Init_Boot (Root 修补或救砖) ===
call :ENSURE_FB || goto :MENU
echo.
"%FB%" getvar current-slot 2>&1
echo.
echo 请把 .img 镜像文件拖进窗口后按回车 ^(如 ksu_patched.img / init_boot.img^):
set "IMG_PATH="
set /p "IMG_PATH=镜像路径: "
if not defined IMG_PATH goto :MENU
set "IMG_PATH=%IMG_PATH:"=%"
if not exist "%IMG_PATH%" (
    echo [错误] 找不到文件: %IMG_PATH%
    pause
    goto :MENU
)
echo.
echo 请选择要刷入的分区 ^(切勿刷错，不确定的机型先看教程^):
echo   [1] init_boot ^(Android 13+/小米新机 Root 常用^)
echo   [2] boot      ^(旧机型或内核替换^)
echo   [3] init_boot_a 与 init_boot_b 双槽同时刷入
echo   [0] 取消返回
echo.
set "PT="
set /p "PT=请选择 (0-3): "
if "%PT%"=="0" goto :MENU
if "%PT%"=="1" "%FB%" flash init_boot "%IMG_PATH%" & pause & goto :MENU
if "%PT%"=="2" "%FB%" flash boot "%IMG_PATH%" & pause & goto :MENU
if "%PT%"=="3" "%FB%" flash init_boot_a "%IMG_PATH%" & "%FB%" flash init_boot_b "%IMG_PATH%" & pause & goto :MENU
goto :MENU

:: ------------------------------------------------------------
:: [13] 刷入 Recovery 或 ADB Sideload 卡刷
:: ------------------------------------------------------------
:FLASH_REC_SIDELOAD
cls
echo === [13] 刷入 Recovery 或 ADB Sideload 卡刷 ===
echo.
echo   [1] Fastboot 模式下刷入 recovery.img ^(如 TWRP / OrangeFox^)
echo   [2] Recovery Sideload 模式下拖入卡刷包 (.zip) 直接推送刷入
echo   [0] 返回主菜单
echo.
set "FRC="
set /p "FRC=请选择 (0-2): "
if "%FRC%"=="0" goto :MENU
if "%FRC%"=="1" (
    call :ENSURE_FB || goto :MENU
    set "REC_IMG="
    set /p "REC_IMG=请拖入 recovery.img 后回车: "
    if not defined REC_IMG goto :MENU
    set "REC_IMG=!REC_IMG:"=!"
    if not exist "!REC_IMG!" (
        echo [错误] 文件不存在: !REC_IMG!
        pause
        goto :MENU
    )
    "%FB%" flash recovery "!REC_IMG!"
    pause
    goto :MENU
)
if "%FRC%"=="2" (
    echo 请确认手机已在 Recovery 中开启 [ADB Sideload / 线刷模式]。
    set "ZIP_PATH="
    set /p "ZIP_PATH=请拖入卡刷包 .zip 后回车: "
    if not defined ZIP_PATH goto :MENU
    set "ZIP_PATH=!ZIP_PATH:"=!"
    if not exist "!ZIP_PATH!" (
        echo [错误] 文件不存在: !ZIP_PATH!
        pause
        goto :MENU
    )
    "%ADB%" sideload "!ZIP_PATH!"
    pause
    goto :MENU
)
goto :FLASH_REC_SIDELOAD

:: ------------------------------------------------------------
:: [14] Fastboot 清除用户数据
:: ------------------------------------------------------------
:FB_WIPE_DATA
cls
echo === [14] Fastboot 清除用户数据 ^(恢复出厂设置^) ===
call :ENSURE_FB || goto :MENU
echo.
echo [高危警告] 此操作将清空手机全部照片、聊天记录和应用数据！
echo            (不会擦除基带或回锁 Bootloader)
echo.
set "WIPE_CFM="
set /p "WIPE_CFM=如确定要清空数据，请输入大写的 YES 后回车: "
if "%WIPE_CFM%"=="YES" (
    "%FB%" erase userdata
    "%FB%" erase metadata
    echo [完成] 已清空用户数据与 metadata，可选择重启手机。
) else (
    echo 已取消操作，未擦除任何数据。
)
pause
goto :MENU

:: ------------------------------------------------------------
:: [15] 手动命令行模式
:: ------------------------------------------------------------
:SHELL_PROMPT
cls
echo === [15] 手动命令行模式 ===
echo 已将 ADB/Fastboot 目录加入当前窗口环境变量，可直接输入命令。
echo 输入 exit 回车可返回主菜单。
echo.
for %%I in ("%ADB%") do set "PATH=%%~dpI;%PATH%"
if defined FB for %%I in ("%FB%") do set "PATH=%%~dpI;%PATH%"
cmd /k echo 当前目录: %CD%
goto :MENU