# MuneotOS V2.0.0 增量更新与技术方案整理（2026-12-19 ~ 2026-12-22）

本文档承接上一份交接包 `MuneotOS_V2.0.0_修复方案整理包.zip`（2026-12-19 13:36），汇总此后全部新增修复、脚本改动、技术根因、原创模块源码与发布校验信息，供协作开发者直接对齐与复用。

---

## 一、增量改动总览

### 1. 亮度滑块曲线 & 自动亮度修复 + AOD Bypass
- **问题现象**：最低亮度段变化过于陡峭、滑块手感不线性；自动亮度偏低。
- **关键改动**：
  - `scripts/patch_oplus_services_aod_bypass.py`：定位 `configs/coolapk_fixes/ltw/oplus-services.jar` 内 `classes.dex @ 0x4e6d3c`（`OplusDisplayBrightnessExponentModel.getBacklightFromBrightness(F)F`），将 `0x4e6d42` 处 `sget v0, OplusBrightnessConstants.AOD_BRIGHTNESS`（`60 00 c7 6c`）替换为 `const/4 v0, 0; nop`（`12 00 00 00`），避免 `brightness <= AOD_BRIGHTNESS` 时绕过 `col1` 查表直接线性透传；脚本会自动重算并校验 DEX `SHA-1` 与 `Adler-32`。
  - `scripts/build_release_rom.sh`：同步包含亮度映射曲线与自动亮度参数修正。
- **说明**：本包不含预编译大体积 `oplus-services.jar`（~30.8 MB）与 `oplus-framework.jar`（~12.6 MB），请对对应底包执行上述补丁脚本复现。

### 2. Skyward v5 双槽 Recovery + 跨系统 `-38` KeyMint 根治
- **关键文件**：
  - `configs/skyward/skyward_warsaw_os4_coloros17.patch`
  - `docs/Skyward_warsaw_OS4_适配评估与路线.md`
  - `scripts/build_recovery_zips.sh`
  - `release_scripts/Windows-Flash.bat`
  - `release_scripts/META-INF/com/google/android/update-binary.first`（及 `update-binary`）
  - `release_scripts/META-INF/com/google/android/update-binary.update`
- **双槽 Recovery**：`Skyward_warsaw_OS4.0.8.0_v5_双槽发布包.zip` 及 `FIRST.zip` 卡刷包支持 `recovery_a` / `recovery_b` 双槽刷入。
- **跨 ROM `-38` KeyMint 根治（`FIRST.zip`）**：
  - 根因：实机验证 Skyward v5 已自带动态 `prepdecrypt`（`ro.build.version.release=17`、`ro.build.version.security_patch=2026-11-01`、`ro.vendor.build.security_patch=2026-11-01`），但从更新安全补丁 ROM（如追梦官改 `2026-12+`）跨刷过来时，`/metadata/vold/metadata_encryption/key` 仍残留旧密钥导致 KeyMint 拒绝续签报 `-38`、`Couldn't open the data partition`。
  - 修复：在 `update-binary.first` 第 8 步清理 `/metadata/vold/metadata_encryption` 与 `/metadata/vold/checkpoint`，同时保留 `/metadata/skyward` 配置目录。`UPDATE.zip` 不清 metadata，保持无损升级。

### 3. 内置去温控与 SM8750 调度守护（`muneot_sched_tune`）
- **关键文件**：
  - `configs/coolapk_fixes/sched/muneot_sched_tune`
  - `configs/coolapk_fixes/sched/8elite/*`（含 `powercfg.sh`、`up.sh`、`rish.sh`、`profile.json`、`categories.json`、`threads.json`、`REFRESH_RATE.CONF`、`features/*.conf` 等）
- **核心修正**：
  - 修复写入 sysfs 节点时 `printf '%s'` 缺少换行的问题，统一改为 `printf '%s\n'`。
  - 在亮屏循环中持续强制写入 `cpu6/core_ctl` 参数（`88 88` / `62 62` / `16`），实机验收 `running` 状态与 `WALT_UP0=3000` / `WALT_UP6=6000` 均生效。
  - 在 `muneot_sched_tune.rc` 增加 `oneshot` 防止重复异常拉起。
- **使用说明**：系统开箱可用（无需强制安装 Scene），也可配合 Scene 的 `LOVE_HP` 调度方案使用。

### 4. 充电高温误报锁死应用根治（`horae`）
- **日志分析结论**（群友实机日志 `MuneotLog_rec_20261222_204314.txt`，无 ANR / 无 Java Crash）：
  - `horae` 读取 `/proc/shell-temp` 失败后回退至高温充电/PMIC 传感器（`61.9°C`），误触发 `thermalLevel 18` → `ThermalHandler: High Temperature mode!`，导致系统禁用全部应用。
- **ROM 永久合入点**（`scripts/build_release_rom.sh`）：
  1. `/system_ext/etc/build.prop` 写入 `persist.sys.horae.enable=0`。
  2. 禁用 `/system_ext/etc/init/horae.rc` 并在 `sys.boot_completed=1` 时执行 `stop horae`。
  3. 修正 `sys_thermal_config.xml` 中无效节点：`thermal_zone84`（`mmw_ific0 = -273000`）→ `thermal_zone59`（`battery`）。
  - 构建后已通过 `SECILC_COMPILE_PASS_ZERO_ERRORS` 与 `HORAE_FIX_PART_CHECKS_OK`。
- **存量用户热修复模块**：本包 `prebuilt_modules/Muneot_HoraeHotfix_KSU.zip`（`1,634` B，免重刷 ROM）。

### 5. 关于本机处理器显示（`SM8750`）与 Via 浏览器预置修复
- **处理器显示错误（仍显示「高通8核」）**：
  - 反汇编 `Settings.apk/classes2.dex` 确认 `OplusDeviceInfoUtils.getCpuName()` 依次读取 `ro.product.cpuinfo` → `ro.product.oplus.cpuinfo` → `/proc/cpuinfo` 的 `Hardware:`（**不读** `ro.soc.model`）。
  - 在 `scripts/build_release_rom.sh` 内同步向 `my_manifest/build.prop`、`my_product/build.prop`、`vendor/build.prop`（`0600 0:0 u:object_r:vendor_file:s0`）写入 `ro.product.cpuinfo=SM8750`、`ro.product.oplus.cpuinfo=SM8750`、`ro.soc.model=SM8750`，实机验收通过。
- **Via 浏览器一直未能预置成功**：
  - 根因：`ViaBrowser.apk` 尾部在 ZIP EOCD 之后多出 **7,614 字节脏数据**（`2,736,893` B → 裁剪后 `2,729,279` B），导致 `ApkAssets.nativeLoadFd` / `apksigner` 校验失败。
  - 修复：截断至 EOCD+22（通过 `apksigner` v1+v2=true 与 `aapt` 校验 `mark.via 7.6.1`，SHA-256 `48487c490421d8b7eca8b94313abddbc0e918e8dbf6407e8d643797db3ecb962`），并将预置目录挪至 `/system/app/ViaBrowser/ViaBrowser.apk`（`0644 0:0 u:object_r:system_file:s0`），实机验收 `pm path mark.via == package:/system/app/ViaBrowser/ViaBrowser.apk`。
- **说明**：本包不含预编译 `ViaBrowser.apk`（~2.7 MB），可通过 `build_release_rom.sh` 中对应逻辑复用。

### 6. 原创 NXP NFC 静态 UID 门禁卡模拟器 v1.4（一体化分发版 + 独立桌面 App 源码）
- **背景**：ColorOS 系统钱包（`com.heytap.tas`）受限于 OEM TSM 密钥绑定与缺失的 `NfcSetConfig` vendor API，无法直接向小米 eSE 写入门禁卡；因此基于 NXP HAL 原生配置实现完全原创、开源可控的静态 UID 门禁卡模拟器（支持未加密 4B/7B 普通 UID 门禁卡）。
- **源码目录**：`configs/coolapk_fixes/nfc_emu/`
  - `muneot_nfc.sh`：纯 POSIX sh（无 awk/python 依赖）。
    - **静态 UID 写入**：备份 `/odm/etc/libnfc-nxp.conf` 至 `/data/adb/muneot_nfc/libnfc-nxp.conf.orig`，按 `4B`（`20, 02, 37, 11,` + `33, 04, ...`）/ `7B`（`20, 02, 3A, 11,` + `33, 07, ...`）修改 `NXP_CORE_CONF` 后通过 `mount --bind` 挂载覆盖只读 `/odm` EROFS，并重启 `vendor.nfc_hal_service` / `com.android.nfc` 实现热切换免重启。
    - **贴卡扫描 UID（`scan [sec]` / `parse_nci_uid`）**：后台监听 `logcat -T 1 -s NxpNciR:I`（比对 baseline 过滤点击前旧帧，命中立即 kill 监听并清理临时文件），解析 `6105`（`RF_INTF_ACTIVATED_NTF`）帧，筛选字节 6 为 `00`（NFC-A Passive Poll），按字节 12（`04`/`07`）提取 4B/7B UID。实机已用真实帧 `61051801010200FF010D4400071D61456EB9000001000000000000` → `1D61456EB90000` 及 4B 测试帧双向验证。
  - `webroot/index.html`：100% 离线零外链 WebUI，遵循 **Apple HIG** 规范（iOS 浅/深色系统色板、`env(safe-area-inset-*)`、`44×44pt` 最小触控热区、`0/4/8/12/16/20/24/32` 刻度），包含 Wallet 风格卡面主视觉、Inset Grouped 列表、底部 Sheet、CoreNFC 风格「准备扫描」12 秒倒计时动效。已修复 `.view-hidden { display: none !important; }` 层叠顺序及软键盘 `max-height: 85vh; overflow-y: auto;` 问题。
  - `customize.sh` / `post-fs-data.sh` / `uninstall.sh` / `module.prop`：支持 KernelSU / Magisk / APatch，内置 `/odm/etc/libnfc-nxp.conf` 存在性检查与 `system/app/MuneotNfcEmu` 递归赋权（`0755`/`0644`），卸载自动卸载挂载并清理 `/data/adb/muneot_nfc`。
  - `app/`（独立桌面 App `com.muneot.nfcemu`，桌面名「门禁卡」）：
    - `AndroidManifest.xml`（`targetSdkVersion="34"`、`adjustResize`、返回键优先收起抽屉）
    - `src/com/muneot/nfcemu/MainActivity.java`（Java 7 兼容 `dx 1.16`，内嵌同一份 `index.html`，状态栏/导航栏同步 `#F2F2F7`/`#000000`，`@JavascriptInterface` 暴露 `window.ksu.exec` 双线程并发读 stdout/stderr 调 `su -c`）
    - `res/mipmap-{hdpi,xhdpi,xxhdpi}/ic_launcher.png`（深灰卡面 + 白色 NFC 波纹图标）
    - `build_apk.sh`（WSL 一键构建：`javac -source 7 -target 7` + `dx 1.16` + `aapt` + `zipalign` + `apksigner`）
    - **安全说明**：本包**已排除**签名私钥 `muneot_nfc_release.jks` 及中间产物 `app/build/`、`app/assets/`；本地运行 `build_apk.sh` 时若无 keystore 会自动生成新密钥（`assets/index.html` 也会从 `../webroot/index.html` 自动同步）。
- **成品包**（位于 `prebuilt_modules/`）：
  - `Muneot_NfcCardEmu_v1.4_分发版.zip`（一体化模块包，含桌面 App + WebUI）
  - `Muneot_NfcCardEmu_App.apk`（独立桌面 APK，v1/v2/v3 验签通过）

---

## 二、已发布包与模块 SHA-256 校验清单

| 文件名 | 大小 (Bytes) | SHA-256 |
|---|---:|---|
| `MuneotOS-warsaw-V2.0.0-FIRST.zip` | 9,220,668,669 | `9529395267c0fb0bb00b1f4f96ffaab28a6581c1b4b3ddcc6f1a40ae9ae62952` |
| `MuneotOS-warsaw-V2.0.0-UPDATE.zip` | 8,428,836,426 | `9839cc86812957eddc8331e97520a3de7dbba01e834d91b7488795fa74fec7c7` |
| `MuneotOS-warsaw-V2.0.0-线刷包.zip` | 8,875,569,486 | `7c0f7ba21fb2640a5b94c92bcd59ddfb612c0a66820744cdd1decfe8abfdb388` |
| `Skyward_warsaw_OS4.0.8.0_v5_双槽发布包.zip` | 93,326,625 | `6d5860df37fb8e75d2cd39aac76cadae528829f711efe58bb2e24710d3dd71b1` |
| `Muneot_HoraeHotfix_KSU.zip` | 1,634 | `2d3e5db110bfca1baff6bf792bd517653cd9acf1bade46da6e4b4b4cb360c512` |
| `Muneot_NfcCardEmu_v1.4_分发版.zip` | 54,164 | `6bcd72194bdcfa5dda3e52370c0a0b869435f4b8f9534177b9b50ae3122166c8` |
| `Muneot_NfcCardEmu_App.apk` | 45,765 | `e4b99888e82173827993028de35ec35539c850983fede52477e80a166c8092ab` |

---

## 三、后续待办与备注

1. **轻微 SELinux AVC（不影响功能）**：群友日志中观察到 `muneot_sched_tune` 触发约 512 次 `capability { dac_override }` denied，下版 ROM 可补 1 行 CIL 规则消除日志噪音。
2. **NFC 模拟器实机复测**：`Muneot_NfcCardEmu_v1.4_分发版.zip` 已通过脚本语法检查、ZIP 完整性与内置 APK 验签，独立 APK 已在 `1d23204a` 安装通过，但尚未在 Magisk/APatch 环境实测模块挂载流程。
3. **`post-abl-fastboot` 调研备注**：已拉取至本地 `E:\museeee\post-abl-fastboot` 分析，支持小米 HyperOS 4 SM8750（`haotian`/`dada`），与 `warsaw` `OS4.0.8.0` `init_boot.img` 内 `InjectMiProductMountEntries`（`0x1530a8`）结构匹配，暂未合入 ROM。
4. **未包含的大文件与私钥**：刻意排除 `oplus-services.jar`、`oplus-framework.jar`、`ViaBrowser.apk`、`app/build/`、`app/assets/` 以及私钥 `muneot_nfc_release.jks`。
