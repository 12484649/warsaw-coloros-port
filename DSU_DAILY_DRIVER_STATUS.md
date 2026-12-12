# Redmi K90 Ultra (`warsaw`) 移植 ColorOS 17 — DSU 日用进度与差距清单

- **更新日期**：2026-12-12
- **当前运行版本**：`v25`（GitHub 私有仓库 `12484649/warsaw-coloros-port` @ `351ffb0`）
- **移植底包**：OnePlus Ace 6 (`PLQ110`, ColorOS `17.0.1.200`, Android 17 `CP2A.260605.016`)
- **宿主机环境**：Redmi K90 Ultra (`warsaw`, SM8750)，原厂 HyperOS 4 (`OS4.0.11.0.XHPCNXM`) 的 `boot`/`vbmeta`/`vendor`/`odm`/`super` **全部原封未动**，仅通过 DSU 单分区安全测试。
- **距离 DSU 日用整体进度**：约 **70% ~ 75%**（系统基础与影音体验已基本打通，核心还差 **相机、超声波指纹、通话语音复测** 三项）

---

## 一、已完成并经实机验证的功能（✅）

| 模块 | 当前状态 | 关键修复说明 |
| :--- | :---: | :--- |
| 系统启动与稳定性 | ✅ 正常 | 正常进桌面，`sys.boot_completed=1`，`SELinux=Enforcing`，8 GB DSU `userdata`，核心 7 个 DSU 适配服务全数运行且近乎 0 SELinux 拒绝 |
| 屏幕显示与刷新率 | ✅ 正常 | 165Hz 刷新率、色彩模式、`oplus-color-mode-sync` + `displaycolorfeature` 正常 |
| 电源键亮屏 / 息屏 | ✅ 正常 | 补齐 `IDisplayPanelFeature` 与 `IOplusProject` 服务，已彻底消除原先 5 秒卡顿，响应瞬时 |
| 锁屏密码 / PIN | ✅ 正常 | `dsu_cryptoeng` 正常工作 |
| 充电状态显示 | ✅ 正常 | `xmchgshim` + `dsu_charger` 生效，右上角闪电图标与 OPPO 流体云正常显示 |
| 音频与音量调节 | ✅ 正常 | 二进制修补 `libaudiopolicyenginedefault.so` + 音量曲线挂载，媒体/铃声/通知/闹钟/小布均有声，滑块平滑且最大音量正常 |
| 视频播放（含快手极速版） | ✅ 正常 | 关闭损坏的 OPLUS Spatializer 与死通道 `AudioOut_15`，修复 `dsu_perf` 消除 5s 阻塞，长刷视频音画同步流畅、无爆音 |
| 移动网络 / Wi-Fi 基础 | 🟡 基础可用 | 状态栏 5G 信号图标正常，日用前建议补测移动数据、热点与 VoLTE |

---

## 二、距离「DSU 日用」还差的阻塞项与待办（🔴 / 🟡）

### 🔴 P0 — 必须解决的核心日用项（共 2 项，正在 `v26` 攻关）

#### 1. 相机（移植小米相机 `MiuiCamera`，进度约 **90%**）
- **现状**：已将原厂 `warsaw` 的 `MiuiCamera.apk` 与核心 JNI/HAL 库打入镜像；缩短摄像头白名单属性至 91 字节以内后，小米相机已能正常打开且识别全部 7 颗逻辑/物理摄像头（`[0, 1, 2, 3, 4, 5, 6]`），不再闪退，但预览连接失败并在 1 秒后退出。
- **已定位的根因**：
  - 当前设备名被识别为 `OP6113L1`（`ro.product.mod_device` 未设置，且缺少 `device_features/warsaw.xml`），导致小米相机触发 `Build In Entries is NOT ready` 并回落到通用模式 `Camera2CompatAdapterCommon`。
  - 通用模式误把 **Camera 0**（`warsaw` 上其实是 `roleId=64` 的第三方虚拟摄像头）当成了主摄去开 `0x9005` 算法流，被 `/odm/lib64/libmicamera_hal_policy.so` 直接拦截（真正主摄是 **Camera 2** `roleId=0`）。
- **参考 `dada`（小米 15 ColorOS 17 移植包）已确认的做法**：
  1. 直接**删除无用的原厂 ColorOS 相机**（`/my_product/app/OplusCamera`）。
  2. 在 `/product/etc/build.prop` 补齐 `ro.product.device` / `ro.product.mod_device` / `ro.miui.*` / `vendor.camera.support.mivi=true` 等完整属性。
  3. 补齐原厂 `/product/etc/device_features/warsaw.xml`、`CameraCtaStub` 及相关库。
- **当前动作**：Codex (`gpt-6.2-sol`) 正在反编译确认 `MiuiCamera.apk` 中 `DeviceInfo` 与 `Camera2CompatAdapterRole` 的精确判断逻辑，确认无副作用后直接合入 `v26`。

#### 2. 超声波屏下指纹（`mfp-daemon`，进度约 **60%**）
- **现状**：点击「添加指纹」后立刻退出；系统侧 `FingerprintInternalCleanupClient` 一直卡在 `State: 2`，导致后续录指纹请求全部排队超时。
- **刚抓到的关键对比证据**：
  - **原厂 HyperOS 4**：`mfp-daemon` 启动 **14 个线程**（包含 `FodEngine`、`FodEngineCore_T`、`FingerprintEngi`、多个 binder 线程，VSZ 11.2 GB）。
  - **当前 `v25` DSU**：`mfp-daemon` 只启动了 **2 个线程**（VSZ 2.3 GB），核心引擎线程从未启动，且属性 `[persist.vendor.sys.fp.vendor]` 变成了 **`none`**（同时出现 `persist.sys.gaia.fingerprint_dev_init_fault=1`）。
- **当前动作**：Codex (`gpt-6.2-sol`) 正在逆向 `warsaw` 原厂 `/odm/bin/hw/mfp-daemon` 并对比 `dada` 的指纹 SELinux 与属性配置，找出 `mfp-daemon` 卡在 2 个线程、识别出 `vendor=none` 的精确原因，预计在 `v26` / `v27` 修复。

---

### 🟡 P1 — 日用前必须补测 / 完善的项（共 3 项）

| 模块 | 当前状态 | 说明与计划 |
| :--- | :---: | :--- |
| **通话语音（听筒 / 免提 / 麦克风）** | ⚠️ 待复测 | 此前曾反馈听筒和免提无声；`v20~v22` 完成音频系统大修后**尚未重新拨号实测**，需在下一版验证语音通话与麦克风，若仍无声则专项修复通话通路与路由 |
| **2D 人脸识别** | ⚠️ 待验证 | `FaceInternalCleanupClient` 卡死问题已解决，但依赖前置摄像头与安全相机通路（`IFace/default`），需等相机打通后一并实测录入与解锁 |
| **电池容量显示 & 小米快充信息** | ⚠️ 待完善 | 充电状态与流体云已正常，但电池容量数值识别和小米快充协议状态展示尚未做专门适配 |

---

### ⚪ P2 — 暂缓或日用稳定后再做的项（共 3 项）

| 模块 | 状态 | 说明 |
| :--- | :---: | :--- |
| **触感反馈强度调节** | ⏸️ 暂缓 | 已有基础震动，按当前决定先不处理强度范围 |
| **K90U 内置主动散热风扇控制** | 📋 已排期 | 待核心日用打通后，新增控制服务对接 `/sys/devices/platform/soc/soc:xiaomi_fan/target_level` |
| **正式刷机包（非 DSU）** | 🔒 锁定中 | 必须等 DSU 所有日用项验证通过且明确确认后，再制作带原厂备份与一键回滚的正式刷机包 |

---

## 三、下一步最短日用路线图

1. **`v26`（正在分析中）**：
   - 删除 `/my_product/app/OplusCamera`
   - 对齐 `dada` 方案 + Codex 反编译结论修复 `MiuiCamera`（目标：**前后摄预览 + 拍照录像可用**）
   - 同步合入 Codex 定位出的 `mfp-daemon` 线程卡死修复（目标：**恢复 14 线程，超声波指纹可录入解锁**）
2. **`v27`（按需）**：
   - 实测并收尾 **通话听筒/免提/麦克风**、**2D 人脸识别**、**电池容量/快充显示** 及 **移动数据/Wi-Fi/蓝牙/GPS/NFC 日用回归检查**
3. **DSU 日用验收完成后**：
   - 接入 **K90U 散热风扇控制**
   - 评估并制作正式刷机包
