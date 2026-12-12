# Redmi K90 Ultra (`warsaw`) 移植 ColorOS 17 — DSU 日用进度与差距清单

- **更新日期**：2026-12-12
- **当前最新版本**：`v33` 已实机验证通过（MD5 `70d0bb58b50a5cc2d7873004f354cee4`，手机当前运行 `v33`）
- **移植底包**：OnePlus Ace 6 (`PLQ110`, ColorOS `17.0.1.200`, Android 17 `CP2A.260605.016`)
- **宿主机环境**：Redmi K90 Ultra (`warsaw`, SM8750)，原厂 HyperOS 4 (`OS4.0.11.0.XHPCNXM`) 的 `boot`/`vbmeta`/`vendor`/`odm`/`super` **全部原封未动**，仅通过 DSU 单分区安全测试。
- **距离 DSU 日用整体进度**：约 **96%**（核心日用模块全通，主动散热风扇与 8550 mAh 电池容量已实机验通）

---

## 一、已完成并打通的核心模块（✅）

| 模块 | 当前状态 | 关键修复说明 |
| :--- | :---: | :--- |
| 系统启动与稳定性 | ✅ 正常 | 正常进桌面，`sys.boot_completed=1`，`SELinux=Enforcing`，8 GB DSU `userdata`，全部核心 DSU 服务稳定运行 |
| 屏幕显示与刷新率 | ✅ 正常 | 165Hz 刷新率、色彩模式、`oplus-color-mode-sync` + `displaycolorfeature` 正常 |
| 电源键亮屏 / 息屏 | ✅ 正常 | 补齐 `IDisplayPanelFeature` 与 `IOplusProject` 服务，已彻底消除 5 秒卡顿，瞬时响应 |
| 锁屏密码 / PIN | ✅ 正常 | `dsu_cryptoeng` 正常工作（`v27` 补齐 `findphone.tmp` `setattr` 0 拒绝） |
| 充电状态与电池容量 | ✅ 实机通过 | `xmchgshim` + `dsu_charger` 正常显示闪电图标与 OPPO 流体云；`v30` 将 `power_profile.xml` 修正为 K90U 典型值 **8550 mAh**，实机显示正常 |
| 通信（5G / Wi-Fi / 蓝牙） | ✅ 实机通过 | 5G 移动网络、Wi-Fi、蓝牙均已实机验证正常 |
| **K90U 主动散热风扇** | ✅ 实机可用 | `dsu_fand`（`system` 身份，0 AVC 拒绝）支持自动温控滞回 + ≥54°C 满速保护；内置 `DsuFanControl.apk`（桌面 App + 控制中心 QS 磁贴）实机支持自动/关/1–4 档手动调速 |
| 音频、通话声音与音量 | ✅ 正常 | 声音已确认全部正常；`v27` 将外放最低档音量从 `-48 dB` 压回接近原厂 K90U 的 `-68 dB` 起步，解决初始音量偏大问题，满格仍保持 `0 dB` |
| 视频播放（含快手极速版） | ✅ 正常 | 关闭损坏的 Spatializer 与死通道 `AudioOut_15`，修复 `dsu_perf` 消除 5s 阻塞，长刷视频流畅无爆音 |
| **小米相机（`MiuiCamera`）** | ✅ 实机通过 | 删除 `OplusCamera`；对齐 `warsaw` 激活 `Camera2CompatAdapterRole` + `CameraCtaStub.apk`；`v29` 移除不匹配的 `dada` `cameraopt` 5 文件（修复 `MemoryOpt` JNI 闪退），保留 `libmicampostproc_client.so` 等后处理库，实机拍照/预览正常 |
| **超声波屏下指纹（`mfp-daemon`）** | ✅ 实机通过 | 14 线程 `goodix_us2` 硬件正常，`iconlocation=690` 对齐；`v29` 双补丁 `services.jar`（进度序列 `19..11→10→5→0`）+ `oplus-services.jar`（`getEnrollmentTotalTimes` 直接返回 `20`），已实机验证完整录入与锁屏指纹解锁正常 |

---

## 二、剩余待办与后期项（🟡 / ⚪）

### 🟡 P1 — 次要功能与日用回归项

| 模块 | 当前状态 | 说明与计划 |
| :--- | :---: | :--- |
| **小米快充协议/瓦数显示** | ⚠️ 待完善 | 充电正常，仅 ColorOS UI 未显示快充图标/瓦数（已探明 `/sys/class/xm_power/charger/charger_common/{quick_charge_type,power_max}`，后续改 `xmchgshim` 补齐） |
| **Ace 7 Pro 原生设置页风扇联动** | 📋 后续优化 | 已植入 `DeviceSettings.apk` 界面，当前以 `DsuFanControl` App/磁贴稳定控制，原生设置控件联动留待后续完善 |

### ⚪ P2 — 暂缓或日用稳定后再做的项

| 模块 | 状态 | 说明 |
| :--- | :---: | :--- |
| **2D 人脸识别** | ⚠️ TVM 受限 | 根因已明确：小米 `mifaced` 依赖高通安全相机与 TVM (`tvmmink:5008`)，DSU 暂不支持，已有超声波指纹替代；正式包改 `/vendor` 可原生修 |
| **触感反馈强度调节** | ⏸️ 暂缓 | 已有基础震动，按当前决定先不处理强度范围 |
| **正式刷机包（非 DSU）** | 🔒 锁定中 | 待用户明确批准后再制作（含原厂备份与一键回滚脚本） |
