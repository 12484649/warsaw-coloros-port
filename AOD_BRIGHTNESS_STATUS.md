# AOD 亮度异常排查状态（P1）

更新时间：2026-12-13 18:19 (JST)

## 做到哪
第 2 轮普通 AOD 亮度（`1600` → 实测 `13.22 nits`）与 `Y` 刷机秒开机已验收通过；第 3 轮已对 `OplusPanelBridge`（`vendor.oplus.hardware.displaypanelfeature-service`）做 64 字节原地 ARM64 补丁（`feature=217/0xD9` 返回 `[0x0E]` = SmoothTransition/Workshop + 全景息屏 + 全景全天），正构建更新 `super.img.zst`。

## 第 3 轮全景/全屏 AOD + 锁屏接力动画（已验证根因）
- `SmoothTransitionController.initSmoothTransitionState()` 查询面板 AIDL `IDisplayPanelFeature` 的 `feature=217 (0xD9)`，按返回首元素位掩码解锁：`0x02`=SmoothTransition/Workshop、`0x04`=全景息屏、`0x08`=全景全天（`0x0E=14`）。
- 补丁脚本 `scripts/patch_panel_feature_217.py`（180 组指令路径校验通过，输出 SHA-256 `54ed981b...`）已生成 `configs/panel/vendor.oplus.hardware.displaypanelfeature-service` 并集成到 `scripts/build_release_rom.sh`（`/system_ext/bin/`，`0755`，`0:2000`，`u:object_r:dsu_disppanel_exec:s0`）。

## 第 2 轮已验证根因（ADB 实测 + GPT 逆向）
1. **AOD 极暗根因**：`OplusDisplayPowerControllerExtImpl.<clinit>` 读取 `ro.oplus.display.aod.brightness`（未配置时默认 `"1.0"`），`screenUpdateExt()` 在 `DOZE`/`DOZE_SUSPEND` 下强行把 `backlight` 与 `sdrBacklight` 覆写为 `1.0`（ColorOS 8191 级亮度下的 `1/8191`，故极暗；正常亮屏约 `3586.0`）。
   - 修复：在 `/system/build.prop` 写入 `ro.oplus.display.aod.brightness=1600`，并同步把 RRO `config_screenBrightnessDozeFloat` 与 `display_id_4630946230211585427.xml` 的 `defaultDozeBrightness` 调至 `0.20`。
2. **`Y` 模式刷机卡 Fastboot 根因**：发布包 `images\vbmeta.img` / `vbmeta_system.img` 带原厂签名（`auth=576`，3 CHAIN），ABL 拒绝后标 `slot-unbootable:a=yes`。
   - 修复：将已实测秒开机的无签名去校验 `vbmeta_disabled.img` / `vbmeta_system_disabled.img`（`auth=0, flags=3`）存入 `configs/vbmeta/`，由 `build_release_rom.sh` 自动打入发布包 `images\`。

## 已验证结论（来自 ADB 实测 + GPT 逆向）
1. **RRO 补齐 Doze 入口与默认亮度**（`/product/overlay/`，目标 `android`，静态启用）：
   - `string/config_dozeComponent` = `com.android.systemui/.doze.DozeService`（服务声明已验证）
   - `bool/config_dozeAlwaysOnDisplayAvailable` = `true`
   - `dimen/config_screenBrightnessDozeFloat` = `0.02655`（按 `435/16383` 估算，待实测）
2. **`mAodLightController=null` 根因已明**：在 `SystemUI` 的 `onDreamingStarted()` 中按 AOD 类型初始化，无独立 RRO 键；恢复 Doze 后随第 1 项一起生效验证。
3. **面板配置文件路径已验证**：必须放 `/product/etc/displayconfig/display_id_4630946230211585427.xml`（优先于 `/vendor`；`/system/etc/displayconfig/` 不查 ID 文件），内含 `<displayConfiguration><defaultDozeBrightness>0.02655</defaultDozeBrightness></displayConfiguration>` 及 `screenBrightnessMap`。
4. **面板桥接线索（第 2 轮备选）**：`OplusPowerManagerHelper.setDozeDisplayBrightness` 调 `feature=7`；`feature=22/81` 传 `[0]/[1]`；`OplusPanelBridge` 已连通小米 `IDisplayFeature`（HAL 路径 0 新增 SELinux 规则，`dada` 的 Doze case 为 `25`），先在第 1 轮恢复 Doze 后观察实机日志中 `feature=7` 是否触发再决定是否补桥接。

## 下一步（刷机实测与第 1 轮验收）
1. 用户运行 `E:\museeee\Warsaw_ColorOS17_V1_Flash\Windows-Flash.bat` 选 `Y` 刷机，开机后实测息屏显示亮度（亮环境/暗环境切换）。
2. 刷机开机后经 ADB 验收 3 项：
   - `cmd overlay list | grep muneotos`
   - `dumpsys display | grep -E "mLoadedFrom|mDefaultDozeBrightness"`
   - `dumpsys dreams | grep getDozeComponent`
3. 若 Doze 仍偏暗/偏亮或无响应，再抓 `logcat` 观察 `OplusPanelBridge` / `feature=7` 决定是否进入第 2 轮面板桥接。
