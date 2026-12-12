# Redmi K90 Ultra (`warsaw`) ColorOS 17 移植项目 — GPT/Codex 完整交接文档

- **交接时间**：2026-12-13 03:06
- **最新状态**：**正式线刷包 V1 已实机成功开机进桌面**（`SELinux=Enforcing`、**Widevine L1 保留**、165Hz、超声波指纹、小米相机、100W 小米快充、8550 mAh、5G/Wi-Fi/蓝牙、主动散热风扇 App+磁贴全部就位）。
- **仓库地址**：`E:\museeee\warsaw-coloros-port`（私有仓 `12484649/warsaw-coloros-port`，Windows Git：`E:\museeee\tools\MinGit\cmd\git.exe`）。

---

## 一、接手后最高优先级（P0 — 立刻做 V1.1 功耗修复）

### 1. 已定位的正式包功耗爆炸根因（实机已抓证）
- **元凶**：`/system_ext/priv-app/dpmserviceapp`（包名 `com.qti.dpmserviceapp`，`android:persistent="true"` 常驻系统应用）。
- **报错**：`NoClassDefFoundError: Failed resolution of: Lcom/qti/dpmservice/DpmVndrService;`
- **后果**：每 **75 毫秒崩溃重启一次（每秒 13 次）**，把 `zygote64` + `system_server` 拉满约 **160% CPU**，导致持续发热与严重掉电（`pm disable-user` 拦不住 `persistent` 应用）。
- **修复步骤（V1.1）**：
  1. 在 `E:\museeee\warsaw-coloros-port\scripts\build_release_rom.sh` 复制完 `system_ext_root` 后增加：`rm -rf "$STAGE/system_ext_root/priv-app/dpmserviceapp"`（并顺手 `logcat -d -b crash` 复查有无其他高频崩溃后台）。
  2. 在 WSL 重跑 `bash /mnt/e/museeee/warsaw-coloros-port/scripts/build_release_rom.sh`（约 3 分钟生成新版 `E:\museeee\Warsaw_ColorOS17_V1_Flash\images\super.img.zst`；务必先删掉旧的 `images\super.img`）。
  3. 让用户进 Fastboot 跑 `Windows-Flash.bat` 选 **`N`（无损保留数据升级）**，开机后确认 `top` CPU 空闲且 `logcat -b crash` 零循环崩溃。
  4. 实测通过后 commit & push，再打包纯净版 `.zip`（**务必排除 `backup_stock\` 私密 IMEI/EFS 备份与未压缩 `images\super.img`**）上传光鸭云盘替换 V1。

---

## 二、项目核心环境、目录与硬边界

1. **硬边界（必须遵守）**：
   - 所有代码修改、`git commit`、`git push` **仅在 `E:\museeee\warsaw-coloros-port`** 执行（用 `E:\museeee\tools\MinGit\cmd\git.exe`），绝不在 `E:\museeee\` 根目录 `git init`/`push`。
   - **不动 C: 盘**放任何大文件或工具；WSL Ubuntu 虚拟盘位于 `E:\museeee\wsl\Ubuntu\ext4.vhdx`（若遇 `E_ACCESSDENIED`，管理员 PowerShell 执行 `icacls "E:\museeee\wsl\Ubuntu\ext4.vhdx" /grant "${env:USERNAME}:(F)"`）。
   - 实机验证通过前不 `git push`；**不要自动跳过开机引导**（用户明确要求保留引导）。
   - Windows `.bat` 脚本必须保存为 **GBK (CP936) + CRLF**，且 `if (...)` 块内文字**禁止出现英文半角括号 `()`**（会导致 `cmd.exe` 语法提前闭合闪退）。
2. **关键目录**：
   - 目标机：Redmi K90 Ultra（`warsaw`，SM8750，原厂 HyperOS 4 `OS4.0.11.0.XHPCNXM`，KernelSU root，ADB 序列号 `1d23204a`）。
   - 移植底包：OnePlus Ace 6（`PLQ110`，ColorOS `17.0.1.200`，Android 17 `CP2A.260605.016`）。
   - 参考源：
     - 小米 15 (`dada`) 参考包：`E:\museeee\reference_dada\`
     - 一加 Ace 7 Pro (`PMS110`) 原生风扇组件：`E:\museeee\dsu\ace7p_fan\`（原包 `E:\museeee\PMS110_17.0.2.301.zip`）
     - K90U 原厂官改底包：`E:\museeee\K90U 4.0.11.0[862DE]\`
   - 正式刷机包输出：`E:\museeee\Warsaw_ColorOS17_V1_Flash\`（含 `backup_stock\` 为用户私密 14 分区备份，**严禁打进公开 zip**）。
   - WSL 基线与缓存：
     - 最新 DSU 基线镜像：`/root/build/v34/v34.img`（已签名导出 `E:\museeee\dsu\system_v34_avb.img`）
     - 正式包原厂底包解包目录：`/root/build/release_base/stock_parts/`（`odm_a`、`vendor_a`、`vendor_dlkm_a`、`system_dlkm_a`、`mi_product_a` 逐字节保留）
     - 正式包 ColorOS EROFS 输出：`/root/build/release_base/coloros_parts/`
     - Android bionic 链接库：`/root/build/bionic_libs/{libc.so,liblog.so,libbinder_ndk.so}`
3. **光鸭云盘 Skill（已安装并登录）**：
   - 目录：`E:\museeee\.agents\skills\guangyapan-drive\`，状态目录：`GUANGYAPAN_DRIVE_STATE_ROOT=E:\museeee\tools\guangyapan-state`
   - Node：`E:\museeee\tools\node\node.exe`，身份参数：`--skill-version 1.0.3+28 --agent-name Antigravity --agent-profile-dir C:\Users\36019\.gemini\antigravity`
   - 当前 V1 上传批次：`batch_id=d0f7a65d-a647-41b4-bd3c-3342093f7635`（`E:\museeee\Warsaw_ColorOS17_V1_Flash.zip`，如做 V1.1 可先 `stop` 再传新版）。

---

## 三、已实机验通的核心修复（勿重复逆向）

| 模块 | 实现文件与关键结论 |
| :--- | :--- |
| 启动 / SELinux / 显示 | `SELinux=Enforcing`，165Hz，色彩模式，`dsu_disppanel` + `dsu_project` 消除 5s 亮息屏延迟，Widevine L1 保留 |
| 锁屏密码 / PIN | `dsu_cryptoeng` + `vendor_persist_data_file` 权限 |
| 音频 / 音量 / 视频 | 补丁 `libaudiopolicyenginedefault.so` + `dsu_audio_policy_engine_stream_volumes.xml`（外放 `-68 dB` 起步），关闭损坏的 Spatializer 与 `AudioOut_15` |
| 超声波指纹 | `mfp-daemon` 14 线程 (`goodix_us2`)，`iconlocation=690`；双补丁 `scripts/patch_services_fp.py`（`services.jar` 进度序列 `19..11→10→5→0`）+ `scripts/patch_oplus_services_fp.py`（`oplus-services.jar` `getEnrollmentTotalTimes` 返回 `20`），不改平台签名 `Settings.apk` |
| 小米相机 | 删除 `OplusCamera`；`ro.product.device=warsaw` + `ro.product.mod_device=warsaw` 激活 `Camera2CompatAdapterRole`；加 `CameraCtaStub.apk` 解决 CTA 黑屏；移除不匹配的 `dada` `cameraopt` 5 文件，保留 `libmicampostproc_client.so` 等后处理库 |
| 电池容量 & 100W 快充 | `power_profile.xml` 改为 `8550` mAh；原生 bionic `native/xmchgshim.c` 拦截 `ICharger` `TX 24` (`getFastCharge`) + `TX 128` (`getChgConfig(0/1, "", 1)` & `Update`) 读取 `/sys/class/xm_power/charger/charger_common/{quick_charge_type,power_max,real_type}`，实机识别 100W 超级快充 |
| 主动散热风扇 | `native/dsu_fand.c`（`user system / group system`，0 AVC 拒绝，写 `/sys/devices/platform/soc/soc:xiaomi_fan/target_level` 0–4 档 + ≥54°C 保护 + `/dev/socket/dsu_fan`）+ `app/DsuFanControl/`（桌面 6 档 App + 控制中心 QS 磁贴） |
| 正式线刷包打包 | `scripts/lpmake.py`（Virtual A/B `super` 11,274,289,152 B，metadata `65536×3`，`attrs=0`）+ `scripts/build_release_rom.sh`（EROFS `-zlz4hc,9`，顶层 `/product` `/system_ext` `/mi_ext` `/mi_product` `/cust` `/mipatch` `/opconfig` `/opcust` 必须为真实目录且显式 `setfattr` 打 `rootfs`/`system_file` 标签，`/system/product -> /product`、`/system/system_ext -> /system_ext` 为软链接，打包后 `mount` 校验 6 个关键 inode + `lpunpack.py` 校验 18 分区） |
| 刷机/备份/回滚脚本 | `release_scripts/{Windows-Flash.bat, 1-备份原厂关键分区(ADB-Root).bat, 9-一键回滚原厂HyperOS.bat}`（GBK+CRLF，校验 `product=warsaw` + `unlocked=yes`，不动 `boot/vendor/odm/FRP`，支持 `Y` 首次清 data / `N` 无损升级） |

---

## 四、后续待优化项（P1 / P2）
1. **P0（立即）**：移除 `/system_ext/priv-app/dpmserviceapp` 消除每秒 13 次崩溃引起的功耗爆炸，出正式包 **V1.1**。
2. **P1**：**2D 人脸识别** — 现在已是正式刷机包形态，可参考 `reference_dada` 在 `vendor_a` 替换非 TVM `facehal`（DSU 阶段因不动 `/vendor` 而受限于 `tvmmink:5008`）。
3. **P1**：**Ace 7 Pro 原生设置页风扇联动** — `DeviceSettings.apk` 与 `fan_configs_v2.xml` 已在镜像中，后续可修通 `warsaw_fan_misc_bridge.c` 注册 `IOplusMisc/default` 或让 `FanSettingsBridgeService` 稳定自启接管 `cooling_fan_*`。
4. **P2**：触感反馈强度调节范围、小米相机成像速度微调、NFC/GPS/红外深度测试。
