# Warsaw ColorOS 17 (MuneotOS V1.0.0.0) — GPT/Codex 无缝交接文档

> 更新时间：2026-12-13 05:38 | 仓库：`E:\museeee\warsaw-coloros-port`（GitHub 私有库 `12484649/warsaw-coloros-port`）
> 目标设备：Redmi K90 Ultra (`warsaw`, SM8750, BL 已解锁, USB 序列号 `1d23204a`)
> 系统外显：**`MuneotOS V1.0.0.0`**（基于 OnePlus Ace 6 `PLQ110` ColorOS `17.0.1.200` / Android 17 `CP2A.260605.016`）

---

## 1. 当前最新状态（已全部实机验通）

- **核心硬件全部打通**：165Hz 刷新率、超声波指纹录入+解锁、小米相机 (`MiuiCamera`)、100W 超级快充识别 (`xmchgshim`)、8550mAh 电池容量、主动散热风扇 (`dsu_fand` + `DsuFanControl.apk`)、5G/Wi-Fi/蓝牙、Widevine L1、`SELinux=Enforcing`。
- **功耗炸裂已彻底修复**：移除崩溃循环的 `/system_ext/priv-app/dpmserviceapp`，亮屏功耗降至 **0.36W ~ 0.85W**，`FATAL` 崩溃归零。
- **MuneotOS 视觉定制已完成**：
  - RRO 覆盖包：`app/MuneotOSAboutOverlay/MuneotOSAboutOverlay.apk`（使用用户通过 Muse 制作的 `E:\museeee\muneotos-about-984x840-3s-v2.mp4` + 自动提取 1080×1080 定格末帧 & 328×328 占位图，安装至 `/product/overlay/` 并配 `/product/overlay/config/config.xml` 静态启用，实机验证 `[x] com.muneotos.about.overlay` 正常生效）。
  - 纯外显版本号：`ro.build.display.id.show=MuneotOS V1.0.0.0`、`ro.build.display.id=MuneotOS V1.0.0.0`、`ro.oplus.market.name=Redmi K90 Ultra`。
- **手机端持久功耗监测软件已完成**：`app/K90UMonitor/` → `E:\museeee\K90UMonitor.apk`（v2.0，37 KB，v2+v3 签名，免 Root，支持各软件前/后台功耗榜、息屏待机核算、`PARTIAL_WAKE_LOCK` 锁屏不断线、`power_timeline.csv` 持久化落盘、可拖动游戏悬浮窗）。
- **正式线刷包目录已就绪**：`E:\museeee\Warsaw_ColorOS17_V1_Flash\`
  - `images/` 已替换为 **43 个 100% 纯官方 `OS4.0.8.0.XHPCNXM`** 原厂底层镜像（源自 `E:\museeee\warsaw_images_OS4.0.8.0.XHPCNXM_20261030.0000.00_17.0_cn_d507a3debd.tgz`，已核验 `anti_version=1`，内核版本与 `4.0.11.0` 完全一致为 `6.6.118-android15-8-g0908354dac1b-ab16143355-4k`），`4.0.11.0[862DE]` 官改包已删除。
  - `release_scripts/Windows-Flash.bat`（GBK + CRLF）：
    - 选 **`Y`**：首次全新双清安装 → 通刷全套 43 个纯官方 `OS4.0.8.0` 底层 + 显式分刷 `vbmeta_a/b` & `vbmeta_system_a/b`（带 `--disable-verity --disable-verification`）+ `super` + 双清 `userdata`/`metadata`。
    - 选 **`N`**：后续无损保 Root 升级 → **只刷 `super`**（绝不碰 `boot`/`init_boot`/`vbmeta`，100% 保留数据、应用与 Magisk/KSU/APatch Root）。

---

## 2. 待修的 P0/P1 任务

### 任务 A（P0）：修复系统录屏（`com.oplus.screenrecorder`）内录软重启

### 精确根因（已完成反汇编实锤）
- 启动系统录屏（开启「录制系统声音」）时，`com.oplus.screenrecorder` 调用 `AudioService.registerAudioPolicy()` → `libaudiobase.so` (`AudioSystem::registerPolicyMixes` → `convertRange<android::AudioMix>`)，在 `system_server` 进程内触发：
  `Abort message: 'bad_variant_access was thrown in -fno-exceptions mode'` → 手机软重启。
- **字节级证据**（反汇编文件已落盘 `E:\museeee\codex_fp_work\audiomix\disasm.txt`、`syms.txt`、`libaudiobase.so`）：
  - `v34.img` 中的 `/system/lib64/libaudiopolicy.so`（Warsaw V5 音频转换库）在 `legacy2aidl_AudioMix` 中将 `expected<AudioMix, int>` 的 variant 索引写入返回缓冲区 **`+0x180`**；
  - `system_server` 加载的原版 ColorOS V6 `/system/lib64/libaudiobase.so` 在 `0x5c73c add x8, sp, #0xa0` → `0x5c744 blr x19` → `0x5c748 ldr w28, [sp, #0x218]` 从 **`+0x178`** 读取索引（差 8 字节！），读到字符串脏数据 `0x6d752e73`，走 `0x5c754 b.ne 0x5ca64` → `bl 0x38c3c (__throw_bad_variant_access)` 直接 SIGABRT！

### 推荐下一步修复方案（零副作用）
1. **绝不替换那 4 个 V5 音频库**（保住全系统音频与抖音/快手/小布播放）；
2. **精准二进制 patch `libaudiobase.so`（或通过 hook/补丁）**：
   - 检查 `libaudiobase.so` 中 `convertRange<AudioMix>` (`0x5c5b8..0x5cb00`) 的栈帧大小与 `+0x178` 偏移读写点（`0x5c748` 等），将 `expected<AudioMix, int>` 的返回缓冲区预留多 8 字节并把索引读取偏移从 `+0x178` 调整为 `+0x180`（同时核对 `AudioMix` 拷贝/析构是否也受 8 字节字段差影响，即 V5 vs V6 `android::media::AudioMix` AIDL 结构体字段差异！）；
   - 如果 `AudioMix` AIDL 序列化字段本身在 V5/V6 间也有差异导致 `AudioPolicyService` 拒绝（报错 `Could not connect mix, error: -5`），则重点核对 `AudioMix` 的 parcel 布局或 `AudioPolicyService` 的 V5/V6 适配；
   - 将 patch 后的 `libaudiobase.so` 集成到 `scripts/build_release_rom.sh`（注意 `chmod 0644` + `setfattr -n security.selinux -v u:object_r:system_lib_file:s0`），重打 `super.img.zst` 后由用户选 `N` 无损实测。
3. **可选加分项**：
   - 清理日志里每 5 秒因缺 `seccomp_policy` 崩溃的 `/system_ext/bin/perfservice` 和 `/system_ext/bin/tcmd`（减少周期性 `tombstoned` 微卡顿）。

### 任务 B（P1）：息屏显示（AOD）亮度异常
- **现象**：息屏显示（Always-On Display）界面亮度调节/显示异常（偏暗或偏亮/无法随环境光自适应）。
- **排查方向**：检查 `dsu_disppanel`（`IDisplayPanelFeature` 桥接服务）及 `oplus_display_node` / `/sys/class/backlight/panel0-backlight/` / AOD `doze_brightness` 映射节点（小米 `warsaw` 面板的 `doze_hbm`/`doze_lbm` 亮度档位与 Ace 6 `PLQ110` 的 `display_config` XML 亮度表差异）。

---

## 3. 严格避坑清单（已踩坑验证，切勿重犯！）

1. **不要将 4 个 V5 音频库替换为 Ace 6 V6 版本**：会导致 `AudioPolicyManager` 无法加载硬件模块、`AudioTrack` 报 `Unable to query output sample rate`、全系统无声且抖音视频画面卡死不动！
2. **不要将 `ro.product.brand` / `ro.product.manufacturer` 改为 `Redmi` / `Xiaomi`**：会导致小布助手等欧加定制 App 弹窗“为定制应用，无法兼容当前设备”并强制退出！必须保持 `OnePlus`。
3. **不要将 `ro.build.version.oplusrom.display` 改为非数字字符串**：`FeatureUtils.isConfidentialWallpaperProduct` 会 `Integer.parseInt` 导致「关于本机」直接 `NumberFormatException` 闪退！必须保持原厂数字 `17.0.1`（仅改 `ro.build.display.id.show` / `ro.build.display.id` 为 `MuneotOS V1.0.0.0`）。
4. **`Windows-Flash.bat` 必须为 GBK (CP936) + CRLF**：禁止 `chcp 65001`、禁止 `mode con`、禁止 `if (...)` 内出现未转义括号；`Y` 模式必须显式分开刷 `vbmeta_a`/`vbmeta_b`/`vbmeta_system_a`/`vbmeta_system_b`（不能用 `vbmeta_ab` 配合 `--disable-verity`）；`N` 模式**只刷 `super`**（不要用旧版本 `vbmeta` 覆盖高版本底包，否则 ABL 标 `slot-unbootable:a=yes` 卡 Fastboot）。
5. **硬边界**：
   - 只在 `E:\museeee\warsaw-coloros-port` 内用 `E:\museeee\tools\MinGit\cmd\git.exe` 提交/推送，绝不在 `E:\museeee\` 根目录操作 git；
   - 打包公开 zip（`Warsaw_ColorOS17_V1_Flash.zip`）与上传光鸭网盘时，**绝对排除 `backup_stock/`（用户本机字库隐私分区）和未压缩的裸 `images/super.img`**！
   - 光鸭网盘 CLI：`E:\museeee\tools\node\node.exe E:\museeee\.agents\skills\guangyapan-drive\bin\guangyapan.mjs`（环境变量 `GUANGYAPAN_DRIVE_STATE_ROOT=E:\museeee\tools\guangyapan-state`，参数 `--skill-version 1.0.3+28 --agent-name Antigravity --agent-profile-dir C:\Users\36019\.gemini\antigravity`，先跑 `prepare`）。

---

## 4. 封版上传 V1 收尾流程

1. 实机验通：抖音/快手流畅有声 + 小布助手正常 + 关于本机 Muse 动画 & `MuneotOS V1.0.0.0` + 录屏内录不软重启（或用户拍板按现状发 V1）；
2. 在 `E:\museeee\warsaw-coloros-port` 内 `git add` / `commit` / `push`；
3. 用 Python `zipfile.ZIP_STORED` 打包 `E:\museeee\Warsaw_ColorOS17_V1_Flash.zip`（严格排除 `backup_stock` 和 `images/super.img`）；
4. 上传至光鸭网盘根目录并确认 `batch_state=SUCCEEDED` 后交付给用户。
