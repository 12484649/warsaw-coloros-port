# MuneotOS V1.6.0 Fix Status (Face Unlock + Cold-Start Flicker Fix + Punch-Hole)

## Round 12 (MuneotOS V1.6.0 Merge ? Built & Verified, Pending Device Flash Test)
- **Face Unlock (`IFace/default` v4)**: Repacked stock `odm_a.img` removing ONLY the 5 `miface` conflict files (`mifaced`, `miface.rc`, `miface_start_wait_mitee_boot_completed.rc`, `android.hardware.biometrics.face-v4.xml`, `libmiface.so`, keeping camera face models intact) and repacked stock `vendor_a.img` injecting the 7 `facehal` files from `configs/coolapk_fixes/facehal/` with verified SELinux xattrs (`hal_allocator_default_exec`, `vendor_configs_file`, `vendor_file`), avoiding all 7 HAL/VINTF duplicates present in the other developer's `odm.img`.
- **Cold-Start App Flicker Fix**: Kept `/my_product/etc/extension/` intact (preserving native cooling fan `oplus.misc.fan.*` and panoramic AOD `panoramic_aod.enable`), surgically stripped ONLY the 4 flicker features (`oplus.software.display.adfr_v32_lp`, `oplus.software.starting_window_app_snapshot_support`, `oplus.software.adaptive_smooth_animation`, `oplus.software.performance.app_extreme_high_refresh`) from `com.oplus.oplus-feature.xml`, and cleared `sys_graphics_game_gpu_control_panel.json` to `{}`.
- **Fluid Cloud Punch-Hole Calibration**: Set `ro.oplus.display.screenhole.positon=599,45:673,119` in `/my_product/build.prop`.
- **Build Verification**: `EROFS SELINUX XATTR VERIFY OK`, `LPUNPACK VERIFY OK` (`Group A: 10,496,811,008 / 11,265,900,544 B`), `RELEASE_ROM_BUILD_OK` (`super.img.zst` 7.9G).


## Completed & Verified on Device
- **P1 AOD Brightness + Full-Screen/Panoramic AOD + Lockscreen Continuity**: Verified (`ro.oplus.display.aod.brightness=1600`, `13.22 nits`, patched `IDisplayPanelFeature` feature `217 -> 0x0E`).
- **隐私密码 (Privacy Password)**: Verified working on device (`"隐私密码是好的"`).
- **`Windows-Flash.bat` `Y` Mode Fastboot-Stuck**: Fixed with unsigned `flags=3` `vbmeta.img` & `vbmeta_system.img`.
- **Auto-Brightness Overlay**: `/odm/overlay/FrameworksResTarget_Vendor.apk` (16,877 B) and `/my_product/vendor/etc/display_brightness_config_P_7.xml` (323,096 B) already match reference ROM.

## Round 4 Batched Fixes (`super`-only, `N` Flash Upgrade — Verified)
1. **P0 Screen Recorder Internal-Audio Soft Reboot**: Verified working (`libaudiopolicy.so` V6 ABI).
2. **Bluetooth A2DP AAC/SBC + LHDC Software-Encoding**: Props injected (pending user headset test).
3. **ColorOS Native Fan AIDL Bridge (`IOplusMisc/default`)**: Verified working (`k90_oplus_misc_fan`).

## Round 6 (Verified: Auto-Brightness Fixed + AIDL Link Fixed)
- Auto-brightness verified working (`finalLux=45.87 -> mScreenAutoBrightness=893.4`, user confirmed `"自动亮度可以了"`).
- `/system/system_ext` symlink label fixed (`OplusFanService` now calls `IOplusMisc/default` via AIDL with `invokeResult = 0`).

## Round 11 (Debloat + Oplus Keyboard Only + Via Browser Replacement)
- **Debloat**: Removed `Instant` (104 MB), `Pictorial` (83 MB), `LinktoWindows` (47 MB), `ChildrenSpace` (25 MB), `OplusOperationManual` (17 MB), `HeytapReader` (53 MB), `BaiduInput_U_Product` (75 MB), `SogouInput_U_Product_Del` (71 MB), and stock `Browser` (171 MB). Kept `GlobalSearch`, `AssistantScreen`, and `Keyboard` (`com.oplus.keyboard`, 小布输入法).
- **Via Browser (`mark.via`) Replacement**: Installed official CN `ViaBrowser.apk` (`2,729,279 B`, `mark.via` / `mark.via.Shell`) to `/my_stock/app/ViaBrowser/ViaBrowser.apk` (`0:0 0644 u:object_r:system_file:s0`), updated `/my_stock/applist/applist.txt` (`com.heytap.browser:Browser.apk::false` -> `mark.via:ViaBrowser.apk::false` so ColorOS PackageManager scans it), and rebound launcher (`default_workspace.xml`, `default_workspace_simple.xml`), `refresh_rate_config.xml`, `sys_dynamic_frame_config.xml`, `sys_hans_hardcoded_app_type_list.xml`, `sys_memory_nirvana_config.xml`, `app_launch_opt_list.xml`, and Wi-Fi QoE/SmartAssistant configs from `com.heytap.browser` to `mark.via`.
- **Built-in `MuneotLog`**: Built `MuneotLog.apk` (`v1.1.1`) into `/system/priv-app/MuneotLog/MuneotLog.apk` + `/system/etc/permissions/privapp-permissions-muneotlog.xml` (`READ_LOGS`), bypassing `/my_stock/applist/applist.txt` filtering.

## Round 10 (Built-in FileManager + Bloat Trim)
- Removed `/my_product/del-app/HeytapReader` (53 MB removable bloat; `/my_stock/del-app/*` was already excluded at staging copy time) to free space in `super.img`.
- Restored ColorOS native `FileManager.apk` (`com.coloros.filemanager`, 44 MB) to `/my_stock/del-app/FileManager/FileManager.apk` (`0:0 0644 u:object_r:system_file:s0`).

## Round 8 Fix (`super`-only, `N` Flash Upgrade — Fan Dual-Layer Root Cause + Stubs)
1. **Bottom Layer (`errno=13 EACCES` on `pwm_duty`)**: `plat_sepolicy.cil` only gave `init` `read/getattr` on `sysfs_type`, with no `setattr` on `vendor_sysfs_xm_power`, so `.rc` `chown/chmod` failed silently under Enforcing. Added `(allow init vendor_sysfs_xm_power (dir/file ... setattr ...))` to `system_ext_sepolicy.cil` (verified with `secilc -N`).
2. **Upper Layer (`OplusFanService` stuck at `Speed[0]`)**: `/my_product/etc/extension/com.oplus.oplus-feature.xml:251` still declared Ace 6's `oplus.misc.fan.extra_v3.support`, forcing `Aeolus` to instantiate Ver 3.0 Orchestrator (`Li9/h`, confirmed by `Delegate to Interrupt Scene` in logcat) instead of Ver 2.0 (`Li9/f`), completely ignoring v2 stepless slider & `cooling_fan_mode_v2`. Stripped `oplus.misc.fan.extra_v3.support` from `com.oplus.oplus-feature.xml`.
3. **Engineer & MixLut3D AIDL Stubs**: Integrated `k90_oplus_engineer_stub` (`IEngineer/default`) and `k90_oplus_mixlut_stub` (`IMixLut3D/default`) into `/system_ext/bin/` with `dsu-oplus-engineer.rc`, VINTF manifest, `system_ext_service_contexts`, and `dsu_engineer` `binder_device`/`surfaceflinger`/`system_app` CIL rules.
4. **Manual Mode Screen-Off Keep-Spinning (Pending Next Build)**: Changed `KeyguardLocked` in `configs/coolapk_fixes/fan/fan_configs_v2.xml` from `0` to `1` so `Li9/f.i()` no longer skips `cooling_fan_stepless_shifting_level` on lockscreen (Manual mode stays at slider speed when screen off; Auto mode drops to level 1 quiet; main switch OFF still stops immediately).

## Round 7 Fix (`super`-only, `N` Flash Upgrade — Fan `errno=13` + Stale RUS Config)
1. **Fan Hardware Write `errno=13 (EACCES)`**: Direct `service call` to `IOplusMisc/default` showed `K90MiscFan: apply-failed node=0x193 errno=13` with zero SELinux AVC denials (DAC permission issue: `chown/chmod` ran too early in `on post-fs-data` before `xiaomi_fan` probed). Repeated `chown system system` + `chmod 0660` in `on property:sys.boot_completed=1` right before `start warsaw_fan_misc_bridge`.
2. **Stale `/data/oplus/os/fan_configs_v2.xml` Override**: Added `rm /data/oplus/os/fan_configs_v2.xml` in `on post-fs-data` so `OplusFanService` always loads our 8-level `/my_product/etc/fan_configs/fan_configs_v2.xml` (`Common: thermal 0 -> Speed 2`) instead of stale RUS data preserved across `N` flashes.
1. **Fan Not Spinning Root Cause (`/system/system_ext` Symlink Unlabeled)**:
   - `OplusFanService` (`com.oplus.exsystemservice`) failed with `exception = vendor.oplus.hardware.misc.IOplusMisc$Stub` (`usesLibraryFiles:` empty) because `/system/system_ext` symlink had no `security.selinux` xattr (`Permission denied` reading `/system/system_ext/framework/vendor.oplus.hardware.misc-V1-java.jar`), while `k90_oplus_misc_fan` (`IOplusMisc/default`) itself was running & responding cleanly.
   - Added `setfattr -h -n security.selinux -v "u:object_r:system_file:s0"` on `/system/system_ext` and `/system/product` symlinks (verified in EROFS xattr check with `getfattr -h`).
2. **Normal & Auto-Brightness Too Bright (K90 Ultra Nits Table Recalibration)**:
   - OnePlus Ace 6's `display_brightness_config_default.xml` mapped `91 nits` (148 lux indoor) to `level 3864/8191 (47.2%)`, which is ~2x too bright on K90 Ultra's linear HWC (Xiaomi native curve wants `23.2%` at 104–200 lux).
   - Recalibrated `<brightness_table max="8191" min="2">` levels `1..8191` with `nits = 2.0 + 484.183 * ((L - 1) / 8190.0) ** 1.15` so `91 nits` maps to `~1860/8191 (22.7%)`, `33 nits` (10 lux) to `~750 (9.2%)`, and `8191` joins `8192+` HBM seamlessly at `486.183 nits`.
1. **Normal & Auto-Brightness Fix**:
   - Patched `/system_ext/etc/display_brightness_config_default.xml`: `<brightness_table max="8191" min="222">` -> `<brightness_table max="8191" min="2">` (eliminates the `222` minimum backlight floor that prevented low-light dimming and skewed low-lux auto-brightness).
   - Removed legacy Round-1 `/product/etc/displayconfig/display_id_4630946230211585427.xml` (no longer needed for AOD since `ro.oplus.display.aod.brightness=1600` controls AOD brightness; its fake 782-nit curve and `transitionPoint=0.5` had clamped `hbmMax=0.4918` and broken brightness/auto-brightness mapping).
2. **Legacy Fan App & Daemon Cleanup (Fix Control Conflict)**:
   - Removed `/system_ext/app/DsuFanControl` (`com.warsaw.dsufancontrol`), `/system_ext/bin/dsu_fand`, and `/system_ext/etc/init/dsu_fand.rc` so old `dsu_fand` stops fighting with `k90_oplus_misc_fan` (`IOplusMisc/default`) over `/sys/devices/platform/soc/soc:xiaomi_fan/`.

## Round 13 ? MuneotOS V1.6.1 (Log, Audio & 120/144FPS Solidified + Hybrid Package)
- **SELinux ???? (`system_ext_sepolicy.cil`)**??? `dsu_color_mode_sync`?`settings_service:find`?`system_server` `fd:use` & `fifo_file`?`stats` -> `dsu_charger_service`?5 ????????????????? CPU ????????
- **???????? & AudioX ??**??? `/my_product/etc/permissions/oplus.product.features_audiox.xml` ??? `ro.oplus.audio.effect.type=none` ????? `low_latency_game_effect` / `game_low_latency`??? 3 ???????????
- **??????**????? `ro.product.*.model=PLQ110` ???? `?? Ace 6` / `OnePlus Ace 6`?????? 120/144 ?????
- **?? Zygisk ????**???????? 165 ????`com.tencent.tmgp.sgame` -> `A2606A`???? `configs/ksu_modules/Muneot_Sgame165_Zygisk_KSU.zip`?
- **???????**?`D:\MuneotOS_V1.6.1_Warsaw_ColorOS17.zip`?`package_hybrid_zip.sh V1.6.1`??
MDEOF

## Round 14 ? MuneotOS V1.6.2 (2026-12-14)
- **VoLTE/5G ??**: ? `/my_product/build.prop` ?? `persist.dbg.ims_volte_enable=1`?`persist.dbg.volte_avail_ovr=1`?`persist.dbg.vt_avail_ovr=1`?`persist.dbg.wfc_avail_ovr=1`?`persist.dbg.allow_ims_off=0`?`persist.radio.volte.dan_support=true`?`ro.telephony.default_network=26,26`?`ro.oplus.radio.auto_nr_mode=3`?`ro.oplus.radio.auto_nr_mode_sub=3`?`persist.sys.oplus.radio.default_sa=true`????? KSU ?? `configs/ksu_modules/Muneot_RadioFix_KSU.zip`??
- **?????????**: ?? `/my_product/priv-app/OVoiceManagerService`?`com.oplus.ovoicemanager.wakeup`????? 5 ?????? `audiohalservice.qti` ????? `aispeech` SoundTrigger ??????? HAL ???????
- **??**: `D:\MuneotOS_V1.6.2_Warsaw_ColorOS17.zip`???????8.61 GiB?59 files?EROFS SELinux xattr + lpunpack + 7z ???????

## Round 15 — MuneotOS V1.6.3 (2026-12-15, Unrooted Clean Y-Flash Verified)
- **P0 中国移动 5G 掉 4G 修复**：删除与移动 `carrierId=1435` 冲突的 `/my_product/etc/extension/1435_CableWireless`，并向 `/my_region/etc/extension/oplus_carrier_config.xml` 显式注入 `config_oplus_show_5g_pref=true` 与 `fiveg_visible=1`，消除缺键默认 `false` 导致的 `FiveGDemand` 强切 LTE (`newMode=22`)；无 Root 实测稳驻 `NR_SA`。
- **P1 5G Wi-Fi 稳态 & 3s 刷屏清零**：清理 `oplus.features.connectivity.xml` 与 `com.oplus.product.connectivity.common.features.xml` 中 Ace 6 专属 HAL/SLA/SmartAssistant 特性并关闭 `SMART_ASSISTANT_FEATURE`；交叉编译 5 KB 零依赖 ARM64 空实现桩 `native/oplus_netd_stub.c` -> `/system_ext/lib64/oplusex/com.oplus.NetworkAssistSys/liboplusNetd.so`，`OplusNetd` / `OplusWifiHalService` / `OplusWifiSmart` / `OplusSla` 刷屏归零。
- **P2 100W 超级闪充无 Root 原生状态跃迁修复**：在 `native/xmchgshim.c` 新增独立 bionic `pthread` 后台监听线程，检测到小米 `xm_power` 从 `PD (18W)` 握手升级到 `PD_PPS (100W)` 时写 `change\n` 到 `/sys/class/power_supply/battery/uevent` 立即触发 `OplusBatteryService` 重查；配套 `/system_ext/etc/init/muneot_fastchg_uevent.rc` 与 10 条 `dsu_charger`/`init`/`horae`/`midasd` SELinux CIL 规则；无 Root `Y` 刷实测秒切 100W 超级闪充。
- **构建产物**：`D:\MuneotOS_V1.6.3_Warsaw_ColorOS17.zip`（线卡一体包，8.61 GiB，68 项，EROFS xattr + lpunpack + 7z 校验全通过）。
## Round 16 ? MuneotOS V2.0.0 (2026-12-15, Rootless N-Flash Verified)
- **? Root ?? Soter ??????**?
  - ? K90 Ultra ?? `product_a.img` ????????? `SoterService.apk`?45,582 B?SHA-256 `19caa401...`?MIUI v3 ?? `C9009D01...2149025`??? `scripts/build_release_rom.sh` ????? `/system_ext/app/SoterService/SoterService.apk` ??????? `oat/`?
  - ?? `tools/WeChat_Fingerprint_DevKit_Sanitized/scripts/patch_wechat_identity_smali.py` ? `oplus-framework.jar`?`android.app.OplusActivityThreadExtImpl.hookBindApplication`??????? `com.tencent.mm` ? 5 ??? `Build` ???`Xiaomi` / `M332BF` / `17` / `OS4.0.11.0.XHPCNXM` / `CP2A.260605.016`?????? OnePlus Ace 6 ??????? `verify_patched_smali.py` ? 4 ????? DEX ?????
  - ??????? `boot-oplus-framework.{art,oat,vdex}` ? `.fsv_meta`??? `[3.5/6]` ?? EROFS xattr ???????????
- **????**?`SELinux=Enforcing`?? `muneot_v164_wechat_soter` ??? `tmpfs` ??????`N` ???????????????????????????
