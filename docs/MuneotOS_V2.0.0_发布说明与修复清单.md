# MuneotOS V2.0.0 发布说明与修复清单（Redmi K90 Ultra / `warsaw`）

> **发布日期**：2026-12-21  
> **移植供体**：OnePlus Ace 6（`PLQ110_17.0.1.200(CN01)`，ColorOS `17.0.1.200` / Android 17 SDK 37）  
> **目标机型与底包**：Redmi K90 Ultra（`warsaw`，SM8750 / 骁龙 8 至尊版，1280×2772 165Hz，8550mAh / 100W），HyperOS 4 `OS4.0.8.0.XHPCNXM` 底层 / 内核 `6.6.118`  
> **安全与纯净度**：`SELinux = Enforcing`，对外发布包 **默认纯净无 Root**（不预置 KernelSU / Magisk / Zygisk），Widevine L1 完好

---

## 一、发布产物与 SHA-256 校验

| 文件 | 大小 | SHA-256 | 用途 |
|---|---:|---|---|
| `images/recovery.img` | `104,857,600` B（100 MiB） | `4a6edc709919ea49d66e6a4dab4dec55fa5709f743eb3fb3a04dd1fb0f979e37` | **Skyward v5 Recovery**（`Y` 模式双槽刷入 `recovery_ab`；原厂备份位于 `backup_stock/recovery_stock_OS4.0.8.0.img`） |
| `images/super.img.zst` | `8,426,752,180` B（7.85 GiB） | `50aca722651f05022fe96a08696ef9a49df019357bf3d2a5ee3cdff68cb4d951` | PC 线刷核心镜像（`Windows-Flash.bat`） |
| `recovery_zips/MuneotOS-warsaw-V2.0.0-FIRST.zip` | `9,220,668,669` B（8.59 GiB） | `9529395267c0fb0bb00b1f4f96ffaab28a6581c1b4b3ddcc6f1a40ae9ae62952` | **首次安装 / 跨系统卡刷包**（含 OS4.0.8.0 底包 + 引导 + **双槽 Skyward v5** + vbmeta + super，刷完自动清理旧 `/metadata` 密钥防 `-38`） |
| `recovery_zips/MuneotOS-warsaw-V2.0.0-UPDATE.zip` | `8,428,836,426` B（7.85 GiB） | `9839cc86812957eddc8331e97520a3de7dbba01e834d91b7488795fa74fec7c7` | **MuneotOS 内升级卡刷包**（仅刷 super，不清数据、不覆写 Root/Rec） |
| `D:\Skyward_warsaw_OS4.0.8.0_v5_双槽发布包.zip`（独立双槽 Rec） | `93,326,625` B | `6d5860df37fb8e75d2cd39aac76cadae528829f711efe58bb2e24710d3dd71b1` | 独立 Skyward v5 双槽发布包（含 Fastboot / 手机 Root / 卡刷双槽） |

> 完整校验表已同步写入发布目录 `SHA256SUMS.txt`。

---

## 二、已修复功能与核心特性清单

### A. 2026-12-19 ~ 12-21 新增修复与调优
1. **手动亮度滑块感知曲线 + `3800` 断崖根治**
   - 定位出 ColorOS 多位调光模式下 `SystemUI` 线性写入 `screen_brightness`（`2..8191`），而 `oplus-services.jar`（`OplusDisplayBrightnessExponentModel`）忽略 AOSP 样条并按行号读取 `display_brightness_config_default.xml` 第 1 列 `col1`（`mPanelBrightness`）。
   - 重校准 `col1` 为平滑感知曲线 `0.04*t + 0.96*t^2.2`（`0%..100%` 铺开低端室内微调区间，`col1[8191]=8191.000` 衔接 HBM 区）。
   - 4 字节原地补丁 `oplus-services.jar`（`classes.dex @ 0x4e6d42: 6000c76c -> 12000000`，脚本 `patch_oplus_services_aod_bypass.py`），彻底消除 `ro.oplus.display.aod.brightness=3800` 引发的下半段线性旁路与 `3800` 断崖跳变，实测 `2..8191` 全段严格单调平滑（`sb=400→48`，`821→148`，`1640→497`，`2459→1085`，`3278→1942`，`3700→2495`，`3900→2791`，`4096→3091`，`8191→13348`）。
2. **自动亮度二次套曲线偏暗修复**
   - 修复 `display_brightness_config_default.xml` 第 3 列 `col3`（nits）因与 `col1` 同曲线导致 `nits -> col1` 退化回线性、实测 `56 lux -> hw=345` 过暗的问题。
   - 改为 `nits = 2.0 + 484.183 * curve(curve(t))`（保持手动滑块与 AOD 不变），实测 `61.6 lux -> sb=3571 -> panel_hw=2324`，恢复正常室内舒适亮度。
3. **内置 `LOVE_HP V2.0-Stable` 原生调度与接近去温控（可免 Root、可搭配 Scene 使用）**
   - 新增原生 `init` 服务 `muneot_sched_tune`（`/system_ext/bin/muneot_sched_tune`，随 `sys.boot_completed=1` 在 `SELinux=Enforcing` 下运行，添加 `oneshot` 防止自动避让独立 `love_hp_8elite` 模块时被 `init` 反复拉起）。
   - 合入 `powercfg.sh` 与 `hp_adaptive.sh` 核心策略：关闭 WALT `adaptive_{high,low}_freq` 脉冲锁频、`sched_util_clamp_max=1024`、解锁 `thermal_message/cpu_limits`、`cpu_nolimit_temp=49500`、`temp_state=0`、`market_download_limit=0`、`core_ctl`（`88 88`/`62 62`/`16`，sysfs 写入补齐换行符 `\n` 并在亮屏循环持续维护）、清理小米 `migt`/`metis`/`mi_game` 干扰、`smart_freq/ipc_freq_levels`、亮屏防偷跑与息屏压制超大核省电。
   - 随包预置完整 `8elite` JSON 配置至 `/system_ext/etc/muneot_sched/8elite/`（17 个文件，供搭配 Scene 使用）。
   - 在 `odm_a.img` 中将 **54 个**限频 `thermal-*.conf` 替换为对应的 `thermal-nolimits*.conf`，**严格保留** `thermal-nolimits*.conf`、`thermal-chg-only*.conf`（充电保护）、`thermal-odm-map.conf`、`thermal-map-yanan.conf`。
   - 全分区 `secilc -N` 编译校验通过，实机确认 `init.svc.muneot_sched_tune=running`。
4. **关于本机处理器显示修复**
   - 反汇编 `Settings.apk/classes2.dex`（`OplusDeviceInfoUtils.getCpuName()`）确认其按 `ro.product.cpuinfo` → `ro.product.oplus.cpuinfo` → `/proc/cpuinfo` `Hardware:` 顺序读取（不读 `ro.soc.model`）；在 `my_manifest/build.prop`、`my_product/build.prop` 补齐 `ro.product.cpuinfo=SM8750`、`ro.product.oplus.cpuinfo=SM8750`（并保留 `vendor/build.prop` `ro.soc.model=SM8750`），准确匹配 `/my_stock/etc/extension/config_processor_com.android.settings.xml` 中的「骁龙®8至尊版移动平台」。
5. **Via 浏览器内置修复**
   - 清理 `ViaBrowser.apk` 尾部 EOCD 后多余的 `7,614` 字节垃圾数据（原 `2,736,893` B → 修复后 `2,729,279` B，`apksigner` v1+v2 校验通过、`mark.via 7.6.1`），并迁至 `/system/app/ViaBrowser/ViaBrowser.apk` 由 AOSP `PackageManagerService` 原生扫描安装，保留桌面图标及系统配置重定向。
6. **抬手亮屏修复**（已实机验收通过）。
7. **Skyward v5 Recovery 适配与双卡刷包（`FIRST.zip` / `UPDATE.zip`）**
   - 修复 Goodix `enable_touch_raw` 启动/休眠唤醒竞态导致息屏后触摸失灵、`DrmLibFs` `wlan_mac.bin` 路径错误、无 `awk` 环境脚本兼容、`FIRST.zip` 卸载 `modem_a` 与 `blockdev --setrw` 写入校验。
   - `update-binary.first` 已加入刷完自动清理旧 `/metadata/vold/metadata_encryption`（保留 `/metadata/skyward` 配置），彻底避免从更高安全补丁系统跨刷重启进 Skyward 时触发 KeyMint `-38` 解密报错。
8. **蓝牙 LHDC 安全属性合入**
   - 仅合入安全属性（`persist.bluetooth.a2dp_offload.cap=...-lhdc`、`persist.vendor.qcom.bluetooth.a2dp_offload_cap=...-lhdcv5`、`persist.vendor.qcom.bluetooth.a2dp_offload_codec_extensibility=false`），规避存在内存缺陷的第三方 V9 二进制。
9. **充电误报“设备温度过高”锁机修复**
   - 定位出 ColorOS `horae` 缺少小米内核 `/proc/shell-temp` 后回退读取充电/PMIC 高温传感器（快充 30 秒飙升至 `61.9°C` → `thermalLevel 18` → `High Temperature mode` 强杀/禁止应用）。
   - 在 `/system_ext/etc/build.prop` 设 `persist.sys.horae.enable=0`，改写 `/system_ext/etc/init/horae.rc` 保持禁用并在 `sys.boot_completed=1` 时显式 `stop horae`（兼容脏升级）；将 `/my_stock/etc/ThermalServiceConfig/sys_thermal_config.xml` 的 `thermal_heat_path` 从无效的 `thermal_zone84`（`-273000`）重定向至 `thermal_zone59`（`battery`）；保留小米原厂底层硬件充电保护（`thermal-chg-only.conf`）。

### B. 已有稳定修复基线（V1.0 ~ V2.0.0）
- **启动与架构**：纯 `super` Virtual A/B 架构（`my_*` 扁平嵌入 `system_a`）、无签名 `vbmeta`（`flags=3`）、SELinux xattr 严校。
- **待机功耗与基础 HAL**：移除崩溃循环的 `dpmserviceapp`（待机功耗降至 `0.36W~0.85W`），补齐 `IPerformance`、`IOplusProject`、`IDisplayPanelFeature`、`IEngineer`、`IMixLut3D`，消除 5s 亮息屏延迟与冷启动闪屏。
- **通信与网络**：删除 `1435_CableWireless` 修复中国移动 5G `NR_SA` 掉 4G，开启 VoLTE/VT/WFC，清理 Ace 6 WLAN 冲突特性并加入 `liboplusNetd.so` 空桩静音 3s 刷屏。
- **双击亮屏**：原生静态 C 桥接 `warsaw_touch_bridge`（`IOplusTouch/default` V2 → 小米 `ITouchFeature` `mode 14`），零 AVC、零 NPE。
- **AOD / 挖孔 / 高刷**：普通 AOD 亮度（同步适配新曲线至 `ro.oplus.display.aod.brightness=3800`）、全景息屏 `feature=217 -> 0x0E`、165Hz mode 8、灵动云挖孔 `599,45:673,119`。
- **100W 闪充与电池**：`power_profile.xml` `8550mAh`，`xmchgshim` 直读 `xm_power` 并监听 `PD->PD_PPS` 发送 `uevent` 刷新 UI。
- **主动散热风扇**：`k90_oplus_misc_fan`（`IOplusMisc/default`）+ `fan_configs_v2.xml` 联动 ColorOS 原生 UI。
- **生物识别与支付**：超声波屏下指纹（`goodix_us2` / `iconlocation=690`）+ `services.jar`/`oplus-services.jar` 双补丁；2D 人脸识别（`odm_a` 删 5 `miface` + `vendor_a` 注入 7 `facehal`）；免 Root 微信 Soter 指纹支付（原签 `SoterService.apk` + `oplus-framework.jar` 仅微信局部身份对齐）。
- **相机与音频**：移植小米原厂 `MiuiCamera`（7 镜头）；扬声器关 `speaker_protection_enabled` 与音量曲线重调；Android 17 V6 `libaudiopolicy.so` 修复录屏内录软重启；`libaudioflingerextimpl.so @ 0x9D1F4` NOP 修复蓝牙 A2DP 游戏 `audioserver` 崩溃。
- **定制与工具**：`MuneotOSAboutOverlay`（60fps 动画）、预装精简、替换为官方 `ViaBrowser`、内置 `MuneotLog` 与 `K90UMonitor`。

---

## 三、刷机说明

> **重要免责声明**：此 Skyward Recovery 仅适配于本系统（Redmi K90 Ultra / `warsaw` MuneotOS），请勿用于其他系统或机型，否则后果自负；刷机有风险，请提前备份好重要资料，尤其是基带（虽然本刷机包不会改动基带分区，仍强烈建议提前备份）。**严禁回锁 Bootloader！** 刷机前请确保电量 > 50%。

### 方式一：电脑 Fastboot 线刷（`Windows-Flash.bat`）
1. 解压发布目录并保持目录结构完整（`Windows-Flash.bat` + `images/` + `bin/`）。
2. 手机进入 Fastboot 模式后双击 `Windows-Flash.bat`：
   - **`Y` 模式（首次刷入 / 跨系统）**：通刷 `OS4.0.8.0` 官方底层 + **双槽 Skyward v5 Recovery**（`recovery_ab`）+ 去校验 `vbmeta` + `super` + 双清 `userdata`/`metadata`（会清空数据，系统纯净无 Root）。
   - **`N` 模式（MuneotOS 内升级）**：仅刷 `super`，保留用户数据、Root（`init_boot_a`）与双槽 Skyward Recovery。

### 方式二：Skyward v5 Recovery 卡刷（无需电脑）
1. **首次刷入 / 跨系统**：刷入 `MuneotOS-warsaw-V2.0.0-FIRST.zip`（同步双槽写入 Skyward v5 到 `recovery_a` 与 `recovery_b`）。
   - **必做清 Data 步骤（卡刷完系统后，先点击左上角返回）**：
     1. 往下翻找到“重启”，点旁边的“系统”，点击“重启到恢复模式”。
     2. 将最下方的滑块滑到最右边，重启后再次进入 Skyward。
     3. 再次进入后，往下翻找到“清除数据”，并选择“恢复出厂设置”。
     4. 选择最下方的“不保留，清空整个 data 分区并更换加密密钥”。
     5. 将最下方的滑块滑到最右边开始清除，完成后直接重启到系统即可。
2. **MuneotOS 内升级**：直接刷入 `MuneotOS-warsaw-V2.0.0-UPDATE.zip` 并重启即可，不清数据。

### 其他提示
- **关于 Scene 与调度**：本系统可以不安装 Scene 直接使用，也可以自行安装 Scene 配合 LOVE_HP 调度使用（已内置 `muneot_sched_tune`、`odm` `nolimits` 温控与完整 `8elite` 配置，检测到独立 `love_hp_8elite` 模块时自动避让）。
- **关于 Root**：本发布包默认无 Root；如有需要可在开机后自行使用 `init_boot` 方案获取 KernelSU / Magisk。
