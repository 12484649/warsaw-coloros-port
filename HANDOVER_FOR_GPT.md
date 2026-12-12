# Redmi K90 Ultra (`warsaw`) ColorOS 17 移植项目 — GPT/Codex 交接文档

## 1. 项目概况与硬边界
- **目标机**：Redmi K90 Ultra（`warsaw`，SM8750，原厂 HyperOS 4 `OS4.0.11.0.XHPCNXM`，BL 已解锁，KernelSU root，ADB 序列号 `1d23204a`）。
- **底包**：OnePlus Ace 6（`PLQ110`，ColorOS `17.0.1.200`，Android 17 `CP2A.260605.016`）。
- **参考源**：
  - 小米 15 (`dada`) ColorOS 17 移植包：`E:\museeee\reference_dada\`
  - 一加 Ace 7 Pro (`PMS110`) 原生风扇组件：`E:\museeee\dsu\ace7p_fan\`
  - 红米 K90U 原厂官改包（含 `super.img.zst`、`Windows-Flash.bat`、`bin\windows\fastboot.exe`）：`E:\museeee\K90U 4.0.11.0[862DE]\`
- **硬边界**：
  1. 代码/脚本提交与 push **只在 `E:\museeee\warsaw-coloros-port`**（使用 `E:\museeee\tools\MinGit\cmd\git.exe`，绝不在 `E:\museeee\` 根目录 `git init`/`push`）。
  2. 不在 C: 盘安装大文件或工具；WSL Ubuntu 虚拟盘位于 `E:\museeee\wsl\Ubuntu\ext4.vhdx`。
  3. 实机验证前不 `git push`；不自动跳过开机引导（用户明确要求保留引导）。

## 2. 当前已实机验通状态（`v34`，commit `97df25b`，DSU 完成度 ~98%）
| 模块 | 状态 | 关键文件 / 实现结论（勿重复逆向） |
| :--- | :---: | :--- |
| 启动 / SELinux / 显示 | ✅ | `SELinux=Enforcing`，165Hz，色彩模式，`dsu_disppanel` + `dsu_project` 消除 5s 亮息屏延迟 |
| 锁屏密码 / PIN | ✅ | `dsu_cryptoeng` + `vendor_persist_data_file` 权限 |
| 音频 / 音量 / 视频 | ✅ | 补丁 `libaudiopolicyenginedefault.so` + `dsu_audio_policy_engine_stream_volumes.xml`（外放 `-68 dB` 起步），关损坏 Spatializer 与 `AudioOut_15` |
| 超声波指纹 | ✅ | `mfp-daemon` 14 线程 (`goodix_us2`)，`iconlocation=690`；双补丁 `scripts/patch_services_fp.py` (`services.jar` 进度序列 `19..11→10→5→0`) + `scripts/patch_oplus_services_fp.py` (`oplus-services.jar` `getEnrollmentTotalTimes` 返回 `20`)，不改平台签名 `Settings.apk` |
| 小米相机 | ✅ | 删 `OplusCamera`；`ro.product.device=warsaw` + `ro.product.mod_device=warsaw` 激活 `Camera2CompatAdapterRole`；加 `CameraCtaStub.apk` 解决 CTA 黑屏；移除不匹配的 `dada` `cameraopt` 5 文件，保留 `libmicampostproc_client.so` 等后处理库 |
| 电池容量 & 100W 快充 | ✅ | `power_profile.xml` 改为 `8550` mAh；原生 bionic `native/xmchgshim.c` 拦截 `ICharger` `TX 24` (`getFastCharge`) + `TX 128` (`getChgConfig(0/1, "", 1)` & `Update`) 读取 `/sys/class/xm_power/charger/charger_common/{quick_charge_type,power_max,real_type}`，实机识别 100W 超级快充 |
| 主动散热风扇 | ✅ | `native/dsu_fand.c`（`user system / group system`，0 AVC 拒绝，控制 `soc:xiaomi_fan/target_level` 0–4 档 + ≥54°C 保护 + `/dev/socket/dsu_fan`）+ `app/DsuFanControl/`（桌面 6 档 App + 控制中心 QS 磁贴） |
| 通信 | ✅ | 5G / Wi-Fi / 蓝牙均已实机通过 |

## 3. 尚未修复 / 留待后续优化项
1. **2D 人脸识别**：DSU 下缺高通 `tvmmink:5008`；正式刷机包如允许改 `/vendor`，可参考 `dada` 替换非 TVM `facehal`。
2. **Ace 7 Pro 原生设置页风扇联动**：`DeviceSettings.apk` 与 `fan_configs_v2.xml` 已在镜像内，`warsaw_fan_misc_bridge.c` 注册 `IOplusMisc/default` 尚未在 `servicemanager` 生效，当前由 `DsuFanControl` App/磁贴稳定接管。
3. **触感反馈强度范围**：基础震动正常，强度滑块范围暂缓。

## 4. 构建与工具速查
- **WSL 最新基线镜像**：`/root/build/v34/v34.img`（已签名导出 `E:\museeee\dsu\system_v34_avb.img`，MD5 `83d39fe039f2ea787d63024c2c3f48f8`）。
- **WSL 已装工具链**：`aarch64-linux-gnu-gcc`、`secilc`、`debugfs`、`e2fsck`、`mkfs.erofs`、`simg2img`、`img2simg`、`zstd`、`openjdk-17-jdk-headless`、`aapt`、`dalvik-exchange` (`dx`)、`zipalign`、`apksigner`、`android-sdk-platform-23`。
- **Android bionic 链接库**：`/root/build/bionic_libs/{libc.so,liblog.so,libbinder_ndk.so}`（配合 `-fPIE -pie -nostdlib -Wl,--dynamic-linker=/system/bin/linker64 -Wl,--allow-shlib-undefined`）。
- **正式线刷包分区参数（`K90U 4.0.11.0[862DE]` 实测）**：
  - `super` 总大小：`11,274,289,152 B`（Virtual A/B，metadata `65536 × 3`，block `4096`，alignment `1048576`）
  - `qti_dynamic_partitions_a` 上限：`9,493,016,576 B`
  - 原厂底包解包目录：`/root/build/release_base/stock_parts/`
  - 后续本地优化升级：改完对应分区重打包 `super.img`，运行 `Windows-Flash.bat` 选 `N` 保留数据升级（或在 `fastbootd` 单刷 `system_ext_a` / `product_a`）。
