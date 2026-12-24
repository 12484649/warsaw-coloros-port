<div align="center">

# MuneotOS V2.0.0 · 红米 K90 Ultra ColorOS 17 移植工程

**语言 / Language**：[English](./README.md) | **简体中文**

**Redmi K90 Ultra（`warsaw`，SM8750 / 骁龙 8 至尊版）移植一加 Ace 6（`PLQ110`）ColorOS 17.0.1.200（Android 17 / SDK 37），底包基于 HyperOS 4 `OS4.0.8.0.XHPCNXM` 原厂 `vendor` / `odm` / 内核 `6.6.118`。**

[![适配机型](https://img.shields.io/badge/%E9%80%82%E9%85%8D%E6%9C%BA%E5%9E%8B-%E7%BA%A2%E7%B1%B3%20K90%20Ultra%20(warsaw)-ff6900?style=flat-square)](#设备参数对比)
[![处理器](https://img.shields.io/badge/%E5%A4%84%E7%90%86%E5%99%A8-%E9%AA%81%E9%BE%99%208%20Elite%20(SM8750)-3b82f6?style=flat-square)](#设备参数对比)
[![移植底包](https://img.shields.io/badge/%E7%A7%BB%E6%A4%8D%E5%BA%95%E5%8C%85-ColorOS%2017%20%2F%20Android%2017-22c55e?style=flat-square)](#核心架构)
[![Release](https://img.shields.io/badge/Release-v2.0.0-10b981?style=flat-square)](./CHANGELOG.md)
[![开源协议](https://img.shields.io/badge/%E5%BC%80%E6%BA%90%E5%8D%8F%E8%AE%AE-MIT-black?style=flat-square)](./LICENSE)

*采用纯 `super` 虚拟 A/B 架构与原生硬件抽象层桥接方案，保留红米 K90 Ultra 原厂底层固件（43 项官方底层对齐）、`SELinux Enforcing` 与 `Widevine L1`，对外发布包默认纯净无 Root，集成自制 **Skyward Recovery v5** 双槽恢复模式。*

</div>

---

## 刷机前必读

> 刷机前请务必逐条确认以下安全要求：

- **严禁回锁 Bootloader**：在移植系统上回锁 BL 会导致设备变砖。
- **提前备份分区与资料**：刷前请备份个人数据，并务必备份关键分区 **`modemst1` / `modemst2` / `fsg` / `fsc` / `persist`**。
- **线刷（`Windows-Flash.bat`）口径**：
  - **`Y` 模式**：通刷底层 + **双清**（清空用户数据，适合首次线刷）。
  - **`N` 模式**：**仅刷 `super` 保数据**（适合同底包升级）。
- **卡刷（Skyward Recovery v5）口径**：
  - **`FIRST.zip`**（首刷包）：刷完后**必须重启回 Recovery 再执行 `Format Data`**。
  - **`UPDATE.zip`**（升级包）：直接卡刷，**不清数据**。
- **刷机包分发说明**：GitHub 仓库仅托管源码、脚本、补丁与文档，不上传 ROM 大包；版本变更摘要见 [`CHANGELOG.md`](./CHANGELOG.md)。

---

## 核心架构

- **纯 `super` 系统层替换**：完整保留 `warsaw` 原厂 `boot`、`init_boot`、`vendor_boot`、`dtbo`、`vendor`、`odm`、`modem` 及内核 `6.6.118` 等全部底层固件分区，绝不混刷捐赠机底层固件。
- **内嵌 `my_*` 分区架构**：针对小米分区表没有 `my_*` 挂载点的问题，将捐赠机的 `my_stock`、`my_product`、`my_region`、`my_manifest` 等扩展分区直接整合进重建的 `super.img`。
- **安全与恢复基线**：保持 `vbmeta flags=3`、`SELinux` 强制模式（`Enforcing`）与 `Widevine L1`，对外发布包默认纯净无 Root；配套 **Skyward v5 双槽恢复模式**（`recovery_a` / `recovery_b`），支持线刷与卡刷首刷包（`FIRST.zip`）/ 升级包（`UPDATE.zip`）。
- **开源内容边界**：本仓库定位为开源原创脚本、C / C++ / Java / Python / HTML 源码、补丁与技术文档；刷机包及签名私钥（`.jks`）均不在仓库中发布。

---

## 设备参数对比

| 项目 | 目标机（红米 K90 Ultra） | 捐赠机（一加 Ace 6） |
| :--- | :--- | :--- |
| 代号 / 型号 | `warsaw`（M332BF） | `PLQ110` |
| 处理器 | 骁龙 8 Elite（`SM8750`） | 骁龙 8 Elite（`SM8750`） |
| 底层 / 系统 | HyperOS 4 `OS4.0.8.0.XHPCNXM`（Android 17） | ColorOS `17.0.1.200(CN01)`（Android 17 / SDK 37） |
| 屏幕 | 6.83 英寸 `1280×2772` · 165Hz | 6.83 英寸 `1272×2800` · 165Hz |
| 电池与充电 | 8550mAh · 100W 有线快充 | 7800mAh · 120W 有线快充 |

---

## 核心适配与修复清单（V2.0.0 共 32 项）

### 1. 显示与触控
- **触控桥接**：通过 [`native/warsaw_touch_bridge.c`](./native/warsaw_touch_bridge.c) 桥接 `warsaw` 原厂触控能力与 165Hz 刷新率策略。
- **亮度曲线与自动亮度修复**：通过 [`scripts/patch_oplus_services_aod_bypass.py`](./scripts/patch_oplus_services_aod_bypass.py) 修补 `OplusDisplayBrightnessExponentModel.getBacklightFromBrightness(F)F`（`classes.dex @ 0x4e6d42`），避免亮度低于或等于息屏显示阈值（`AOD_BRIGHTNESS`）时绕过查表直接线性透传；配套 [`configs/displayconfig/`](./configs/displayconfig/) 与 [`app/MuneotOSAodOverlay/`](./app/MuneotOSAodOverlay/)。
- **面板、唤醒与关于本机**：提供 [`scripts/patch_panel_feature_217.py`](./scripts/patch_panel_feature_217.py) 与 [`app/MuneotOSAboutOverlay/`](./app/MuneotOSAboutOverlay/)；修复双击/抬手亮屏，补全 `ro.product.cpuinfo` 与 `ro.product.oplus.cpuinfo` 属性，修复关于本机页面处理器显示为「高通8核」的问题，正确显示 `SM8750`。

### 2. 生物识别与支付
- **免 Root 微信指纹支付（Soter）**：提供字节码修补与校验工具链 [`scripts/patch_services_fp.py`](./scripts/patch_services_fp.py)、[`scripts/patch_oplus_services_fp.py`](./scripts/patch_oplus_services_fp.py)、[`scripts/verify_services_fp.py`](./scripts/verify_services_fp.py)，以及脱敏后的通用开发套件 [`tools/WeChat_Fingerprint_DevKit_Sanitized/`](./tools/WeChat_Fingerprint_DevKit_Sanitized/)。
- **Zygisk 与 2D 人脸解锁适配**：包含 [`native/wechat_soter_zygisk.cpp`](./native/wechat_soter_zygisk.cpp) 与 [`configs/coolapk_fixes/facehal/`](./configs/coolapk_fixes/facehal/) 配置；内置 `ViaBrowser` 原生替换原厂浏览器。

### 3. 散热风扇、温控与调度
- **主动散热风扇控制**：包含 [`native/warsaw_fan_misc_bridge.c`](./native/warsaw_fan_misc_bridge.c)、[`native/dsu_fand.c`](./native/dsu_fand.c)、[`app/DsuFanControl/`](./app/DsuFanControl/) 与 [`configs/coolapk_fixes/fan/`](./configs/coolapk_fixes/fan/)。
- **内置去温控与骁龙 8 Elite 调度守护**：[`configs/coolapk_fixes/sched/muneot_sched_tune`](./configs/coolapk_fixes/sched/muneot_sched_tune) 及 `8elite/` 参数集（修复写入节点缺少换行的问题、亮屏循环维持 `cpu6/core_ctl` 参数 `88 88` / `62 62` / `16`、添加 `oneshot` 防止重复拉起）。可不安装 Scene 直接使用，也可自行安装 Scene 配合 `LOVE_HP` 调度使用。
- **充电高温误报锁死应用根治（`horae`）**：在 [`scripts/build_release_rom.sh`](./scripts/build_release_rom.sh) 中关闭 `horae`（写入 `persist.sys.horae.enable=0`、禁用 `horae.rc` 并在开机完成后执行 `stop horae`），同时将 `sys_thermal_config.xml` 中无效温区 `thermal_zone84`（`-273000`）重映射至 `thermal_zone59`（电池温区），彻底消除充电时误触发高温保护（`thermalLevel 18`）导致全部应用不可用的问题。

### 4. 通信与快充
- **网络与 5G**：适配中国移动 5G NR_SA、治理 5G Wi-Fi 日志刷屏、提供 [`native/oplus_netd_stub.c`](./native/oplus_netd_stub.c) 并修复 `dpmserviceapp` 异常耗电。
- **100W 快充过渡与电量桥接**：[`native/xmchgshim.c`](./native/xmchgshim.c) 适配原生 100W SuperVOOC 充电状态过渡与电量显示。

### 5. 恢复模式与刷机体系
- **Skyward v5 双槽恢复模式补丁**：提供 [`configs/skyward/skyward_warsaw_os4_coloros17.patch`](./configs/skyward/skyward_warsaw_os4_coloros17.patch) 与适配路线文档 [`docs/Skyward_warsaw_OS4_适配评估与路线.md`](./docs/Skyward_warsaw_OS4_适配评估与路线.md)。
- **跨安全补丁刷机 `-38` 报错根治**：在 [`release_scripts/META-INF/com/google/android/update-binary.first`](./release_scripts/META-INF/com/google/android/update-binary.first) 中清理 `/metadata/vold/metadata_encryption` 与 `/metadata/vold/checkpoint`（同时保留 `/metadata/skyward`），解决从更高安全补丁系统跨刷后无法双清、解密失败的问题。
- **刷机与回滚脚本**：包含 [`scripts/build_recovery_zips.sh`](./scripts/build_recovery_zips.sh)、[`scripts/package_hybrid_zip.sh`](./scripts/package_hybrid_zip.sh)、[`release_scripts/Windows-Flash.bat`](./release_scripts/Windows-Flash.bat)（线刷默认保持干净无 Root）、[`release_scripts/9-一键回滚原厂HyperOS.bat`](./release_scripts/9-一键回滚原厂HyperOS.bat) 及 [`release_scripts/tools/sparse2raw.c`](./release_scripts/tools/sparse2raw.c)。

### 6. 原创配套组件
- **NXP 硬件级 NFC 静态 UID 门禁卡模拟器 v1.4**（[`configs/coolapk_fixes/nfc_emu/`](./configs/coolapk_fixes/nfc_emu/)）
  - 通过绑定挂载（`mount --bind`）覆盖只读 `/odm/etc/libnfc-nxp.conf` 中的 `NXP_CORE_CONF` 字段，支持 4 字节 / 7 字节普通 UID 门禁卡热切换免重启，兼容 KernelSU、Magisk 与 APatch。
  - 实时监听 `logcat -T 1 -s NxpNciR:I` 并解析 `6105`（`RF_INTF_ACTIVATED_NTF`）数据帧，实现一键贴卡自动识别 UID（含旧帧去重，避免误读）。
  - 内置 100% 离线 **Apple HIG** 规范网页界面（自动适配浅色/深色主题、钱包风格卡面、贴卡扫描倒计时动效），并自带独立桌面应用 **`com.muneot.nfcemu`（「门禁卡」）**，无需每次打开 Root 管理器即可使用。
- **日志抓取工具**：[`app/MuneotLog/`](./app/MuneotLog/)，用于设备端一键采集系统与故障日志。
- **电脑端工具箱**：[`tools/Muneot_ADB_Toolbox.bat`](./tools/Muneot_ADB_Toolbox.bat)、[`tools/K90U_Monitor.ps1`](./tools/K90U_Monitor.ps1) 与 [`app/K90UMonitor/`](./app/K90UMonitor/)。

---

## 仓库目录结构

```text
warsaw-coloros-port/
├── app/                         # 自研配套应用与资源覆盖包（日志抓取、监控、风扇控制、关于本机与息屏覆盖）
├── configs/
│   ├── coolapk_fixes/
│   │   ├── nfc_emu/             # 原创 NXP NFC 静态 UID 门禁卡模拟器 v1.4（模块脚本、网页界面与独立应用源码）
│   │   ├── sched/               # muneot_sched_tune 守护与骁龙 8 Elite (8elite) 调度配置
│   │   ├── audio/ fan/ facehal/ # 音频、散热风扇与人脸解锁配置文件
│   ├── displayconfig/ panel/    # 屏幕亮度曲线与面板参数配置
│   ├── skyward/                 # Skyward v5 双槽恢复模式补丁
│   └── vbmeta/                  # vbmeta 策略配置
├── docs/                        # 构建笔记、修复清单、Skyward 适配路线与增量更新技术文档
├── native/                      # C / C++ 原生桥接源码（触控、风扇、充电、网络桩与 Zygisk）
├── release_scripts/             # 线刷脚本、卡刷更新脚本（update-binary.{first,update}）、回滚脚本与 sparse2raw
├── scripts/                     # 系统构建、卡刷包打包及字节码修补/校验脚本（Python / Shell）
└── tools/                       # 电脑端 ADB 工具箱、监控脚本与微信指纹脱敏开发套件
```

---

## 快速构建说明

开发环境：Windows PowerShell 5.1 + WSL（`mkfs.erofs`、`zstd`、`secilc`、`python3`）。

### 1. 构建 NFC 门禁卡模拟器独立桌面应用（WSL）

无需 Gradle 或 Android Studio，仅需 `javac`、`dx`、`aapt`、`zipalign`、`apksigner`、`keytool` 以及 `android-23/android.jar`：

```bash
cd configs/coolapk_fixes/nfc_emu/app
chmod +x build_apk.sh
./build_apk.sh
```

> 若本地不存在签名私钥 `muneot_nfc_release.jks`，脚本会自动生成新密钥，并将 `../webroot/index.html` 自动同步至 `assets/index.html`。

### 2. 应用 `oplus-services.jar` 息屏亮度旁路补丁

```bash
python3 scripts/patch_oplus_services_aod_bypass.py
```

### 3. 构建发布系统包与卡刷包

请参考 [`scripts/build_release_rom.sh`](./scripts/build_release_rom.sh)、[`scripts/build_recovery_zips.sh`](./scripts/build_recovery_zips.sh) 与 [`docs/BUILD_NOTES.md`](./docs/BUILD_NOTES.md)。刷机前请务必提前备份原厂关键分区（尤其是基带与 `persist`），**切勿回锁 Bootloader**。

---

## 反馈与问题提交

请通过 [GitHub Issues](https://github.com/12484649/warsaw-coloros-port/issues) 提交 bug 反馈或建议（详见 [`CONTRIBUTING.md`](./CONTRIBUTING.md) 与 [Bug 报告模板](./.github/ISSUE_TEMPLATE/bug_report.md)）。

提交 bug 时请附上：
1. **底包版本**（例如 HyperOS 4 `OS4.0.8.0.XHPCNXM`）
2. **刷机方式**（线刷 `Y`/`N` 或卡刷 `FIRST`/`UPDATE`）
3. **复现步骤**（期望结果与实际结果）
4. **相关日志**（`logcat` / `dmesg` / `MuneotLog`，上传前请去除个人隐私信息）

---

## 注意事项与免责声明

1. 刷机存在变砖与数据丢失风险，本项目仅供学习研究与移植交流，操作前请务必完整备份重要资料与基带分区。
2. Skyward 恢复模式补丁及刷机脚本仅适用于红米 K90 Ultra（`warsaw`）与对应底包，请勿套用至其他机型。
3. NFC 门禁卡模拟器仅适用于**未加密的普通 4 字节 / 7 字节 UID 门禁卡**（加密扇区、交通卡、金融卡等请使用原厂系统钱包）。
4. 刷机包及签名私钥不在本仓库发布。

---

## 致谢与上游参考

- **技术支持（酷安）**：`@SakiA梦`、`@gxyyy`
- **LineageOS 24.0 / Android 17 `warsaw` 设备树**（作者：[lrqtech](https://github.com/lrqtech)）：
  - [android_device_xiaomi_warsaw_lineage24](https://github.com/lrqtech/android_device_xiaomi_warsaw_lineage24)
  - [android_vendor_xiaomi_warsaw_lineage24](https://github.com/lrqtech/android_vendor_xiaomi_warsaw_lineage24)
  - [android_kernel_xiaomi_warsaw_lineage24](https://github.com/lrqtech/android_kernel_xiaomi_warsaw_lineage24)
- **小米官方开源内核**：[MiCode/Xiaomi_Kernel_OpenSource](https://github.com/MiCode/Xiaomi_Kernel_OpenSource)（分支 `warsaw-w-oss`）
- **捐赠机底包参考**：一加 Ace 6（`PLQ110`）ColorOS `17.0.1.200(CN01)`

---

## 开源协议

本仓库中的原创代码、脚本、补丁与文档均基于 [MIT 协议](./LICENSE) 开源。
