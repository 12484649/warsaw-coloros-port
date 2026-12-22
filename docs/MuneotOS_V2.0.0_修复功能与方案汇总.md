# MuneotOS V2.0.0（Redmi K90 Ultra / `warsaw` 移植 ColorOS 17）已修复功能与修复方案汇总

> **整理日期**：2026-12-19  
> **工作仓库**：`E:\museeee\warsaw-coloros-port`（分支 `main`，已提交基线 `2c3563c`，含本轮已通过无 Root `Y` 刷验收但尚未 `git commit` 的蓝牙 `0x9D1F4` NOP 修复与 `warsaw_touch_bridge` 双击亮屏固化）  
> **供体系统（Donor）**：OnePlus Ace 6（`PLQ110_17.0.1.200(CN01)`，ColorOS `17.0.1.200` / Android 17 SDK 37，`CP2A.260605.016`）  
> **目标设备与底包**：Redmi K90 Ultra（代号 `warsaw`，型号 `M332BF`，SM8750 / 骁龙 8 Elite，1280×2772 165Hz，8550mAh / 100W，内核 `6.6.118-android15-8-g0908354dac1b-ab16143355-4k`），HyperOS 4 底层固件（发布包 43 个官方 `OS4.0.8.0.XHPCNXM` 镜像对齐，`SoterService` / 微信身份配置对应 `OS4.0.11.0.XHPCNXM`）  
> **系统状态**：`SELinux = Enforcing`，纯无 Root `Y` 模式刷机验收通过（`su: NONE`），Widevine L1 完好；开发机随后按约定恢复 `init_boot_a` KernelSU 3.3.2 便于后续调试。

---

## 一、总体架构与核心原则

```mermaid
flowchart LR
    subgraph OS["super.img (Virtual A/B, 10.50 GiB)"]
        SYS["system_a.img<br/>(嵌入式 my_* + oplus-framework 补丁 + MuneotLog)"]
        EXT["system_ext_a.img<br/>(原生 AIDL 桥接/桩 + 音频补丁 + SoterService)"]
        PROD["product_a.img<br/>(MiuiCamera + MuneotOS 静态 RRO)"]
        MOD["odm_a.img / vendor_a.img<br/>(原厂保留，仅精准替换 miface -> facehal)"]
    end
    subgraph HW["warsaw 原厂底层 (HyperOS 4)"]
        KRN["内核 / boot / init_boot / vendor_boot / dtbo / 基带"]
        HAL["小米 HAL: ITouchFeature / mfp-daemon / xm_power / xiaomi_fan / MITEE+ISoter"]
    end
    EXT -->|"IOplusTouch V2 -> mode 14"| HAL
    EXT -->|"IOplusMisc -> xiaomi_fan"| HAL
    EXT -->|"ICharger/xmchgshim -> xm_power"| HAL
    EXT -->|"SoterService (原签)"| HAL
    SYS -->|"dsu-audio-bind.rc bind mount"| MOD
```

1. **纯 `super` 优先原则**：除 2D 人脸识别必须重打包 `odm_a`/`vendor_a`（删除 5 个 `miface` 冲突文件 + 注入 7 个 `facehal` 文件）外，其余音频/显示/配置覆盖均放在 `system`/`system_ext`/`product` 侧（必要时通过 `dsu-audio-bind.rc` `bind mount`），确保后续 `N` 模式仅刷 `super` 即可无损保 Root 升级。
2. **原生 AIDL 桥接优先**：缺失的欧加 HAL 尽量用纯 C 静态 `/dev/binder` 或 bionic 直链服务最小化实现并复用/隔离 SELinux 域，不关闭 SELinux，不依赖 Root 守护或高频轮询脚本。
3. **开发闭环**：KernelSU / Zygisk 原型验证 → 固化进 `scripts/build_release_rom.sh` → **无 Root、无模块、`SELinux = Enforcing`** 复测通过 →（仅开发机）按约定刷回 `init_boot_ksu_patched.img`。

---

## 二、已修复功能总览表

| # | 模块 | 状态 | 关键方案 / 实现位置 |
|---|---|---|---|
| 1 | 启动、动态分区与刷机包 | ✅ 已验收 | `my_*` 嵌入 `system_a`、顶层挂载点与 SELinux xattr 校正、`vbmeta` 去校验 `flags=3`、`Windows-Flash.bat` Y/N 双模式 + 线卡一体包 |
| 2 | 待机功耗炸裂 & 5s 亮息屏延迟 | ✅ 已验收 | 移除 `dpmserviceapp`（降至 `0.36W~0.85W`）；补齐 `IPerformance`、`IOplusProject`、`IDisplayPanelFeature`、`IEngineer`、`IMixLut3D` |
| 3 | 通信（移动 5G `NR_SA` / VoLTE / 5G Wi-Fi） | ✅ 已验收 | 删 `1435_CableWireless` + 注入 `config_oplus_show_5g_pref=true`；VoLTE 属性；清理 Ace 6 WLAN 特性 + `liboplusNetd.so` 空桩 |
| 4 | 双击亮屏（黑屏手势原生联动） | ✅ 已验收 | `native/warsaw_touch_bridge.c` 实现 `IOplusTouch/default` V2 桥接小米 `ITouchFeature` `mode 14`，零 AVC、零 NPE |
| 5 | AOD 亮度、全景息屏与「睡死」 | ✅ 已验收 | `ro.oplus.display.aod.brightness=1600`、`MuneotOSAodOverlay`、`patch_panel_feature_217.py` (`0x0E`)；Y 刷+触控桥接后睡死已解决 |
| 6 | 正常/自动亮度、165Hz、挖孔校准 | ✅ 已验收 | `display_brightness_config_default.xml` `min=2` + `gamma=1.15` 重校准；mode 8 槽位 165Hz；`screenhole.positon=599,45:673,119` |
| 7 | 100W SuperVOOC 闪充 & 8550mAh | ✅ 已验收 | `power_profile.xml` 改 `8550`；`native/xmchgshim.c` 直读 `xm_power` + `pthread` 监听 `PD->PD_PPS` 发 `uevent` 刷新 UI |
| 8 | 主动散热风扇（ColorOS 原生 UI） | ✅ 已验收 | `k90_oplus_misc_fan` (`IOplusMisc/default`)、剔除 `extra_v3`、修 `xiaomi_fan` 权限与 CIL、`fan_configs_v2.xml` 锁屏保持 |
| 9 | 超声波屏下指纹 + 锁屏/隐私密码 | ✅ 已验收 | `goodix_us2` / `iconlocation=690`；`services.jar` + `oplus-services.jar` 双补丁；`dsu_cryptoeng` / `vendor_mfp-daemon` CIL 补齐 |
| 10 | 2D 人脸识别（`IFace/default` v4） | ✅ 已验收 | 原厂 `odm_a` 删 5 个 `miface` 冲突文件 + 原厂 `vendor_a` 注入 7 个 `facehal` 文件并严校 xattr |
| 11 | 免 Root 微信 Soter 指纹支付 | ✅ 已验收 | 换回原厂未改签 `SoterService.apk` + `oplus-framework.jar` 仅对 `com.tencent.mm` 对齐 5 项 `Build` 字段 + 清旧 ART/`fsv_meta` |
| 12 | 小米原厂相机（`MiuiCamera`） | ✅ 已验收 | 移除 `OplusCamera`；精简白名单 `<91B`；设 `ro.product.device=warsaw` 与 7 镜头；去不匹配 `cameraopt` 保留后处理库 |
| 13 | 扬声器发声 / 音量曲线 / 静音降噪 | ✅ 已验收 | `bind mount` 关 `speaker_protection_enabled`；关 Spatializer/`deep_buffer`/`AudioX`/删 `OVoiceManagerService`；`0x196CC` 补丁 + 曲线重调 |
| 14 | 录屏内录软重启修复 | ✅ 已验收 | 保留其余 4 个 V5 音频转换库，仅单独替换 Android 17 V6 `libaudiopolicy.so`（64+32 位） |
| 15 | 蓝牙 A2DP 游戏 `audioserver` 连环崩溃 | ✅ 补丁已验证 | `libaudioflingerextimpl.so` `0x9D1F4` 4 字节原地 `nop`（SHA-256 严格校验），待长时间蓝牙游戏/录音长测回归 |
| 16 | 定制视觉、精简、Via 浏览器与工具 | ✅ 已验收 | `MuneotOSAboutOverlay`（60fps 动画）；精简 9+ 预装；Via 替换系统浏览器重绑 9 处配置；内置 `MuneotLog` / `K90UMonitor` / 工具箱 |

---

## 三、分模块根因与精确修复方案

### 1. 分区结构、SELinux 与刷机包底座

- **问题**：
  1. `warsaw` 的 `fstab.qcom` 不含欧加 `my_*` 动态分区；早期 DSU 构建残留 `skip_mount.cfg` 屏蔽了 `/product`、`/system_ext`。
  2. `/system/system_ext` 与 `/system/product` 软链接缺少 `security.selinux` xattr，导致 `OplusFanService` 等进程因 `Permission denied` 无法加载 `vendor.oplus.hardware.misc-V1-java.jar`。
  3. 发布包曾误带原厂签名的 `vbmeta.img` / `vbmeta_system.img`（`auth=576`，3 CHAIN），导致 `Y` 模式刷机后 ABL 拒绝启动并标记 `slot-unbootable:a=yes` 卡 Fastboot。
- **修复方案**（[build_release_rom.sh](file:///E:/museeee/warsaw-coloros-port/scripts/build_release_rom.sh)、[package_hybrid_zip.sh](file:///E:/museeee/warsaw-coloros-port/scripts/package_hybrid_zip.sh)）：
  - 将供体 `my_stock`、`my_product`、`my_region`、`my_manifest`、`my_bigball`、`my_carrier`、`my_engineering`、`my_heytap` 扁平嵌入重建的 `system_a.img`，创建空顶层挂载点（`product`/`system_ext`/`mi_ext`/`mi_product`/`cust`/`mipatch`/`opconfig`/`opcust`）并清理 `skip_mount.cfg` 中的 `/product` 与 `/system_ext`。
  - 全部新建目录、软链接与关键文件均显式执行 `setfattr -n security.selinux`（特别是软链接使用 `-h`，标签 `u:object_r:system_file:s0`）。
  - 使用 `mkfs.erofs -zlz4hc,9` 打包 6 个分区，在步骤 `[3.5/6]` 自动只读挂载校验关键 `security.selinux` xattr 及关键文件存在/缺失断言，随后用 `lpmake.py` 按 `SUPER_SIZE=11274289152`、`GROUP_MAX=11265900544` 组装 Virtual A/B `super.img` 并经 `lpunpack.py` 复核。
  - 在 `configs/vbmeta/` 固化无签名去校验 `vbmeta_disabled.img` & `vbmeta_system_disabled.img`（`auth=0, flags=3`），由 `build_release_rom.sh` 自动打入发布目录。
  - `release_scripts/Windows-Flash.bat`（**GBK / CP936 + CRLF**）：`Y` 模式通刷 43 个官方 `OS4.0.8.0` 底层 + 显式分刷 `vbmeta_a/b` 与 `vbmeta_system_a/b`（`--disable-verity --disable-verification`）+ `super` + 双清 `userdata`/`metadata`；`N` 模式**只刷 `super`** 无损保 Root 升级。
  - `package_hybrid_zip.sh` 生成线卡一体包（`7z a -tzip -mx=0`），严格排除 `backup_stock/`、`super.img` 与 `*.tmp` 并扫描防隐私分区泄漏。

---

### 2. 待机功耗、崩溃清理与基础 HAL 补齐

- **问题**：
  1. `/system_ext/priv-app/dpmserviceapp` 后台约 13 次/秒循环崩溃，导致待机功耗居高不下。
  2. 缺少欧加 `IPerformance`、`IOplusProject`、`IDisplayPanelFeature` 服务引发电源键 5 秒亮/息屏卡顿；`vendor-oplus-hardware-performance-V1-service` 等二进制依赖的 `libprocessgroup.so`、`libbase.so` 在 system/vendor 命名空间冲突或符号缺失。
  3. 缺少 `IEngineer/default` 与 `IMixLut3D/default` 导致 `exsystemservice` 内 `SecrecyService` ANR 与 `SurfaceFlinger` 死锁。
  4. `com.oplus.oplus-feature.xml` 中部分 Ace 6 专属动画/高刷特性引发冷启动闪屏；`sys_graphics_game_gpu_control_panel.json` 导致 `GameGpuControlPanel` 崩溃。
- **修复方案**（[build_release_rom.sh](file:///E:/museeee/warsaw-coloros-port/scripts/build_release_rom.sh)、`build_v20.sh`~`build_v22.sh`）：
  - 删除 `dpmserviceapp`，亮屏待机功耗实测降至 **0.36W ~ 0.85W**，`FATAL` 崩溃归零。
  - 植入 `IPerformance/default`、`IOplusProject/default`、`IDisplayPanelFeature/default` 及其 `.rc` / VINTF manifest，并将二进制 `DT_NEEDED` 中的 `libprocessgroup.so` 改为 `libprocessgrp_d.so`、`libbase.so` 改为 `libbasd.so`（随附对应 vendor 副本），实现 0 缺失符号。
  - 植入 `k90_oplus_engineer_stub`（`IEngineer/default`）与 `k90_oplus_mixlut_stub`（`IMixLut3D/default`），配 `dsu-oplus-engineer.rc`、`dsu-oplus-engineer.xml`、`system_ext_service_contexts` 及 `dsu_engineer` CIL 规则。
  - 补充 `dsu_color_mode_sync`（`settings_service:find`、`system_server` `fd:use`/`fifo_file`）与 `stats -> dsu_charger_service` 5 条 SELinux 规则。
  - 清空 `my_product/etc/extension/sys_graphics_game_gpu_control_panel.json` 为 `{}`；从 `com.oplus.oplus-feature.xml` 剔除 `oplus.software.display.adfr_v32_lp`、`oplus.software.starting_window_app_snapshot_support`、`oplus.software.adaptive_smooth_animation`、`oplus.software.performance.app_extreme_high_refresh`。

---

### 3. 通信（中国移动 5G `NR_SA`、VoLTE、5G Wi-Fi）

- **问题**：
  1. **移动 5G 秒掉 4G**：中国移动（`46000`/`46007`）的 AOSP `carrierId = 1435`，与供体 `/my_product/etc/extension/1435_CableWireless/carrierReady/oplus_carrier_config.xml` 撞车，后者配置 `config_oplus_show_5g_pref=false`，导致 `FiveGDemand` 判定不支持 5G 并由 `OplusPrimarySubManager` 强切 LTE（`newMode=22`）。
  2. **VoLTE / SA 默认网络**：需显式开启 VoLTE / VT / WFC 与默认 SA。
  3. **5G Wi-Fi 每 3 秒大量日志刷屏**：`NetworkAssistSys.opex` 因缺少欧加 avbkey 未挂载，触发 `OplusNetd: oplusnetd fail to dlopen OPLUS_NETD`；Ace 6 专属 WLAN HAL/SLA/SmartAssistant 特性不断报空。
- **修复方案**（[build_release_rom.sh](file:///E:/museeee/warsaw-coloros-port/scripts/build_release_rom.sh)）：
  - 删除 `my_product/etc/extension/1435_CableWireless`，并在 `my_region/etc/extension/oplus_carrier_config.xml` 中显式注入 `<boolean name="config_oplus_show_5g_pref" value="true"/>` 和 `<int name="fiveg_visible" value="1"/>`。
  - 在 `my_product/build.prop` 注入 `persist.dbg.ims_volte_enable=1`、`persist.dbg.volte_avail_ovr=1`、`persist.dbg.vt_avail_ovr=1`、`persist.dbg.wfc_avail_ovr=1`、`persist.dbg.allow_ims_off=0`、`persist.radio.volte.dan_support=true`、`ro.telephony.default_network=26,26`、`ro.oplus.radio.auto_nr_mode=3`、`ro.oplus.radio.auto_nr_mode_sub=3`、`persist.sys.oplus.radio.default_sa=true`。
  - 清理 `oplus.features.connectivity.xml`（`dual_sta`、`routerboost`、`connection_selfcure_v3`、`seamless_switch`、`dynamic_pcie_gen_switch`、`smart_antenna`、`rssi_issue_tracker`、`vbat`、`smart_ht40`、`gtx_controller`、`power.limitation`、`sar.txduty`、`download_dbs_or_mcc`、`dynamic_edcca_v2`、`qoe_estimate`、`game_chip`）与 `com.oplus.product.connectivity.common.features.xml` 相关项，在 `connectivity_wifi_smartassistant.xml` 将 `SMART_ASSISTANT_FEATURE` 设为 `false`。
  - 编译 5 KB 零依赖 ARM64 空桩 [oplus_netd_stub.c](file:///E:/museeee/warsaw-coloros-port/native/oplus_netd_stub.c)（导出 `initIptableRestore`、`dispatch_cmd`、`dump_cmd` 返回 `0`），放置于 `/system_ext/lib64/oplusex/com.oplus.NetworkAssistSys/liboplusNetd.so`，不触碰小米内核不存在的欧加 eBPF map。
- **验证结果**：无 Root 下 5G `NR_SA` 稳驻，5G Wi-Fi 稳态运行且刷屏归零。

---

### 4. 双击亮屏（`IOplusTouch` V2 原生 C 桥接）

- **根因（真机抓包 + Codex 字节码/反汇编审计 + DeepSeek 架构评审）**：
  - ColorOS `ColorTouchNodeManagerService` 绑定 `vendor.oplus.hardware.touch.IOplusTouch/default`（V2 ABI，`version=2`，`hash=ef41c5fab372bb5ad6a417f606845c87cf0e9b17`，`tx 1–9`，含 `tx 6` `oneway touchWriteNodeFileOneWay` 与 `tx 8/9` 事件回调注册/注销），缺失导致 `asBinder()` 空指针刷屏。
  - 小米底层运行 `vendor.xiaomi.hw.touchfeature.ITouchFeature/default`（`goodix_ts`，`/dev/input/event7`），`tx 9 = setModeValue(touchId, mode, value)`，其中 `mode 14` 为 `Touch_Doubletap_Mode`；实测写入 `1` 后 Goodix 固件手势掩码从 `0x4 -> 0x6`，在 `Doze_Suspend`、`Doze`、`Off` 与亮息屏/解锁锁屏循环后均稳定上报 `EV_KEY KEY_WAKEUP (143)` 并点亮屏幕（不被重置）。
  - 小米 `tx 1 = getModeCurValue(0, 14)` 因 HAL 读路径数据槽行为始终返回 `0`，不能用作真实状态读回。
- **修复方案**（[warsaw_touch_bridge.c](file:///E:/museeee/warsaw-coloros-port/native/warsaw_touch_bridge.c) + [build_release_rom.sh](file:///E:/museeee/warsaw-coloros-port/scripts/build_release_rom.sh)）：
  - 纯静态 aarch64 C 双 `/dev/binder` fd 架构（`-O2 -Wall -Wextra -Werror -static -pthread`，strip 后 648 KB）：
    - 主线程专职注册并服务 `vendor.oplus.hardware.touch.IOplusTouch/default`（V2，实现 `INTERFACE_TRANSACTION`、`PING_TRANSACTION`、`tx 1–9`、`getInterfaceHash`/`getInterfaceVersion`）。
    - 独立 worker 线程（独立 `/dev/binder` fd / `binder_proc`）专职连接与调用 `ITouchFeature/default`，彻底杜绝单线程嵌套 `BR_TRANSACTION`/`BR_REPLY` 交错死锁；遇 `BR_DEAD_REPLY` 自动释放旧 handle 并退避重查。
  - 状态与返回码契约：
    - `isTouchNodeSupport(dId, nodeFlag)`：仅 `(0, 1)` 返回 `1`，其余（含 `dId=1`、`nodeFlag=21`）返回 `0`。
    - `touchWriteNodeFile` / `OneWay`：`(0, 1)` 转发 `setModeValue(0, 14, val)`，严格校验 `data_size >= 8 && status == 0 && ret == 0` 后才更新内部缓存 `g_dt2w_cached`；其余同步写返回 `-1`。
    - `touchReadNodeFile`：`(0, 1)` 返回精确无换行 `"0"` / `"1"`（读内部缓存）；其余返回非空 `""`（避免 NDK `std::string` 解码 `UNEXPECTED_NULL`，同时让 Java `ScreenOffGestureService.U0` 的 `Integer.parseInt("", 16)` 落入安全回退保留 `nodes = 0`）。
    - 同步等待使用 `CLOCK_MONOTONIC` 条件变量 + `ETIMEDOUT` 持锁复核 + 退出 `pthread_kill`/`pthread_timedjoin_np`；不设置 `FLAT_BINDER_FLAG_ACCEPTS_FDS`（`flags = 0x13`）；`binder_write_only` 循环检查 `ioctl` 与 `write_consumed`；`memcpy` 安全读取 `flat_binder_object`；`/dev/kmsg` 改为 `--kmsg` 可选参数实现生产零 AVC。
  - **SELinux 与 VINTF**：复用 `system_ext_sepolicy.cil` 中已有的 `hal_oplus_touch_aidl_default` 域（避开 `vendor_sepolicy` 对新域 `find hal_touchfeature_xiaomi_service` 的 `neverallow base_typeattr_271_202404`），**零新增 CIL 规则**；在 `system_ext_file_contexts` 标注 `u:object_r:hal_oplus_touch_aidl_default_exec:s0`；配置 `/system_ext/etc/init/warsaw_touch_bridge.rc`（`class hal`，`user system`）与 `/system_ext/etc/vintf/manifest/manifest_touch_aidl.xml`（`type="framework"`, `version="2"`）。
- **验证结果**：无 Root `Y` 刷开机后 `init.svc.warsaw_touch_bridge=running`（`u:r:hal_oplus_touch_aidl_default:s0`），`IOplusTouch/default: found`，零 `asBinder()` NPE，零 touch SELinux AVC，切换开关实时驱动 `0x4 ↔ 0x6`，息屏/AOD 双击稳定亮屏。

---

### 5. AOD 亮度、全景息屏与「睡死」修复

- **根因**：
  1. `OplusDisplayPowerControllerExtImpl.<clinit>` 读取 `ro.oplus.display.aod.brightness`（缺省 `"1.0"`），在 `DOZE`/`DOZE_SUSPEND` 下把亮度强行覆写为 `1/8191` 导致极暗。
  2. 缺少静态 Doze RRO，导致 `DozeService` 入口未启用。
  3. `SmoothTransitionController.initSmoothTransitionState()` 查询 `IDisplayPanelFeature` `feature=217 (0xD9)`，原值未解锁全景息屏与全景全天位掩码。
- **修复方案**（[build_release_rom.sh](file:///E:/museeee/warsaw-coloros-port/scripts/build_release_rom.sh)、[patch_panel_feature_217.py](file:///E:/museeee/warsaw-coloros-port/scripts/patch_panel_feature_217.py)、[config.xml](file:///E:/museeee/warsaw-coloros-port/app/MuneotOSAodOverlay/res/values/config.xml)）：
  - `/system/build.prop` 写入 `ro.oplus.display.aod.brightness=1600`（实测 AOD `13.22 nits`）。
  - 编译并静态启用 `MuneotOSAodOverlay.apk`（`config_dozeComponent=com.android.systemui/.doze.DozeService`、`config_dozeAlwaysOnDisplayAvailable=true`、`config_screenBrightnessDozeFloat=0.20`）。
  - 使用 `patch_panel_feature_217.py` 对 `vendor.oplus.hardware.displaypanelfeature-service` 执行 17 条 ARM64 指令原地补丁（输入 SHA-256 `29efd161...` → 输出 SHA-256 `54ed981b...`），使 `feature=217` 返回 `[0x0E]`（`0x02` SmoothTransition | `0x04` 全景息屏 | `0x08` 全景全天）。
  - 此前用户反馈的 AOD 长时间「睡死」现象在合入 `warsaw_touch_bridge` + 干净 `Y` 刷后实机复测确认已解决。

---

### 6. 正常/自动亮度、165Hz 高刷与挖孔校准

- **正常与自动亮度**：Ace 6 `display_brightness_config_default.xml` 的 `min=222` 抬高暗光下限，且将室内 148 lux（约 `91 nits`）映射到 `3864/8191 (47.2%)`，在 K90U 线性度不同的 HWC 上过亮约 2 倍。修复方案：移除旧 `display_id_4630946230211585427.xml`，将 `min` 改为 `2` 并按 `nits = 2.0 + 484.183 * ((L - 1) / 8190.0)^1.15` 重校准 `1..8191` 表（使 `91 nits` 映射到 `~1860/8191 ≈ 22.7%`，`33 nits` 映射到 `~750 ≈ 9.2%`，与 `8192+` HBM 平滑衔接）。
- **165Hz 高刷**：`build_v15.sh` 补齐 ColorOS `mode 8` 第 5 槽位（rate ID `7`）刷新率配置，配套 `oplus-color-mode-sync` 与 `displaycolorfeature`。
- **流体云挖孔位置**：`/my_product/build.prop` 写入 `ro.oplus.display.screenhole.positon=599,45:673,119`。

---

### 7. 100W SuperVOOC 超级快充与 8550mAh 电池容量

- **根因**：欧加 `ICharger` 无法直接识别小米快充 sysfs；且小米 `xm_power` 从 `PD (18W)` 握手升级到 `PD_PPS (100W)` 时不会向 ColorOS `OplusBatteryService` 主动补发状态刷新事件，导致 SystemUI 卡在 18W。
- **修复方案**（[xmchgshim.c](file:///E:/museeee/warsaw-coloros-port/native/xmchgshim.c)、[build_v30.sh](file:///E:/museeee/warsaw-coloros-port/scripts/build_v30.sh)、[build_v34.sh](file:///E:/museeee/warsaw-coloros-port/scripts/build_v34.sh)、[build_release_rom.sh](file:///E:/museeee/warsaw-coloros-port/scripts/build_release_rom.sh)）：
  - `power_profile.xml` 中 `battery.capacity` 由 `7800` 改为 `8550`。
  - 直链 bionic `libc.so`/`liblog.so`/`libbinder_ndk.so` 编译 `xmchgshim` 注册 `ICharger/default`：拦截 `tx 128`（flag 1/2/3）读取 `/sys/class/xm_power/charger/charger_common/{quick_charge_type,power_max}`（回退 `/sys/class/qcom-battery/`），其余事务透明转发 `ICharger/orighal`。
  - 新增 detached `pthread` 监听线程 `watch_fastchg`，检测到 `qct`/`pmax`/`real_type` 变化时向 `/sys/class/power_supply/battery/uevent` 连写两次触发 `OplusBatteryService` 即时重查；配套 `muneot_fastchg_uevent.rc`（在 `on boot` 与 `on property:sys.boot_completed=1` 设置 `chown system system`、`chmod 0664`）与 10 条 `dsu_charger`/`init`/`horae`/`midasd` SELinux CIL 规则。
- **验证结果**：无 Root `Y` 刷实测秒切 **100W 超级快充**，闪电图标与流体云正常。

---

### 8. 主动散热风扇（ColorOS 原生设置 UI 联动）

- **演进路线**：`v30–v31` 先用自研 `dsu_fand.c` + `DsuFanControl.apk`（App + QS 磁贴，0–4 档与滞回温控）验证硬件通路；`v32–v33` 迁入 Ace 7 Pro `DeviceSettings` 原生 UI + `warsaw_fan_misc_bridge.c`；正式版删除 `DsuFanControl`/`dsu_fand` 避免双守护抢写节点。
- **最终双层根因与修复方案**（[warsaw_fan_misc_bridge.c](file:///E:/museeee/warsaw-coloros-port/native/warsaw_fan_misc_bridge.c)、[build_release_rom.sh](file:///E:/museeee/warsaw-coloros-port/scripts/build_release_rom.sh)、[fan_configs_v2.xml](file:///E:/museeee/warsaw-coloros-port/configs/coolapk_fixes/fan/fan_configs_v2.xml)）：
  - **硬件写失败 `errno=13`**：`plat_sepolicy.cil` 未给 `init` 对 `vendor_sysfs_xm_power` 的 `setattr`，且 `post-fs-data` 时 `xiaomi_fan` 尚未 probe。修复：补齐 6 条 `init` / `dsu_fan_bridge` 对 `vendor_sysfs_xm_power` 的 CIL 规则，并在 `on property:sys.boot_completed=1` 再次 `chown system system` + `chmod 0660` 后启动 `warsaw_fan_misc_bridge`。
  - **上层卡 `Speed[0]`**：`com.oplus.oplus-feature.xml` 残留 Ace 6 的 `oplus.misc.fan.extra_v3.support` 强制 `Aeolus` 实例化 Ver 3.0 Orchestrator 忽略 v2 无级滑条。修复：剔除 `extra_v3` 强制走 Ver 2.0，并在 `on post-fs-data` 删除旧 `/data/oplus/os/fan_configs_v2.xml` 防止 RUS 覆盖。
  - **手动档锁屏保持**：`fan_configs_v2.xml` 中 `KeyguardLocked` 的 `speed_level` 置为 `1`（手动模式锁屏保持滑条转速，总开关关闭仍立即停转）。

---

### 9. 屏下超声波指纹与锁屏/隐私密码

- **根因**：
  1. 供体缺少小米指纹图标位置配置；`oplus.fingerprint.unlock_without_icon.xml` 抑制了相关命令交互。
  2. ColorOS 的 `oplus-services.jar` 查询欧加 binder `tx 1019` 获取录入总次数，在小米 `mfp-daemon`（`goodix_us2`）上返回 `-74` 导致 `total=0`，`NewFingerEnrollActivity` 永远无法完成录入。
- **修复方案**（[patch_services_fp.py](file:///E:/museeee/warsaw-coloros-port/scripts/patch_services_fp.py)、[patch_oplus_services_fp.py](file:///E:/museeee/warsaw-coloros-port/scripts/patch_oplus_services_fp.py)、`build_v23.sh`/`build_v27.sh`/`build_v29.sh`）：
  - 拉起原厂 `mfp-daemon`，设 `vendor.fingerprint.aidl.support=1`、`persist.vendor.fingerprint.sensor_type=ultrasonic`、`optical.support=561::2003`、`optical.iconlocation=690`（`2772 - 690 = 2082` 精确对齐传感器中心）；移除 `oplus.fingerprint.unlock_without_icon.xml`。
  - **双 JAR 字节码补丁（不改 `Settings.apk` 签名）**：`patch_services_fp.py` 修复录入进度报告，`patch_oplus_services_fp.py` 让 `FingerprintServiceProviderExtImpl.getEnrollmentTotalTimes(I)I` 直接返回 `20`。
  - 补齐 `vendor_mfp-daemon` 读 `vendor_touch_hostprocess_prop` 及 `dsu_cryptoeng` 对 `vendor_persist_data_file` 的 `setattr`/rename 规则（同步保证锁屏密码、隐私密码正常）。

---

### 10. 2D 人脸识别（`IFace/default` v4）

- **根因**：小米原厂 `mifaced` 强依赖高通 Trusted VM（`tvmmink:5008`），在 ColorOS 跨厂环境中录入失败。
- **修复方案**（[build_release_rom.sh](file:///E:/museeee/warsaw-coloros-port/scripts/build_release_rom.sh) `[2.9/6]`）：
  - 重打包原厂 `odm_a.img`，**仅删除 5 个 `miface` 冲突文件**（`bin/hw/mifaced`、`etc/init/miface.rc`、`etc/init/miface_start_wait_mitee_boot_completed.rc`、`etc/vintf/manifest/android.hardware.biometrics.face-v4.xml`、`lib64/libmiface.so`），完整保留相机人脸模型。
  - 重打包原厂 `vendor_a.img`，**仅注入 7 个 `facehal` 文件**（`bin/hw/android.hardware.biometrics.face-service.facehal`、`etc/init/...facehal.rc`、`etc/vintf/manifest/...facehal.xml`、`lib64/{libfacehal_jni,libjni_stfaceunlock_api,libtensorflowlite,libtensorflowlite_gpu_delegate}.so`），显式设置 `hal_allocator_default_exec` / `vendor_configs_file` / `vendor_file` 标签并在 `[3.5/6]` 断言验标签与旧文件已删除（避免第三方 `odm.img` 中的 7 处 HAL/VINTF 重复冲突）。

---

### 11. 免 Root 微信 Soter 指纹支付

- **根因**：
  1. 供体 OnePlus `SoterService.apk`（Oplus 签名）无法对接小米 K90 Ultra 原厂 AIDL `ISoter/default` + `MITEE`。
  2. 全局将 `ro.product.brand`/`manufacturer` 改为 Xiaomi 会导致小布助手等欧加定制 App 弹窗闪退。
- **修复方案**（[build_release_rom.sh](file:///E:/museeee/warsaw-coloros-port/scripts/build_release_rom.sh)、[warsaw_device_profile.json](file:///E:/museeee/warsaw-coloros-port/configs/coolapk_fixes/soter/warsaw_device_profile.json)、`tools/WeChat_Fingerprint_DevKit_Sanitized/`）：
  - 从 K90 Ultra 原厂包提取未改签 `SoterService.apk`（45,582 B，SHA-256 `19caa401...`）替换 `/system_ext/app/SoterService/SoterService.apk` 并移除供体旧 `oat/`。
  - 使用 `patch_wechat_identity_smali.py` 修改 `oplus-framework.jar` 的 `android.app.OplusActivityThreadExtImpl.hookBindApplication`：仅在 `ApplicationInfo.packageName.equals("com.tencent.mm")` 时对齐 5 项 `Build` 字段（`Xiaomi` / `M332BF` / `17` / `OS4.0.11.0.XHPCNXM` / `CP2A.260605.016`），全局维持 `OnePlus` / `PLQ110`。
  - **必做**：同步删除 `oplus-framework.jar.fsv_meta`、`boot-oplus-framework.vdex(.fsv_meta)` 以及 `arm`/`arm64` 下全部 `boot-oplus-framework.*`，并在 `[3.5/6]` 加入构建门禁断言。
  - 另附 `native/wechat_soter_zygisk.cpp` 作为 Zygisk 原型参考与脱敏开发者工具包 `WeChat_Fingerprint_DevKit_Sanitized`。

---

### 12. 原厂小米相机（`MiuiCamera`）移植

- **修复方案**（`build_v23.sh` ~ `build_v29.sh`）：
  - 删除不可用的 ColorOS `OplusCamera`，移植 K90 Ultra 原厂 `MiuiCamera.apk`、`privapp-permissions-miuicamera.xml`、`public.libraries-xiaomi.txt` 及 `CameraCtaStub.apk`。
  - **修复 `PROP_VALUE_MAX`（91 字节）截断**：将 `vendor.camera.aux.packagelist` 精简为 `android,com.android.camera`，`persist(.vendor).camera.privapp.list` 精简为 `com.android.camera`，完整暴露 7 颗镜头。
  - **对齐设备身份激活适配层**：`/my_manifest/build.prop` 设 `ro.product.device=warsaw` + `persist.vendor.cameraid.totalnum=7`（激活 `Camera2CompatAdapterRole`），`product/etc/build.prop` 写入小米相机/MIVI 属性。
  - **修复闪退并保留后处理**：移除不匹配的 `dada` `cameraopt` 5 文件（解决 `MemoryOpt` JNI 闪退），保留 `libmicampostproc_client.so` 等后处理伴生库。

---

### 13. 音频子系统（外放 / 音量曲线 / 录屏内录 / 蓝牙 A2DP 崩溃）

1. **扬声器发声（纯 `super` 覆写）**：`dsu-audio-bind.rc` 通过 `bind mount` 将 `/system/system_ext/etc/dsu_resourcemanager_sun_mtp.xml` 挂载到 `/odm/etc/audio/sku_sun/resourcemanager_sun_mtp.xml`，仅将 `<speaker_protection_enabled>` 从 `1` 改为 `0`，不硬改 `/odm`。
2. **流畅播放 & 后台音频刷屏清零**：
   - 关闭损坏的 Oplus Spatializer 与 `deep_buffer`（`ro.audio.spatializer_enabled=false`、`ro.audio.spatializer_type=none`、`audio.deep_buffer.media=false`）。
   - 清空 `my_product/etc/permissions/oplus.product.features_audiox.xml`，设 `ro.oplus.audio.effect.type=none` 并关闭 `low_latency_game_effect` 系列属性（停掉 3s `AudioxService` 循环）。
   - 删除 `my_product/priv-app/OVoiceManagerService`（消除每 5 秒 `audiohalservice.qti` 查找不存在的 `aispeech` SoundTrigger 模型刷屏）。
3. **音量曲线（贴合原厂 K90U）**：
   - `build_v20.sh` 对 `libaudiopolicyenginedefault.so` 偏移 `0x196CC` 做 8 字节补丁（`3F2303D5FF0301D1 -> E10DF91081010014`）打通自定义曲线路径。
   - `dsu-audio-bind.rc` `bind mount` 覆写 `/vendor/etc/audio_policy_engine_stream_volumes.xml`：`v21` 解除原厂 `-12 dB` 上限拉满至 `0 dB`，`v27` 将外放 `1%` 起步由 `-48 dB` 压低至 `-6800 mB`（`-68 dB`），解决低音量过响。
4. **录屏内录软重启修复**：
   - **根因**：V5 `libaudiopolicy.so` 的 `legacy2aidl_AudioMix` 将 `expected<AudioMix, int>` 索引写入 `+0x180`，而 V6 `libaudiobase.so` 从 `+0x178` 读取（差 8 字节），触发 `bad_variant_access` 导致 `system_server` 软重启。
   - **修复**：**保留其余 4 个 V5 音频转换库**，仅单独替换 Android 17 V6 `libaudiopolicy.so`（64 位 + 32 位）至 `/system/lib64/` 与 `/system/lib/`，实测录屏内录正常。
5. **蓝牙 A2DP 游戏场景 `audioserver` 连环 `SIGABRT` 修复**：
   - **根因（Gemini + Codex 反汇编双引擎实锤）**：`PlaybackThread::threadLoop_write` (`0x133C90`) 传入欧加自定义事件 `event 9`（`AUDIO_OUTPUT_UPDATE_IO_LATENCY`）→ `libaudioflingerextimpl.so` 在 `0x9D1F4` 调用 `PlaybackThread::ioConfigChanged_l` → `AudioFlinger::ioConfigChanged` (`0x910B8`) 无法识别 `event 9` 返回 `BAD_VALUE` → `0x91694` 触发 `__android_log_assert`（`Line: 2801`）`SIGABRT`（单晚连崩 15 次；实测关 `ro.oplus.audio.support.a2dp_lea_delay_optimize=false` 无效）。
   - **修复**（[build_release_rom.sh](file:///E:/museeee/warsaw-coloros-port/scripts/build_release_rom.sh#L297-L333)）：对 `/system_ext/lib64/libaudioflingerextimpl.so` 文件偏移 **`0x9D1F4`** 执行带 SHA-256 严格校验的 4 字节原地补丁：
     - `31 d0 00 94` (`bl PlaybackThread::ioConfigChanged_l`) → **`1f 20 03 d5` (`nop`)**
     - 原库 SHA-256：`d8007e946b2e72a6c13818c4446dc205f280dd625c71110cdaae116fe4b9ae62`
     - 补丁后 SHA-256：`e48a7cd876b462a3cdf9d5907fbe979f961067e06b5770986c30ed242f73292c`
     - 完整保留 `0x9D1F0` 标志位清零与 `0x9D204` `std::mutex::unlock`，无死锁/状态残留，不碰外放/录音/内录/蓝牙编解码。
   - **验证**：无 Root `Y` 刷机后已实核设备上 `sha256sum` 为 `e48a7cd8...`，启动零 `audioserver` 崩溃 / 零 `legacy2aidl` 报错（仍建议长时间蓝牙游戏与录音/内录长测回归）。
6. **蓝牙编解码属性**：在 `my_product/build.prop` 与 `system_ext/etc/build.prop` 注入 `a2dp_aac_abr`、`3rd.lhdcv5.support`、`a2dp_offload`（`sbc-aac-aptx-aptxhd-ldac`）、`persist.bluetooth.a2dp.lhdc=true` 等。

---

### 14. 品牌定制、精简、浏览器替换与配套工具

- **「关于本机」定制**：静态 RRO `MuneotOSAboutOverlay.apk` 注入 60fps 专属动画与定格末帧（不破坏系统签名）；`ro.build.display.id(.show)=MuneotOS V2.0.0`，严格保留数字型 `ro.build.version.oplusrom.display=17.0.1`。
- **预装精简**：移除 `HeytapReader`、`BaiduInput_U_Product`、`SogouInput_U_Product_Del`、`Instant`、`Pictorial`、`LinktoWindows`、`ChildrenSpace`、`OplusOperationManual`、`Browser`、`OVoiceManagerService`；保留小布输入法（`com.oplus.keyboard`）与恢复原生 `FileManager.apk`（`com.coloros.filemanager`）。
- **Via 浏览器替换**：将官方 `ViaBrowser.apk`（`mark.via` / `mark.via.Shell`）装入 `/my_stock/app/ViaBrowser/`，同步更新 `/my_stock/applist/applist.txt`、桌面布局（`default_workspace.xml`/`_simple.xml`）、`refresh_rate_config.xml`、`sys_dynamic_frame_config.xml`、`sys_hans_hardcoded_app_type_list.xml`、`sys_memory_nirvana_config.xml`、`app_launch_opt_list.xml`、`connectivity_wifi_qoe.xml`、`connectivity_wifi_smartassistant.xml`。
- **自研工具**：
  - `MuneotLog.apk`（`/system/priv-app/MuneotLog/` + `READ_LOGS` privapp-permissions，免 Root 导日志）
  - `K90UMonitor.apk`（免 Root 持久功耗监测 + 游戏悬浮窗）
  - `tools/Muneot_ADB_Toolbox.bat`（电脑端 ADB 工具箱）
  - 可选 Zygisk 模块：`Muneot_Sgame165_Zygisk_KSU.zip`（王者荣耀 165Hz 帧率伪装 `vivo A2606A`）

---

## 四、版本演进时间线

| 阶段 / 版本 | 主要里程碑 |
|---|---|
| DSU `v1` | 首次在 `warsaw` 上跑通 Ace 6 ColorOS 17 多分区 DSU 镜像组（`my_*` 嵌入 + SELinux 上下文） |
| DSU `v15–v22` | 165Hz mode 8、指纹/相机基础准备、扬声器 `speaker_protection_enabled=0`、音量曲线 `0x196CC` 补丁、`IPerformance`/`IOplusProject`/`IDisplayPanelFeature` 去 5s 延迟、关 Spatializer/`deep_buffer` |
| DSU `v23–v29` | 移植 `MiuiCamera`（7 镜头、`<91B` 白名单、`warsaw` 身份、去 `cameraopt` 保后处理）、超声波指纹双补丁与 `iconlocation=690`、低音量 `-68 dB` 重调、`dsu_cryptoeng` 完善 |
| DSU `v30–v34` | `8550mAh` 容量、`dsu_fand` + `DsuFanControl` → Ace 7 Pro `IOplusMisc` 原生风扇桥接、bionic `xmchgshim` 100W 识别 |
| `MuneotOS V1.0.0.0` | 正式线刷包（43 个纯官方 `OS4.0.8.0` 底层 + Y/N 双模式）、移除 `dpmserviceapp`、定制 `MuneotOSAboutOverlay`、`K90UMonitor` |
| `MuneotOS V1.6.0–V1.6.2` | 无签名 `vbmeta` 修复 Y 刷卡 Fastboot、AOD 亮度 `1600` + 全景 `feature=217->0x0E`、正常/自动亮度 `gamma=1.15`、录屏内录 V6 `libaudiopolicy.so`、2D 人脸 `facehal`、冷启动防闪、挖孔校准、风扇 `extra_v3`/`errno=13` 根治、精简 + Via + `MuneotLog`、VoLTE & 删 `OVoiceManagerService` |
| `MuneotOS V1.6.3` | 移动 5G `NR_SA`（删 `1435_CableWireless` + `config_oplus_show_5g_pref=true`）、5G Wi-Fi 刷屏清零（`liboplusNetd.so` 空桩）、100W `PD->PD_PPS` 原生 `pthread` + `uevent` 刷新 |
| `MuneotOS V1.6.4 / V2.0.0` | 免 Root 微信 Soter 指纹支付（原签 `SoterService.apk` + `oplus-framework.jar` 仅微信局部对齐），版本升至 `MuneotOS V2.0.0` |
| **本轮（V2.0.0 最新打包 Y 刷验收）** | 蓝牙 A2DP `audioserver` 崩溃 `0x9D1F4` NOP 补丁 + 双击亮屏原生 `IOplusTouch` V2 桥接（`warsaw_touch_bridge`）+ AOD 长时间睡死复测解决（均已合入 `build_release_rom.sh` 并通过无 Root Y 刷） |

---

## 五、已验证避坑清单（严禁踩回）

1. **绝不替换其余 4 个 V5 音频转换库**：替换会导致全系统无声且抖音/视频画面卡死（当前仅单独替换 Android 17 V6 `libaudiopolicy.so` 修录屏内录）。
2. **绝不将全局 `ro.product.brand` / `manufacturer` 改为 Xiaomi / Redmi**：会导致小布助手等欧加定制 App 弹窗闪退；全局维持 `OnePlus` / `PLQ110`，仅在 `oplus-framework.jar` 对 `com.tencent.mm` 局部对齐。
3. **绝不将 `ro.build.version.oplusrom.display` 改为非数字字符串**：必须保持 `17.0.1`，否则「关于本机」`Integer.parseInt` 闪退。
4. **替换 `oplus-framework.jar` 时必删旧 `boot-oplus-framework.{art,oat,vdex}` 及 `.fsv_meta`**：否则 ART 继续加载旧 boot image。
5. **`Windows-Flash.bat` 必保持 GBK (CP936) + CRLF**：`Y` 模式显式分刷 `vbmeta_a/b` & `vbmeta_system_a/b`；`N` 模式仅刷 `super`；**绝对禁止回锁 Bootloader**。
6. **不要整包合入 `K90_AUDIO_ROM_V6.zip`**：其 20ms 轮询守护会改全局 Master Mute/Volume、依赖 Permissive 且硬改 `/vendor`/`/odm`。
7. **不要照搬 Flyme `mz_*` 设置键**，也不要盲目翻转 `config_dozeAfterScreenOff`。
8. **仅在 `E:\museeee\warsaw-coloros-port` 内操作 Git**，绝不在 `E:\museeee` 根目录 `git init`/`push`；打包公开包严格排除 `backup_stock/` 与裸 `super.img`。

---

## 六、最新验收快照与待收尾/积压项

### 无 Root `Y` 刷 + 环境检测快照（2026-12-18）
- 无 Root 运行环境：`su: NONE`、`SELinux=Enforcing`、槽位 `_a`、`MuneotOS V2.0.0`、`oplusrom=17.0.1`。
- 服务与补丁核验：`warsaw_touch_bridge`（`u:r:hal_oplus_touch_aidl_default:s0`）`running`、`warsaw_fan_misc_bridge` `running`、`IOplusTouch/default: found`、`libaudioflingerextimpl.so` SHA-256 = `e48a7cd8...`、零 `asBinder()` NPE、零 `audioserver` 崩溃、零 touch AVC。
- 8 张环境检测报告（已恢复 KSU 3.3.2、开启 USB 调试状态）：
  - `MemoryDetector v2.1`：✅ `Looks fine! Nothing is found.`
  - `Momo 3.5.0`：🟡 仅 `已开启调试模式`
  - `Ruru V1.1.1` / `Applist Detector`：常规/Api/Libc/Syscall/Xposed/Magisk 全 ✅，仅 `已开启usb调试` 与 `PM 命令查询`（子项全 ✅）标可疑
  - `Hunter 6.52`：文件/Root Dir/Dex 全笑脸，仅 `Find Apexd Boot Time`（`3621532029`）异常；普通应用读到 `ifaa_error_Bind service failed, soter_null` 属全局 `OnePlus` 伪装下的预期行为
  - `Native Test ++`：🔴 `Found Injection (01)`（移植+KSU 环境常见项，无实际 App 拦截时不建议折腾）

### 待收尾与 P1 积压（供后续迭代）
1. **待 `git commit`**：本轮修改的 `scripts/build_release_rom.sh`（蓝牙 `0x9D1F4` + `warsaw_touch_bridge`）、`native/warsaw_touch_bridge.c`、`configs/coolapk_fixes/touch/warsaw_touch_bridge` 尚未提交至 git。
2. **脚本细节修正提醒**：`scripts/build_release_rom.sh` 第 141/148/149 行存在历史编码占位符 `?? Ace 6`（英文 `ro.vendor.oplus.market.enname` 仍为 `OnePlus Ace 6`），后续重打包前建议修正回 `一加 Ace 6`。
3. **长测回归建议**：蓝牙 A2DP 游戏长时间稳定性、蓝牙音画同步、录音/录屏内录回归；若发现部分 App 0 音量仍有声，可在 `/vendor/etc/audio/sku_sun/audio_effects*.xml` 中剔除 `dlb_music_listener` 并改用 `dsu-audio-bind.rc` `bind mount` 覆盖；另可按需将外放 `100%` 点从 `0 mB` 微调至 `-200 ~ -300 mB`。
4. **高频 SELinux `avc: denied` 清理（任务 C / P1）**：
   - `priv_app -> vendor_qdsp_device (chr_file) { open }`、`vendor_xdsp_device { read }`、`adsprpcd_file`
   - `oiface -> dsu_charger_service { find }`、`vendor_sysfs_battery_supply { search }`（补齐后便于游戏调度读电池/充电状态）
5. **后台非致命刷屏备查**：`horae` 缺 `/proc/shell-temp`、`SchedAssist` `mSharedBinderUxFd=-1`、`PerformanceService` 缺 `sched_impt_task`、`[UAH_CLIENT]` 缺 URCC、`OplusHansManager` 缺 `IHansComunication`。
