# MuneotOS (Redmi K90 Ultra / warsaw ColorOS 17 Port) — V1.6.4 交接文档

> **生成时间**：2026-12-15  
> **目标受众**：DeepSeek / 后续协作 Agent  
> **工作仓库**：`E:\museeee\warsaw-coloros-port`（`main` 最新已提交 commit：`470ca76`）  
> **测试真机**：Redmi K90 Ultra（代号 `warsaw`，SM8750，ADB/Fastboot 序列号 `1d23204a`，当前槽位 `_a`，`SELinux=Enforcing`）

---

## 1. 硬边界与协作规范（必须遵守）

1. **目录边界**：仅在 `E:\museeee\warsaw-coloros-port`（及受命时同步 `E:\museeee\Warsaw_ColorOS17_V1_Flash`、输出 `D:\MuneotOS_*.zip`）内操作；**严禁**在 `E:\museeee` 根目录执行 `git init` / `git push`。
2. **高危操作确认**：刷写分区、重启手机（`adb reboot`）、清数据（`Y` 刷机）前**必须先征求用户明确允许**；**绝对禁止回锁 Bootloader**。
3. **开发闭环规范**：新功能/修复优先通过 KernelSU / Zygisk 模块在真机快速验证 → 验证通过后固化到 `scripts/build_release_rom.sh` → 在**无 Root、无模块、`SELinux=Enforcing`** 状态下复测通过。
4. **打包规范**：正式版输出线卡一体包（Hybrid Fastboot + Recovery ZIP，`7z -mx=0`，排除 `backup_stock` 和未压缩 `super.img`）。
5. **输出风格**：每次进度汇报控制在 **10 行以内**，固定结构：`改了什么 / 构建结果 / 关键报错 / 下一步 / 需你实测什么`，避免大段贴日志或重复背景。

---

## 2. 已完成基线：MuneotOS V1.6.3（已提交 `470ca76`）

V1.6.3 已在免 Root 环境下完成并经用户清数据（`Y`）刷机实测确认修复：
1. **中国移动 5G `NR_SA` 稳定驻网**；
2. **5G Wi-Fi 稳定且 0 日志刷屏**（`liboplusNetd.so` stub + connectivity XML 清理）；
3. **原生 100W SuperVOOC 超级闪充状态切换（`PD 18W -> PD_PPS 100W`）**：在 `native/xmchgshim.c` 中固化了 detached bionic `pthread` 监听线程（写入 `/sys/class/power_supply/battery/uevent` 触发 `OplusBatteryService` 刷新 SystemUI），配套 `muneot_fastchg_uevent.rc` 与 10 条 SELinux CIL 规则；
4. **当前真机状态**：V1.6.3 刷机验收完毕后，已将 KernelSU 3.3.2（`configs/ksu_modules/init_boot_ksu_patched.img`）刷回 `init_boot_a` 并安装管理器，方便日用及 V1.6.4 的 Root 优先原型验证。
   - **重要环境事实**：当前 KernelSU 3.3.2 **未安装 metamodule**（无 `meta-overlayfs`，普通模块的 `system/` 目录不会被挂载），但 **`Zygisk Next 1.5.3` (`zygisksu`) 正常运行**。

---

## 3. 当前任务：MuneotOS V1.6.4 免 Root 微信 Soter 指纹支付

### 3.1 硬件与原厂 Soter/MITEE 链路诊断结论（已完成）
通过 `tools/WeChat_Fingerprint_DevKit_Sanitized/diagnose_soter_readonly.sh` 实机只读诊断确认：
- **SELinux**：`Enforcing`
- **高通/小米底层 TEE 链路全部原厂完好**：
  - AIDL Soter HAL：`vendor.qti.hardware.soter-service` 运行中，暴露 `vendor.qti.hardware.soter.ISoter/default`（SM8750 走 AIDL `ISoter`，非旧 HIDL `soterd`）
  - FIDO / MITEE：`vendor.xiaomi.hardware.mfidoca.IFidoService/default`、`[mitee_msgq_recv_task]`、`[mitee_worker/0]`、`miteelog` 均正常
- **唯一阻塞点**：
  1. 供体 OnePlus ROM 自带的 `/system_ext/app/SoterService/SoterService.apk`（Oplus 签名）无法对接小米 K90 Ultra 底层 Soter/MITEE；
  2. 全局伪装为 OnePlus Ace 6，微信 `com.tencent.mm` 读取到的 `android.os.Build` 机型信息与原厂 Soter 密钥/服务端白名单不匹配。

### 3.2 已准备就绪的官方原厂资产与补丁产物

| 仓库相对路径 | 大小 | 说明与校验结果 |
| --- | ---: | --- |
| `configs/coolapk_fixes/soter/SoterService.apk` | 45,582 B | 从 `/root/build/release_base/stock_parts/product_a.img` 提取的 K90 Ultra **官方未改签**小米 `SoterService.apk`；SHA-256：`19caa401418668c964ec0108aeceff9174bbda206a9b8897680a355ee57a9748`；Xiaomi MIUI v3 证书指纹：`C9009D01EBF9F5D0302BC71B2FE9AA9A47A432BBA17308A3111B75D7B2149025` |
| `configs/coolapk_fixes/soter/warsaw_device_profile.json` | 142 B | 按原厂 `ro.product.property_source_order` 提取的 5 项精确 `Build` 字段（见下方 JSON） |
| `configs/coolapk_fixes/soter/oplus-framework.jar` | 12,610,783 B | 已运行 DevKit `patch_wechat_identity_smali.py` 注入仅针对 `com.tencent.mm` 的 5 项 `Build` 字段，通过 `verify_patched_smali.py` 及 12 项单元测试（**留待免 Root V1.6.4 ROM 固化使用**） |
| `native/wechat_soter_zygisk.cpp` + `native/zygisk_v4.hpp` | 3,595 B | Zygisk v4 C++ 源码（仅依赖 `libc.so` / `liblog.so`，仅对 `com.tencent.mm` 及其子进程覆写 5 项 `Build` 字段，不影响全局 Ace 6 伪装） |
| `configs/ksu_modules/Muneot_V164_WeChatSoter_Zygisk_KSU.zip` | 22,030 B | **当前已装机激活的 Root 优先测试模块**：`post-fs-data.sh` 用 `tmpfs` 将小米 `SoterService.apk` 挂载到 `/system_ext/app/SoterService`（绕过无 metamodule 限制）+ `zygisk/arm64-v8a.so` |
| `configs/ksu_modules/Muneot_V164_WeChatSoter_KSU.zip` | 4,823,939 B | 旧版 system-overlay 模块（因无 metamodule 且含 `oplus-framework.jar` 未启用，仅留档参考） |
| `tools/WeChat_Fingerprint_DevKit_Sanitized/` | — | 用户提供的微信指纹开发工具包（已完整解压） |

`configs/coolapk_fixes/soter/warsaw_device_profile.json` 内容：
```json
{
  "manufacturer": "Xiaomi",
  "model": "M332BF",
  "release": "17",
  "incremental": "OS4.0.11.0.XHPCNXM",
  "display": "CP2A.260605.016"
}
```

### 3.3 真机实测验证现状（截至 2026-12-15 15:26）
`Muneot_V164_WeChatSoter_Zygisk_KSU.zip` 已通过 `ksud module install` 安装并重启激活，ADB 实测全部通过：
1. **tmpfs 覆盖成功**：`muneot_soter on /system_ext/app/SoterService type tmpfs`，SELinux 上下文 `u:object_r:system_file:s0`，文件 SHA-256 与小米官方包一致（`19caa401...`）。
2. **PackageManager 签名校验通过**：`com.tencent.soter.soterserver` 已加载小米 MIUI 证书指纹 `C9009D01EBF9F5D0302BC71B2FE9AA9A47A432BBA17308A3111B75D7B2149025`，`ISoterService` 解析至 `com.tencent.soter.soterserver/.SoterService`。
3. **Zygisk 实时注入已命中**：用户已安装微信 `com.tencent.mm`，`logcat` 已捕获实机命中日志：
   ```text
   12-15 14:13:28.609 20191 20191 I MuneotSoter: [MuneotSoter] Applied 5 Build fields for com.tencent.mm:appbrand0
   ```
4. **待确认的最后一步（Root 阶段）**：用户在微信内进入 **我 → 服务 → 钱包 → 支付设置 → 指纹支付** 点击开启，确认端到端指纹支付开通是否成功。

---

## 4. 下一步工作与免 Root 固化关键注意点

### 阶段 A：若 Root 阶段实测遇到问题
直接拉取以下日志定位（无需猜测）：
- `logcat -d | grep -iE "MuneotSoter|Soter|soterserver|ISoter|avc: denied"`
- 重点核查：`com.tencent.soter.soterserver` 启动时是否出现 `SELinux avc: denied`（访问 `vendor.qti.hardware.soter.ISoter/default` 或 `IFidoService/default`）、或者微信主进程 `com.tencent.mm` 与 `SoterService` 绑定时是否报错。

### 阶段 B：Root 阶段验证通过后 → 固化进免 Root V1.6.4（`scripts/build_release_rom.sh`）
必须同时处理以下 3 点，缺一不可：
1. **替换系统 APK**：将 `configs/coolapk_fixes/soter/SoterService.apk` 覆盖进 `system_ext/app/SoterService/SoterService.apk`（`0644`、`u:object_r:system_file:s0`，禁止重签名，并清理该目录下残留的旧 `oat/`）。
2. **替换 `oplus-framework.jar` 并处理 ART Boot Image & fs-verity（极关键）**：
   - 真机上存在以下预编译产物与 `.fsv_meta`：
     - `/system/framework/oplus-framework.jar`（+ `.fsv_meta`）
     - `/system/framework/boot-oplus-framework.vdex`（+ `.fsv_meta`）
     - `/system/framework/arm/boot-oplus-framework.{art,oat,vdex}`（+ `.fsv_meta`）
     - `/system/framework/arm64/boot-oplus-framework.{art,oat,vdex}`（+ `.fsv_meta`）
   - 若只替换 `oplus-framework.jar` 而不删除/重编对应的 `boot-oplus-framework.{art,oat,vdex}` 及 `.fsv_meta`，ART 会继续加载旧 boot image（导致 smali 补丁完全不生效，甚至触发启动校验异常）。构建脚本中需参照仓库现有对 `services.jar` / `framework.jar` 的脱 odex/删 `.fsv_meta` 策略统一处理，并在打包前用 `verify_patched_smali.py` 复验。
3. **无 Root 闭环验收**：构建 V1.6.4 线卡一体包 → 刷机（使用原厂无 Root `init_boot`，不装任何 KSU/Zygisk 模块）→ 确认 `SELinux=Enforcing` 下微信指纹支付正常开启与支付 → 更新 `FIX_STATUS.md` 并 `git commit`。

---

## 5. 附：其他上传附件评估结论（备查）
- `WeChat_Fingerprint_DevKit_Sanitized.zip`：**已采用**，解压至 `tools/WeChat_Fingerprint_DevKit_Sanitized/`。
- `小米快充修复.zip`：**暂不采用**（Rust `charger-V11-service`，V1.6.3 已用更轻量的原生 `xmchgshim.c` 解决 100W 闪充；仅保留作未来电池健康 SOH / 旁路充电参考）。
- `ColorOS-Charge-hal.zip`：**不采用**（旧版 V3 HAL，与当前 SM8750 架构不匹配）。
