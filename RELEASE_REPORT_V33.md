# Redmi K90 Ultra (`warsaw`) 移植 ColorOS 17 — 阶段性成果与修复报告

- **目标机型**：Redmi K90 Ultra（代号 `warsaw`，骁龙 8 Elite / SM8750）
- **移植底包**：OnePlus Ace 6（`PLQ110`，ColorOS `17.0.1.200`，Android 17 `CP2A.260605.016`）
- **参考与组件来源**：小米 15 (`dada`) ColorOS 17 移植方案、一加 Ace 7 Pro (`PMS110`, ColorOS `17.0.2.301`) 原生风扇设置组件
- **当前运行形态**：**正式线刷包 V1（基于实机验通的 `v34`）已成功开机**，原厂 HyperOS 4 的 `boot`/`init_boot`/`vendor_boot`/`dtbo`/`recovery`/`vendor`/`odm`/基带 **全部原封保留**，`SELinux = Enforcing`。

---

## 一、从「卡 Fastboot」到「稳定进桌面」（基础启动与系统框架）

1. **解决早期启动崩溃与 SELinux 冲突（`v7`–`v14`）**
   - 清理不兼容的设备 VINTF manifest 片段，去重 `property_contexts` / `service_contexts` 与小米原厂 `vendor`/`odm` 的重复定义。
   - 按镜像内 `file_contexts` 完整重标 `system_ext`/`product` SELinux 上下文，保持 **SELinux Enforcing** 正常开机进桌面。
2. **消除电源键 5 秒亮/息屏延迟（`v15`–`v22`）**
   - 补齐 `IDisplayPanelFeature`（`dsu_disppanel`）与 `IOplusProject`（`dsu_project`）系统桥接服务，解决开屏与锁屏卡顿 5 秒的问题，实现电源键瞬时响应。
3. **锁屏密码与系统安全（`v15`–`v28`）**
   - 移植并适配 `dsu_cryptoeng` 服务及持久化目录权限，修复锁屏 PIN/密码无法设置与解锁的问题。

---

## 二、核心硬件与交互适配（实机验证通过 ✅）

### 1. 屏幕显示与高刷
- 适配 `oplus-color-mode-sync` 与 `displaycolorfeature`，**165Hz 高刷新率**与色彩模式均正常工作。

### 2. 音频、音量曲线与视频播放
- **修复媒体音画卡顿与爆音**：关闭异常的 Spatializer 与死通道 `AudioOut_15`，修复 `dsu_perf` 导致的 5 秒阻塞，快手等长视频播放流畅有声、无爆音。
- **修复音量调节失效与低档偏大**：补丁 `libaudiopolicyenginedefault.so` 并绑定挂载定制 `dsu_audio_policy_engine_stream_volumes.xml`，将外放起步曲线从 `-48 dB` 调回贴近原厂 K90U 的 `-68 dB`（满格仍保持 `0 dB`），铃声/媒体/闹钟/通话声音全部正常。

### 3. 超声波屏下指纹（完整录入 + 锁屏解锁）
- **恢复硬件驱动**：拉起小米 `mfp-daemon` 全部 14 个工作线程，正确识别汇顶超声波模组 `goodix_us2`（`guw5228f`）。
- **修正指纹图标位置**：将 `persist.vendor.fingerprint.optical.iconlocation` 从 `600` 调整为 `690`，使屏下图标中心与物理传感器（`y=2082`）精确对齐。
- **双补丁打通 ColorOS 录入动画与开关状态（`v28`–`v29`）**：
  - 补丁 `services.jar` 中 `EnrollClient.onEnrollResult`，将小米超声波单阶段回调适配为 ColorOS 期望的内/外圈双阶段进度序列（`19..11 → 10 → 5 → 0`）。
  - 补丁 `oplus-services.jar` 中 `FingerprintServiceProviderExtImpl.getEnrollmentTotalTimes`，绕过不兼容的 OPLUS Binder 事务 `1019`（此前返回 `total=0` 拦截了所有进度回调），直接返回 `20`。
  - 结果：**无需改动平台签名的 `Settings.apk`**，完整走通录入「完成」页、自动开启指纹解锁开关，锁屏指纹解锁正常。

### 4. 小米原厂相机移植（`MiuiCamera`）
- 移除无法工作的 ColorOS 相机，完整移植红米 K90U 原厂签名的 `MiuiCamera.apk`。
- 对齐 `ro.product.device=warsaw` / `ro.product.mod_device=warsaw` 与 `persist.vendor.cameraid.totalnum=7`，激活 `com.mi.device.Warsaw` 与 `Camera2CompatAdapterRole` 镜头映射。
- 内置轻量 `CameraCtaStub.apk` 解决 CTA 弹窗阻塞配流导致的黑屏与控件失灵；移除不匹配的 `cameraopt` JNI 避免闪退，保留安全的 `libmicampostproc_client.so` 等后处理库，拍照与预览正常。

### 5. 电池容量与小米 100W 快充识别
- 修正 `/my_product/etc/power_profile/power_profile.xml` 电池容量为 K90U 典型值 **`8550 mAh`**（原底包为 7800 mAh），设置页准确识别。
- 重写原生 bionic 版 `xmchgshim`（拦截 `ICharger` `TX 24` 与 `TX 128`），直接读取小米内核 `/sys/class/xm_power/charger/charger_common/{quick_charge_type,power_max,real_type}`，已实机打通 **100W 小米超级快充识别**（握手约 1 秒后从 18W 升至 100W 属正常 PD/PPS 协议握手），右上角闪电图标与 OPPO 流体云正常显示。

### 6. Redmi K90 Ultra 内置主动散热风扇
- 解析原厂 `dtbo.img` 确认 `/sys/devices/platform/soc/soc:xiaomi_fan/target_level` 的 0–4 档位（停转 / 12000 / 14000 / 16000 / 19800 RPM）。
- 编写静态 ARM64 守护进程 `dsu_fand`（`system` 身份 0 SELinux 拒绝，支持自动温控滞回曲线 + ≥54°C 应急满速保护 + Unix Socket 即时控制）。
- 自研内置极简控制应用 `DsuFanControl`（桌面 App + 下拉控制中心 QS 磁贴），已实机验证支持 **自动 / 关闭 / 1–4 档手动调速** 与实时转速/温度显示（同时预留了一加 Ace 7 Pro 原生设置组件供后续深度联动）。

### 7. 基础通信
- **5G 移动网络、Wi-Fi、蓝牙** 均已实机验证正常。

---

## 三、当前未修复的 Bug 与已知限制（如实列出）

1. **2D 人脸识别不可用**：录入人脸时会报错无法完成。根因是小米 `mifaced` 强依赖高通安全相机与 Trusted VM（`tvmmink:5008`）；目前已有超声波指纹完整替代，后续可通过修改 `/vendor` 尝试原生修复。
2. **Ace 7 Pro 原生设置页风扇控件暂未联动**：虽然已植入一加 Ace 7 Pro 的原生风扇设置界面，但目前原生页面内的开关与滑块暂未驱动 K90U 风扇，当前需使用桌面内置的专用「散热风扇」App 或下拉控制中心快捷磁贴进行手动 1–4 档/自动调速（后续优化联动）。
3. **触感反馈强度调节范围偏小（暂缓）**：基础马达震动正常，但系统设置里触感强度滑块的强弱变化范围较小，目前暂缓调整。
4. **小米相机个别细节待打磨**：前后摄、拍照、预览已可正常使用，但偶发流畅度与成像速度略慢于原厂 HyperOS。
5. **部分冷门项尚未全覆盖抽测**：NFC 刷卡/模拟、GPS 实外导航、红外遥控等冷门硬件暂未做深度长测。

---

## 四、正式线刷包刷机教程（含备份、无损升级与一键回滚）

### 刷前准备
1. 仅适用于 **Redmi K90 Ultra（代号 `warsaw`）**，且 **Bootloader 已解锁**（建议原厂底包为 HyperOS 4 `OS4.0.11.0.XHPCNXM`）。
2. 将 `Warsaw_ColorOS17_V1_Flash.zip` **完整解压为文件夹**，所在磁盘需预留至少 **15 GB** 可用空间（解压 `super.img.zst` 用）。
3. 请提前手动备份照片、聊天记录等个人重要资料；刷机前请关闭电脑上其他手机助手/工具箱软件，避免抢占 Fastboot 端口。
4. 如电脑尚未安装驱动，请先安装解压目录中 `windows-driver(驱动)` 内的驱动。

### 第一步：备份本机关键底层分区（强烈建议）
1. 在原厂 HyperOS 系统下开启「USB 调试」并具备 Root 权限，原装线连电脑。
2. 双击运行 **`1-备份原厂关键分区(ADB-Root).bat`**。
3. 脚本会自动将 `vbmeta_a/b`、`vbmeta_system_a/b`、`boot_a`、`init_boot_a`、`vendor_boot_a`、`dtbo_a`、`persist` 及基带/IMEI 分区（`modemst1`、`modemst2`、`fsg`、`fsc`、`devinfo`）共 14 个关键分区备份到 `backup_stock\` 目录（约 200–300 MB），请永久妥善保存，**切勿外传**。

### 第二步：首次线刷 ColorOS 17
1. 手机关机后，长按 **「音量- + 电源键」** 进入 **FASTBOOT** 模式，用原装数据线连接电脑。
2. 双击运行 **`Windows-Flash.bat`**（脚本会自动校验机型为 `warsaw` 且已解锁，不会触碰 `boot`/`vendor`/`odm`/基带/FRP，每步报错即停）。
3. 首次运行会自动将 `images\super.img.zst` 解压为 `images\super.img`（保留原压缩包）。
4. 提示选择刷入模式时，**首次从 HyperOS 刷入请输入 `Y` 并回车**（清除 `userdata` 与 `metadata`，保留 FRP）。
5. 等待约 1–3 分钟刷完并自动重启，首次开机约需 1–2 分钟即可进入 ColorOS 17 开机引导界面。

### 第三步：后续本地优化无损升级
- 后续发布新版优化 `super.img.zst` 时，直接替换 `images\super.img.zst`（并删掉旧 `images\super.img`），进 Fastboot 运行 **`Windows-Flash.bat`** 并输入 **`N`** 回车，即可**保留全部应用与个人数据无损升级**。

### 第四步：一键回滚原厂 HyperOS 4
- 如需随时退回原厂 HyperOS 4，手机进 Fastboot 连接电脑，双击运行 **`9-一键回滚原厂HyperOS.bat`**（自动刷回原厂 `super` 与 `vbmeta`，按提示选择是否清除数据），约 2 分钟即可完整回到原厂系统。
