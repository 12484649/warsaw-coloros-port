<div align="center">

# MuneotOS V2.0.0 · `warsaw-coloros-port`

**Redmi K90 Ultra (`warsaw`) × ColorOS 17 (`PLQ110`) 开源移植工程**

[![Device](https://img.shields.io/badge/Device-Redmi%20K90%20Ultra%20(warsaw)-ff6900?style=flat-square)](#设备参数对比)
[![SoC](https://img.shields.io/badge/SoC-Snapdragon%208%20Elite%20(SM8750)-3b82f6?style=flat-square)](#设备参数对比)
[![Base](https://img.shields.io/badge/Base-ColorOS%2017%20%2F%20Android%2017-22c55e?style=flat-square)](#设备参数对比)
[![Vendor](https://img.shields.io/badge/Vendor-HyperOS%204%20OS4.0.8.0-64748b?style=flat-square)](#核心架构)
[![Status](https://img.shields.io/badge/Status-Daily%20Driver%20(V2.0.0)-10b981?style=flat-square)](#核心适配与修复矩阵)
[![License](https://img.shields.io/badge/License-MIT-black?style=flat-square)](./LICENSE)

*基于纯 `super` Virtual A/B 架构与原生 HAL 桥接层，在保留 Redmi K90 Ultra 原厂底层固件与 `SELinux Enforcing` 的前提下，将 OnePlus Ace 6 ColorOS 17 适配至日常可用水平，并开源全套构建脚本、原生桥接源码、字节码补丁及原创配套工具。*

</div>

---

## 核心架构

- **纯 `super` 系统层替换**：完整保留 `warsaw` 原厂 `boot` / `init_boot` / `vendor_boot` / `dtbo` / `vendor` / `odm` / `modem` 与全部基带/固件分区，绝不混刷捐赠机底层固件。
- **Embedded `my_*` 架构**：将捐赠机 `my_stock` / `my_product` / `my_region` / `my_manifest` 等扩展分区整合进重建的 `super.img`，适配 Xiaomi `fstab` 布局。
- **安全与恢复基线**：`vbmeta flags=3`、`SELinux=Enforcing`、配套 **Skyward v5 双槽 Recovery**（`recovery_a` / `recovery_b`），支持线刷干净 Y 模式与卡刷 `FIRST.zip` / `UPDATE.zip`。
- **可复现开源边界**：本仓库仅开源原创脚本、C/C++/Java/Python/HTML 源码、补丁与技术文档，**不包含**闭源专有二进制（`.jar` / `.so` / `.apk` / 底包镜像）及签名私钥（`.jks`）。

---

## 设备参数对比

| 项目 | 目标机（Redmi K90 Ultra） | 捐赠机（OnePlus Ace 6） |
| :--- | :--- | :--- |
| 代号 / 型号 | `warsaw`（M332BF） | `PLQ110` |
| 处理器 | 骁龙 8 Elite（`SM8750`） | 骁龙 8 Elite（`SM8750`） |
| 底层 / 系统 | HyperOS 4 `OS4.0.8.0.XHPCNXM`（Android 17） | ColorOS `17.0.1.200(CN01)`（Android 17） |
| 屏幕 | 6.83" `1280×2772` · 165Hz | 6.83" `1272×2800` · 165Hz |
| 电池与充电 | 8550mAh · 100W 有线 | 7800mAh · 120W 有线 |

---

## 核心适配与修复矩阵

### 1. 显示与触控
- **触控桥接**：[`native/warsaw_touch_bridge.c`](./native/warsaw_touch_bridge.c) 桥接 `warsaw` 原厂触控能力与 165Hz 刷新率策略。
- **亮度曲线与自动亮度修复**：通过 [`scripts/patch_oplus_services_aod_bypass.py`](./scripts/patch_oplus_services_aod_bypass.py) 修正 `OplusDisplayBrightnessExponentModel.getBacklightFromBrightness(F)F`（`classes.dex @ 0x4e6d42`），避免 `brightness <= AOD_BRIGHTNESS` 时绕过 `col1` 查表；配套 [`configs/displayconfig/`](./configs/displayconfig/) 与 [`app/MuneotOSAodOverlay/`](./app/MuneotOSAodOverlay/)。
- **面板与关于本机**：[`scripts/patch_panel_feature_217.py`](./scripts/patch_panel_feature_217.py)、[`app/MuneotOSAboutOverlay/`](./app/MuneotOSAboutOverlay/) 及 `ro.product.cpuinfo` / `ro.product.oplus.cpuinfo`（解决关于本机显示「高通8核」问题，正确显示 `SM8750`）。

### 2. 生物识别与支付
- **免 Root 微信 Soter 指纹支付**：提供字节码修补/校验工具链 [`scripts/patch_services_fp.py`](./scripts/patch_services_fp.py)、[`scripts/patch_oplus_services_fp.py`](./scripts/patch_oplus_services_fp.py)、[`scripts/verify_services_fp.py`](./scripts/verify_services_fp.py)，以及脱敏开源的通用开发套件 [`tools/WeChat_Fingerprint_DevKit_Sanitized/`](./tools/WeChat_Fingerprint_DevKit_Sanitized/)。
- **Zygisk / 人脸 HAL**：包含 [`native/wechat_soter_zygisk.cpp`](./native/wechat_soter_zygisk.cpp) 与 [`configs/coolapk_fixes/facehal/`](./configs/coolapk_fixes/facehal/) 配置（闭源 `.so` 库已排除）。

### 3. 散热风扇、温控与 SM8750 调度
- **散热风扇控制**：[`native/warsaw_fan_misc_bridge.c`](./native/warsaw_fan_misc_bridge.c)、[`native/dsu_fand.c`](./native/dsu_fand.c)、[`app/DsuFanControl/`](./app/DsuFanControl/) 与 [`configs/coolapk_fixes/fan/`](./configs/coolapk_fixes/fan/)。
- **内置去温控与调度守护**：[`configs/coolapk_fixes/sched/muneot_sched_tune`](./configs/coolapk_fixes/sched/muneot_sched_tune) 及 `8elite/` 参数集（修正 sysfs 换行写入、亮屏循环维持 `cpu6/core_ctl` `88 88` / `62 62` / `16`、`oneshot` 启动保护）。开箱即用，也可配合 Scene `LOVE_HP` 调度使用。
- **充电高温误报锁死应用根治（`horae`）**：在 [`scripts/build_release_rom.sh`](./scripts/build_release_rom.sh) 中禁用 `horae`（`persist.sys.horae.enable=0` + `horae.rc` 禁用并在开机完成后 `stop horae`），并将 `sys_thermal_config.xml` 中无效节点 `thermal_zone84`（`-273000`）重映射至 `thermal_zone59`（`battery`），消除充电时误触发 `thermalLevel 18` 禁用应用问题。

### 4. 通信与快充
- **网络与 5G**：CMCC 5G NR_SA、5G Wi-Fi 日志风暴治理、[`native/oplus_netd_stub.c`](./native/oplus_netd_stub.c) 以及 `dpmserviceapp` 功耗修复。
- **100W 快充动画与电量桥接**：[`native/xmchgshim.c`](./native/xmchgshim.c) 适配原生 100W SuperVOOC 充电状态过渡与电池信息。

### 5. Recovery 与刷机体系
- **Skyward v5 双槽 Recovery 补丁**：[`configs/skyward/skyward_warsaw_os4_coloros17.patch`](./configs/skyward/skyward_warsaw_os4_coloros17.patch) 与路线文档 [`docs/Skyward_warsaw_OS4_适配评估与路线.md`](./docs/Skyward_warsaw_OS4_适配评估与路线.md)。
- **跨系统 `-38` KeyMint 报错根治**：在 [`release_scripts/META-INF/com/google/android/update-binary.first`](./release_scripts/META-INF/com/google/android/update-binary.first) 中清理 `/metadata/vold/metadata_encryption` 与 `/metadata/vold/checkpoint`（保留 `/metadata/skyward`），解决从更新安全补丁 ROM 跨刷后无法双清解密问题。
- **卡刷/线刷脚本**：[`scripts/build_recovery_zips.sh`](./scripts/build_recovery_zips.sh)、[`scripts/package_hybrid_zip.sh`](./scripts/package_hybrid_zip.sh)、[`release_scripts/Windows-Flash.bat`](./release_scripts/Windows-Flash.bat)（保持 Y 模式干净无 Root）、[`release_scripts/9-一键回滚原厂HyperOS.bat`](./release_scripts/9-一键回滚原厂HyperOS.bat) 及 [`release_scripts/tools/sparse2raw.c`](./release_scripts/tools/sparse2raw.c)。

### 6. 原创配套组件
- **NXP 硬件级 NFC 静态 UID 门禁卡模拟器 v1.4**（[`configs/coolapk_fixes/nfc_emu/`](./configs/coolapk_fixes/nfc_emu/)）
  - 通过 `mount --bind` 覆盖只读 `/odm/etc/libnfc-nxp.conf` 内 `NXP_CORE_CONF` tag `33`，支持 4B / 7B 普通 UID 门禁卡热切换免重启（兼容 KernelSU / Magisk / APatch）。
  - 实时监听 `logcat -T 1 -s NxpNciR:I` 解析 `6105`（`RF_INTF_ACTIVATED_NTF`）帧，实现一键贴卡自动扫描 UID（含 baseline 去重防误触发）。
  - 100% 离线 **Apple HIG** 规范 WebUI（浅/深色自适应、Wallet 风格卡面、CoreNFC 倒计时动效），并自带独立桌面 App **`com.muneot.nfcemu`（「门禁卡」）**。
- **MuneotLog**（[`app/MuneotLog/`](./app/MuneotLog/)）：设备端一键日志抓取工具。
- **PC 工具箱**：[`tools/Muneot_ADB_Toolbox.bat`](./tools/Muneot_ADB_Toolbox.bat)、[`tools/K90U_Monitor.ps1`](./tools/K90U_Monitor.ps1)、[`app/K90UMonitor/`](./app/K90UMonitor/)。

---

## 仓库目录结构

```text
warsaw-coloros-port/
├── app/                         # 自研配套应用与 RRO Overlay（MuneotLog、K90UMonitor、DsuFanControl、About/Aod Overlay）
├── configs/
│   ├── coolapk_fixes/
│   │   ├── nfc_emu/             # 原创 NXP NFC 静态 UID 门禁卡模拟器 v1.4（模块 + WebUI + 独立 App 源码）
│   │   ├── sched/               # muneot_sched_tune 守护与 SM8750 (8elite) 调度配置
│   │   ├── audio/ fan/ facehal/ # 音频、散热风扇、人脸 HAL 配置文件
│   ├── displayconfig/ panel/    # 屏幕亮度曲线与面板参数配置
│   ├── skyward/                 # Skyward v5 双槽 Recovery 补丁
│   └── vbmeta/                  # vbmeta 策略配置
├── docs/                        # 构建笔记、修复清单、Skyward 适配路线与增量技术文档
├── native/                      # C/C++ 原生桥接守护（touch、fan、xmchgshim、netd_stub、zygisk）
├── release_scripts/             # 线刷脚本、卡刷 update-binary.{first,update}、回滚脚本与 sparse2raw
├── scripts/                     # ROM 构建、卡刷打包与字节码修补/校验脚本（Python / Shell）
└── tools/                       # PC 侧 ADB 工具箱、监控脚本与微信指纹脱敏 DevKit
```

---

## 快速构建指南

### 1. 构建 NFC 门禁卡模拟器独立桌面 App（WSL）

无需 Gradle / Android Studio，依赖 `javac`、`dx`、`aapt`、`zipalign`、`apksigner`、`keytool` 与 `android-23/android.jar`：

```bash
cd configs/coolapk_fixes/nfc_emu/app
chmod +x build_apk.sh
./build_apk.sh
```

> 若本地不存在签名私钥 `muneot_nfc_release.jks`，脚本会自动生成新密钥并自动同步 `../webroot/index.html` 到 `assets/index.html`。

### 2. 应用 `oplus-services.jar` AOD 亮度旁路补丁

```bash
python3 scripts/patch_oplus_services_aod_bypass.py
```

### 3. 构建发布 ROM 与卡刷包

参见 [`scripts/build_release_rom.sh`](./scripts/build_release_rom.sh)、[`scripts/build_recovery_zips.sh`](./scripts/build_recovery_zips.sh) 与 [`docs/BUILD_NOTES.md`](./docs/BUILD_NOTES.md)。刷机前请务必备份原厂关键分区（尤其是基带与 persist），**切勿回锁 Bootloader**。

---

## 注意事项与免责声明

1. 刷机存在变砖与数据丢失风险，本项目仅供学习与移植交流，请提前完整备份个人数据与基带分区。
2. `Skyward` Recovery 补丁与刷机脚本仅针对 `warsaw`（Redmi K90 Ultra）与对应底包测试，请勿直接套用至其他机型。
3. NFC 门禁卡模拟器仅适用于**未加密的普通 4B/7B UID 门禁卡**（加密扇区/交通卡/金融卡需使用原厂系统钱包）。
4. 本仓库不包含任何第三方专有固件、闭源 APK/JAR/SO 二进制文件与签名私钥。

---

## 上游致谢与参考

- **LineageOS 24.0 / Android 17 `warsaw` 设备树**（by [lrqtech](https://github.com/lrqtech)）：
  - [android_device_xiaomi_warsaw_lineage24](https://github.com/lrqtech/android_device_xiaomi_warsaw_lineage24)
  - [android_vendor_xiaomi_warsaw_lineage24](https://github.com/lrqtech/android_vendor_xiaomi_warsaw_lineage24)
  - [android_kernel_xiaomi_warsaw_lineage24](https://github.com/lrqtech/android_kernel_xiaomi_warsaw_lineage24)
- **Xiaomi 官方开源内核**：[MiCode/Xiaomi_Kernel_OpenSource](https://github.com/MiCode/Xiaomi_Kernel_OpenSource)（分支 `warsaw-w-oss`）
- **捐赠机底包参考**：OnePlus Ace 6（`PLQ110`）ColorOS `17.0.1.200(CN01)`

## License

本仓库中的原创代码、脚本、补丁与文档基于 [MIT License](./LICENSE) 开源。
