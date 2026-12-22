# MuneotOS (Redmi K90 Ultra / warsaw ColorOS 17 Port) — AGY 交接文档

> **交接日期**：2026-12-18  
> **工作仓库**：`E:\museeee\warsaw-coloros-port`（分支 `main`，最新已提交 commit：`2c3563c`，对外版本 `MuneotOS V2.0.0`）  
> **未提交改动**：`scripts/build_release_rom.sh` 已合入蓝牙 A2DP `audioserver` 崩溃的 4 字节 `nop` 补丁（尚未重打 `super.img.zst` 与 `git commit`）  
> **供体 / 底包**：OnePlus Ace 6 (`PLQ110_17.0.1.200(CN01)`, ColorOS 17 / Android 17 SDK 37) 移植至 Redmi K90 Ultra (`warsaw`, SM8750, HyperOS 4 / Android 17, `OS4.0.11.0.XHPCNXM`)  
> **真机环境**：ADB 序列号 `1d23204a`，槽位 `_a`，`SELinux=Enforcing`，当前装有 KernelSU 3.3.2（无 metamodule，Zygisk Next 1.5.3 正常；此前音频测试模块均已卸载清理）

---

## 1. 协作硬边界与绝对避坑清单（接手必读）

1. **目录与 Git 边界**：仅在 `E:\museeee\warsaw-coloros-port`（以及发布同步目录 `E:\museeee\Warsaw_ColorOS17_V1_Flash`、输出目录 `D:\MuneotOS_*.zip`）内修改；**严禁**在 `E:\museeee` 根目录执行 `git init` / `git push`。
2. **高危操作确认**：执行刷写分区、`adb reboot`、清数据（`Y` 刷机）前必须先征求用户确认；**绝对禁止回锁 Bootloader**。
3. **开发闭环规范**：先用 KernelSU / Zygisk 模块或单点命令在真机验证 → 验证通过后固化进 `scripts/build_release_rom.sh` → 在**无 Root、无测试模块、`SELinux=Enforcing`** 状态下复测。
4. **纯 `super` 架构原则**：尽量不直接硬改原厂 `/vendor`、`/odm` 文件（除已验证的 2D 人脸 `miface/facehal` 分区打包外），音频/配置覆盖优先在 `system`/`system_ext` 侧通过 `dsu-audio-bind.rc` `bind mount` 实现，保证 `N` 模式仅刷 `super` 无损升级。
5. **严禁踩回的已验证大坑**：
   - **禁止替换底包那 4 个 V5 音频转换库**（会导致全系统无声且抖音/视频画面卡死；当前只单独替换了 Android 17 V6 `libaudiopolicy.so` 修复录屏内录）。
   - **禁止将全局 `ro.product.brand` / `manufacturer` 改为 Xiaomi / Redmi**（会导致小布助手等欧加应用闪退；全局维持 `OnePlus` / `PLQ110` / `OnePlus Ace 6`，仅在 `oplus-framework.jar` 针对 `com.tencent.mm` 局部伪装小米机型）。
   - **禁止将 `ro.build.version.oplusrom.display` 改为非数字字符串**（必须保持 `17.0.1`，否则「关于本机」`Integer.parseInt` 闪退；仅修改 `ro.build.display.id(.show)`）。
   - **替换 `oplus-framework.jar` 时必须删除对应的 `boot-oplus-framework.{art,oat,vdex}` 及 `.fsv_meta`**，否则 ART 继续加载旧 boot image 导致补丁无效或卡开机。
   - **`Windows-Flash.bat` 必须保持 GBK (CP936) + CRLF**；`Y` 模式使用 `configs/vbmeta/vbmeta_disabled.img` & `vbmeta_system_disabled.img`（`auth=0, flags=3`）；`N` 模式只刷 `super`。
   - **不要整包合入 `E:\qq下载\K90_AUDIO_ROM_V6.zip`**：其 `k90_audio_volume_daemon.sh` 每 20ms 轮询且改 AudioFlinger 全局 Master Mute/Volume（耗电、媒体静音误杀铃声/闹钟、依赖 Permissive），且直接硬改 `/vendor` & `/odm`。
   - **不要照搬 `E:\qq下载\修复双击亮屏-ksu.zip` 里的 Flyme `mz_*` 设置键**，也不要盲目翻转 `config_dozeAfterScreenOff`。
6. **Y 模式刷机后自动恢复 KSU Root（仅限开发机，不改发布脚本）**：保持对外 `Windows-Flash.bat` Y 模式为干净无 Root；每次由 Agent 执行 Y 模式刷机并完成**无 Root 验收通过**后，自动将 `configs/ksu_modules/init_boot_ksu_patched.img` 刷入 `init_boot_a` 并安装 `configs/ksu_modules/KernelSU_latest.apk`（不清数据、绝不回锁 BL）。
7. **多模型分工协作习惯**：涉及复杂反汇编/字节码/ABI 审计与代码审查时，主动调用本地 Codex（`e:\museeee\.agents\skills\codex-collab\scripts\ask-codex.ps1`，Windows 下推荐 `read-only` 模式，避免 `workspace-write` 沙箱写入报错）与 DeepSeek（`tools/ask_deepseek.ps1`，读取 User 级 `DEEPSEEK_API_KEY`，合法模型名为 `deepseek-flash` / `deepseek-v4-pro`），与 Antigravity 并行分工并交叉核对。

---

## 2. 已完成并实机验收的基线功能（截至 MuneotOS V2.0.0）

| 模块 | 状态 | 核心实现位置与原理 |
|---|---|---|
| **通信（5G / VoLTE / 5G Wi-Fi）** | ✅ 已验收 | 删除冲突的 `1435_CableWireless`，向 `my_region/.../oplus_carrier_config.xml` 注入 `config_oplus_show_5g_pref=true` + `fiveg_visible=1`；清理 Ace 6 专属 WLAN HAL 特性并植入 5KB 空桩 `native/oplus_netd_stub.c` -> `liboplusNetd.so`。 |
| **100W SuperVOOC 闪充** | ✅ 已验收 | `native/xmchgshim.c` 新增独立 bionic `pthread` 监听 `xm_power` `PD 18W -> PD_PPS 100W` 跃迁并触发 `/sys/class/power_supply/battery/uevent` 刷新 `OplusBatteryService`，配套 `muneot_fastchg_uevent.rc` 与 10 条 SELinux CIL 规则。 |
| **主动散热风扇（ColorOS 原生 UI）** | ✅ 已验收 | `k90_oplus_misc_fan` 桥接 `IOplusMisc/default`，剔除 `oplus.misc.fan.extra_v3.support` 强制走 v2 Orchestrator，`boot_completed` 修正 `xiaomi_fan` 节点权限，支持手动档位锁屏保持（`fan_configs_v2.xml` `KeyguardLocked=1`）。 |
| **正常/自动亮度 & AOD 亮度** | ✅ 已验收 | `display_brightness_config_default.xml` 调低 `min=2` 并按 K90U `gamma=1.15` 重校准 nits 表；`/system/build.prop` 写入 `ro.oplus.display.aod.brightness=1600`；`MuneotOSAodOverlay` 启用 Doze；`OplusPanelBridge` 打 64 字节补丁使 `feature=217 -> 0x0E` 解锁全景息屏。 |
| **屏下超声波指纹 + 2D 人脸 + 微信指纹支付** | ✅ 已验收 | `services.jar` + `oplus-services.jar` 双补丁修复超声波指纹录入进度；`vendor/odm` 精准清理 5 个 `miface` 文件并合入 7 个 `facehal` 文件恢复 2D 人脸；免 Root 微信 Soter 支付采用小米官方未改签 `SoterService.apk` + `oplus-framework.jar` 仅针对 `com.tencent.mm` 注入 5 项 `Build` 字段。 |
| **扬声器发声 / 音量曲线 / 录屏内录** | ✅ 已验收 | 3 层修复：① `dsu-audio-bind.rc` bind mount 覆盖 `resourcemanager_sun_mtp.xml` 将 `speaker_protection_enabled` 设为 `0`；② 清空 `oplus.product.features_audiox.xml` + 关闭 `low_latency_game_effect`/`audio.offload.video`/`ro.oplus.audio.aidl_volume` + 删除 `OVoiceManagerService`；③ `libaudiopolicyenginedefault.so` `0x196CC` 8 字节补丁 + bind mount 重写外放音量曲线（`1%=-68dB` ~ `100%=0dB`）。录屏内录替换为 Android 17 V6 `libaudiopolicy.so`。 |
| **精简 & 自研内置工具** | ✅ 已验收 | 保留小布输入法与 ColorOS 文件管理，Via 浏览器替换系统浏览器并同步重绑所有配置；内置免 Root 日志导出器 `MuneotLog.apk`（`READ_LOGS`）；电脑端配套 `tools/Muneot_ADB_Toolbox.bat`。 |

---

## 3. 刚完成但尚未重新出包的修复（优先收尾）

### 蓝牙 A2DP 游戏场景 `audioserver` 连环 `SIGABRT` 修复（已合入 `scripts/build_release_rom.sh`）
- **故障现象**：连蓝牙 A2DP 耳机玩游戏（如《金铲铲之战》）时，`/system/bin/audioserver` 频繁连续崩溃并重启（单晚 15 次），导致声音突然中断、重连、大量 `prepareTracks_l BUFFER TIMEOUT`。
- **精确根因（Gemini + Codex 反汇编双引擎实锤）**：
  - `PlaybackThread::threadLoop_write` (`0x133C90`) 传入欧加自定义事件 `event 9` (`AUDIO_OUTPUT_UPDATE_IO_LATENCY`) → `libaudioflingerextimpl.so` 在 `0x9D1F4` 调用 `PlaybackThread::ioConfigChanged_l` → `AudioFlinger::ioConfigChanged` (`0x910B8`) 调用 `legacy2aidl_audio_io_config_event_t_AudioIoConfigEvent` 无法识别 `event 9` 返回 `BAD_VALUE` → `0x91694` 触发 `__android_log_assert` (`Line: 2801`) 导致 `SIGABRT`。
  - 实测关闭 `ro.oplus.audio.support.a2dp_lea_delay_optimize=false` **无效**（反汇编证实 `setUpdateOutputLatencyEnable()` 根本不读该属性）。
- **已落地的零副作用修复**：
  - 在 `scripts/build_release_rom.sh` 第 297–333 行新增带 SHA-256 严格校验的 4 字节原地补丁，修改 `$STAGE/system_ext_root/lib64/libaudioflingerextimpl.so` 文件偏移 **`0x9D1F4`**：
    - 原字节：`31 d0 00 94` (`bl PlaybackThread::ioConfigChanged_l`)
    - 目标字节：`1f 20 03 d5` (`nop`)
    - 原库 SHA-256：`d8007e946b2e72a6c13818c4446dc205f280dd625c71110cdaae116fe4b9ae62`
    - 补丁后 SHA-256：`e48a7cd876b462a3cdf9d5907fbe979f961067e06b5770986c30ed242f73292c`
  - **优势**：保留 `0x9D1F0` 标志位清零与 `0x9D204` `std::mutex::unlock`，无死锁/状态残留，不碰外放/录音/内录/蓝牙编解码。
- **当前状态**：已通过 KSU 模块在真机加载验证 SHA-256 匹配且启动零报错，KSU 测试模块已卸载清理，脚本已通过 `bash -n` 校验；**待随下一版打包并在无 Root 下复测蓝牙游戏 + 蓝牙音画同步 + 录音/内录回归，然后 `git commit`**。

---

## 4. 进行中的核心任务（请 AGY 直接接手推进）

### 任务 A（P0）：修复双击亮屏失效（并免 Root 固化）
#### 已查明的完整链路与真机证据
1. **ColorOS 上层调用链路（已抓实机切开关 `logcat` 与 Settings Diff）**：
   - 用户切换「设置 → 黑屏手势 → 双击亮屏」时变更的关键键值：
     - `secure/oplus_customize_gesture_double_touch_on`：`0 -> 1`（**双击亮屏核心开关**）
     - `secure/oplus_customize_gesture_open_type` / `system/oplus_screen_off_gesture_state`：`0 -> 1`（黑屏手势总开关/状态）
     - `secure/oplus_customize_gesture_double_touch_off(_launcher)`：双击息屏开关（独立，与亮屏无关）
   - `ColorTouchNodeManagerService` 试图调用 `vendor.oplus.hardware.touch.IOplusTouch/default`（SELinux 标签已在 `system_ext_service_contexts:203` 定义为 `u:object_r:hal_oplus_touch_aidl_default_service:s0`），因服务缺失返回 `null` 导致大量 `NullPointerException` 刷屏：
     - **`nodeFlag = 1`（双击亮屏主节点）**：对主屏 `dId = 0` 下发 `info = 1/0`，涵盖 `requestType = 3`（设置切开关）、`requestType = 1`（息屏后 UID 1000 紧跟近距传感器防误触）、`requestType = 2`（亮屏时重下发）。
     - **`nodeFlag = 21`（独立息屏手势节点）**：被直接调用 `readNodeFileByDevice(0, 21)` 且上层会对返回值执行 `.trim()`（返回 `null` 会直接 NPE，不可随意填 `"0"`，需核对期望格式）。
     - 探测节点：`nodeFlag = 8 / 171 / 188 / 192`（含副屏 `dId = 1` 探测）。
2. **小米底层触控链路（已反汇编本机 `vendor.xiaomi.hw.touchfeature-V1-ndk.so`）**：
   - 服务运行中：`vendor.xiaomi.hw.touchfeature.ITouchFeature/default`（进程 `touchfeature-service`，Goodix BerlinD `goodix_ts`，`/dev/input/event7`）。
   - 已核实 AIDL 事务号：`transaction 9 = setModeValue(int touchId, int mode, int value)`，`transaction 1 = getModeCurValue(int touchId, int mode)`。
   - 当前真机读数：`mode 14` 返回 `0`（关闭）；`/system/usr/keylayout/Generic.kl` 已具备 `key 143 WAKEUP`。

#### AGY 接手后的精确执行步骤
1. **步骤 1：真机直测小米 `mode 14`（写桥接前必做）**
   - 执行 `service call vendor.xiaomi.hw.touchfeature.ITouchFeature/default 9 i32 0 i32 14 i32 1` 并用 transaction `1` 读回校验为 `1`。
   - 挂 `getevent -lt /dev/input/event7`，分别在**全息屏**与 **AOD `DOZE_SUSPEND`** 下实测双击：确认是否上报 `EV_KEY KEY_WAKEUP (143)` 并点亮屏幕；同时验证一次「息屏 → 亮屏 → 再息屏」后 `mode 14` 是否会被底层重置回 `0`。
2. **步骤 2：核对 `IOplusTouch` 客户端契约（决定选方案 A 还是 B）**
   - 检查 `ColorTouchNodeManagerService`（框架字节码）实际绑定的是 `vendor.oplus.hardware.touch` V1 还是 V2（`oplus_touch_v1.so` 与 `oplus_touch_v2.so` 描述符相同但接口哈希不同），以及 `nodeFlag=21` 读回格式与未支持节点返回码约定。
3. **步骤 3：免 Root 固化进 `scripts/build_release_rom.sh`**
   - **主推方案 A（最小原生 `IOplusTouch/default` C 桥接，参考 `native/warsaw_fan_misc_bridge.c`）**：只为 `(dId=0, nodeFlag=1)` 声明支持并双向转发至 `ITouchFeature(0, 14)`，妥善返回 `nodeFlag=21` 安全值，配独立 SELinux 域（`system_server` 查找/调用桥接、桥接域查找/调用小米 `ITouchFeature`）与 VINTF 声明。优点：完美承接 `requestType=1/2/3`（含口袋防误触）并清零 `IOplusTouch` 空指针刷屏。
   - **备选方案 B**：若 `IOplusTouch` V1/V2 或 `nodeFlag=21` 契约复杂，改为内置特权组件监听 `secure/oplus_customize_gesture_double_touch_on`（及必要时的亮息屏事件）同步写 `ITouchFeature(0, 14)`。

---

### 任务 B（P0）：排查并修复 AOD 长时间不开屏「睡死」
#### 已查明的现状与双引擎判断
- 插线充电采样时，`DozeService` 正常推进，`mi_disp` 每分钟整点在 `DOZE (LP1)` 与 `DOZE_SUSPEND (LP2)` 之间正常切换，**因此插线日志未能复现深睡后的故障瞬间**。
- `MuneotOSAodOverlay` 仅配置 `config_dozeComponent` / `config_dozeAlwaysOnDisplayAvailable` / `config_screenBrightnessDozeFloat=0.20`（未动 `config_dozeAfterScreenOff`，无需改动）。
- **最可疑的配置变量**：`configs/panel/vendor.oplus.hardware.displaypanelfeature-service`（由 `scripts/patch_panel_feature_217.py` 生成）把 `feature=217` 返回值硬改为 `0x0E`（`0x02` SmoothTransition + `0x04` 全景息屏 + `0x08` 全景全天），推动 ColorOS 进入全景全天 AOD 路径，需核实 K90U 面板在拔电深睡后能否可靠退出 `LP2`。

#### AGY 接手后的精确排查步骤
1. **拔掉 USB 数据线**做 3 组长待机对照（覆盖故障时长）：① 关闭 AOD、② 普通经典 AOD、③ 全景沉浸 AOD；每组依次测试 **双击 → 指纹 → 实体电源键**。
2. **用实体电源键准确分流**：
   - **电源键能亮，仅双击/指纹无反应（假睡死）**：属触控深睡 IRQ 唤醒或 `mode 14` 未启用问题，聚焦 Goodix 唤醒源与任务 A，不要动显示/AOD 配置。
   - **电源键也黑屏无反应（真睡死）**：故障时先按一次电源键，插线立刻抓取 `dumpsys power`（看 `mWakefulness`）、`dumpsys display`（看 `mState/mCommittedState/mScreenBrightness`）与 `dmesg` 尾部；若整机彻底失联需长按强重启，重启后立即查 `/sys/fs/pstore/` 与 `getprop ro.boot.bootreason`。
   - 若确认仅「全景沉浸 AOD」触发 `Awake` 但黑屏/卡死 `LP2`，先切普通 AOD 验证，再对 `scripts/patch_panel_feature_217.py` 收回全景全天能力位（测试 `0x02` 或 `0x06`）对照。

---

### 任务 C（P1 / 次优先积压优化）
1. **高频 SELinux `avc: denied` 清理**（来自 2026-12-15 游戏日志，共 142 类、近 3 万次刷屏）：
   - `priv_app -> vendor_qdsp_device (chr_file) { open }`（16,507 次）& `vendor_xdsp_device { read }`（11,046 次）& `adsprpcd_file`（508 次）
   - `oiface -> dsu_charger_service { find }`（87 次）& `vendor_sysfs_battery_supply { search }`（32 次）——补齐后可恢复游戏调度读取电池/充电状态。
2. **音频剩余细节（按需微调）**：
   - 若测试中发现 B 站等 App 调到 0 音量仍有声，从 `/vendor/etc/audio/sku_sun/audio_effects(.xml|_config.xml)` 剔除 `dlb_music_listener` 并用 `dsu-audio-bind.rc` `bind mount` 覆盖（勿直接改 `/vendor`）。
   - 可在 `build_release_rom.sh` 的 `my_product/build.prop` 补关残留项：`ro.oplus.audio.support.stepless_volume=false`、`ro.audio.spatializer_headtracking_support_hogp=false`、`persist.bluetooth.spatial_audio_support=false`。
   - 若担心长时间 100% 满音量伤喇叭，可将外放曲线 `100%` 点从 `0 mB` 微调至 `-200 ~ -300 mB`。
3. **后台刷屏与消息备查**：
   - `horae` 缺 `/proc/shell-temp`、`SchedAssist` `mSharedBinderUxFd=-1`、`PerformanceService` 缺 `/proc/oplus_scheduler/sched_assist/sched_impt_task`、`[UAH_CLIENT]` 缺 URCC、`OplusHansManager` 缺 `IHansComunication`（此前双账号 QQ 重复推送问题也曾排查到此项与 MCS/OPush）。

---

## 5. 关键文件与本地证据索引（AGY 可直接读取）

### 仓库核心文件（`E:\museeee\warsaw-coloros-port\`）
- `scripts/build_release_rom.sh`：主 ROM 构建脚本（已含蓝牙 `0x9D1F4` NOP 未提交修改）
- `scripts/package_hybrid_zip.sh`：线卡一体包打包脚本
- `scripts/patch_panel_feature_217.py`：全景 AOD `feature=217 -> 0x0E` 补丁脚本
- `native/warsaw_fan_misc_bridge.c`：纯 C NDK Binder 桥接范例（写 `IOplusTouch` 桥接可直接参照）
- `native/xmchgshim.c`：100W 快充原生监听实现
- `FIX_STATUS.md` / `AOD_BRIGHTNESS_STATUS.md` / `HANDOFF_V164_DEEPSEEK.md` / `HANDOVER_FOR_GPT.md`：历史各轮次完整记录

### 本地诊断证据目录（`D:\agent\logs\`）
- **蓝牙音频崩溃 & 反汇编证据**：`D:\agent\logs\game_20261216_test\`
  - `libaudioflingerextimpl.so`（原库） / `libaudioflingerextimpl_patched.so`（补丁后） / `libaudioflinger.so`
  - `disasm_summary.txt`、`codex_reply.md`
- **AOD 睡死 & 双击亮屏真机证据**：`D:\agent\logs\aod_dt2w_20261216\`
  - `device_evidence.txt`（`dumpsys display/power/dreams` + `ITouchFeature` 0..25 读数 + `dmesg` + `logcat`）
  - `touch_switch_clean.txt`（切开关 1,386 行过滤日志，含 `nodeFlag=1/21` 完整记录）
  - `settings_{secure,system}_{before,after}.txt`（切开关前后快照）
  - `oplus_touch_v1.so` / `oplus_touch_v2.so` / `oplus_touch_syms.txt`
  - `codex_aod_reply.md`、`codex_switch_reply.md`（Codex 交叉核对原文）
- **第三方参考包拆包**：
  - `D:\agent\logs\dt2w_fix_ref\`（含 `tf.so` 与 `修复双击亮屏-ksu.zip` 源码）
  - `D:\agent\logs\k90_audio_v6\`（`K90_AUDIO_ROM_V6.zip` 解包）
- **2026-12-15 游戏长日志**：`D:\agent\logs\game_20261215\MuneotLog_rec_20261215_235245.txt`
