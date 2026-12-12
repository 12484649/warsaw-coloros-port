# Redmi K90 Ultra (`warsaw`) 移植 ColorOS 17 — DSU 日用进度与差距清单

- **更新日期**：2026-12-12
- **当前最新版本**：`v27` 已构建签名（MD5 `c44bc662bf835bc44673808d7a96908e`，等待推送实机）；手机当前运行 `v26`（已热装 `CameraCtaStub.apk`）
- **移植底包**：OnePlus Ace 6 (`PLQ110`, ColorOS `17.0.1.200`, Android 17 `CP2A.260605.016`)
- **宿主机环境**：Redmi K90 Ultra (`warsaw`, SM8750)，原厂 HyperOS 4 (`OS4.0.11.0.XHPCNXM`) 的 `boot`/`vbmeta`/`vendor`/`odm`/`super` **全部原封未动**，仅通过 DSU 单分区安全测试。
- **距离 DSU 日用整体进度**：约 **90%**（核心日用模块基本全部打通，仅剩 **v27 实机回归验证** 与 **2D 人脸 / 电池容量显示** 等次要项）

---

## 一、已完成并打通的核心模块（✅）

| 模块 | 当前状态 | 关键修复说明 |
| :--- | :---: | :--- |
| 系统启动与稳定性 | ✅ 正常 | 正常进桌面，`sys.boot_completed=1`，`SELinux=Enforcing`，8 GB DSU `userdata`，全部核心 DSU 服务稳定运行 |
| 屏幕显示与刷新率 | ✅ 正常 | 165Hz 刷新率、色彩模式、`oplus-color-mode-sync` + `displaycolorfeature` 正常 |
| 电源键亮屏 / 息屏 | ✅ 正常 | 补齐 `IDisplayPanelFeature` 与 `IOplusProject` 服务，已彻底消除 5 秒卡顿，瞬时响应 |
| 锁屏密码 / PIN | ✅ 正常 | `dsu_cryptoeng` 正常工作（`v27` 补齐 `findphone.tmp` `setattr` 0 拒绝） |
| 充电状态显示 | ✅ 正常 | `xmchgshim` + `dsu_charger` 生效，右上角闪电图标与 OPPO 流体云正常显示 |
| 音频、通话声音与音量 | ✅ 正常 | 声音已确认全部正常；`v27` 将外放最低档音量从 `-48 dB` 压回接近原厂 K90U 的 `-68 dB` 起步，解决初始音量偏大问题，满格仍保持 `0 dB` |
| 视频播放（含快手极速版） | ✅ 正常 | 关闭损坏的 Spatializer 与死通道 `AudioOut_15`，修复 `dsu_perf` 消除 5s 阻塞，长刷视频流畅无爆音 |
| **小米相机（`MiuiCamera`）** | ✅ 已打通（待全模式实测） | 删除无用 `OplusCamera`；按 `dada` 对齐 `ro.product.device=warsaw` 激活 `com.mi.device.Warsaw` + `Camera2CompatAdapterRole`；内置 `CameraCtaStub.apk` 解决 CTA 弹窗阻塞配流导致的黑屏与控件失灵，已在 `v26` 热装实测确认 Camera 4 成功配流并输出实时帧，`v27` 永久固化 |
| **超声波屏下指纹（`mfp-daemon`）** | 🟡 硬件已通（`v27` 对齐图标） | `v26` 已恢复全部 14 线程（`goodix_us2` / `guw5228f`），日志实证已成功完成过一次真实录入（`Enrolled! 9657ms`）；`v27` 将 `iconlocation` 从 `600` 修正为 `690`（`2772 - 690 = 2082`），消除此前图标偏低 90 像素的问题，并放行 `vendor_mfp-daemon` SELinux 拒绝 |

---

## 二、剩余待办与后期项（🟡 / ⚪）

### 🟡 P1 — 次要功能与日用回归项

| 模块 | 当前状态 | 说明与计划 |
| :--- | :---: | :--- |
| **`v27` 刷入与综合回归** | ⏳ 待刷入验证 | 验证：① 超声波指纹图标对齐后的录入与锁屏解锁；② 小米相机前后摄/超广角/拍照/录像保存；③ 新低档媒体音量手感；④ 移动数据/Wi-Fi/蓝牙/GPS/NFC |
| **2D 人脸识别** | ⚠️ TVM 受限 | 根因已明确：小米 `mifaced` 强制使用高通安全相机并连接 QTI Trusted VM (`tvmmink` 端口 `5008`)，DSU 单分区未运行该 TVM；`dada` 是在 `/vendor` 替换了非 TVM `facehal`，若需在 DSU/正式包支持需另做替代方案 |
| **电池容量显示 & 小米快充信息** | ⚠️ 待完善 | 充电状态与流体云已正常，电池容量数值识别与快充协议信息展示待后续补全 |

### ⚪ P2 — 暂缓或日用稳定后再做的项

| 模块 | 状态 | 说明 |
| :--- | :---: | :--- |
| **触感反馈强度调节** | ⏸️ 暂缓 | 已有基础震动，按当前决定先不处理强度范围 |
| **K90U 内置主动散热风扇控制** | 📋 已排期 | 待 `v27` 日用验收通过后，接入 `/sys/devices/platform/soc/soc:xiaomi_fan/target_level` 控制服务 |
| **正式刷机包（非 DSU）** | 🔒 锁定中 | 必须等 DSU 日用项全面验证通过且用户明确批准后再制作（含原厂备份与一键回滚脚本） |
