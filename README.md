<div align="center">

# MuneotOS V2.0.0 · ColorOS 17 for Redmi K90 Ultra (`warsaw`)

**Language**: **English** | [简体中文](./README.zh-CN.md)

*ColorOS 17.0.1.200 (Android 17 / SDK 37) ported from OnePlus Ace 6 (`PLQ110`) to Redmi K90 Ultra (`warsaw`, SM8750 / Snapdragon 8 Elite), running on stock HyperOS 4 `OS4.0.8.0.XHPCNXM` vendor / odm / kernel `6.6.118`.*

[![Device](https://img.shields.io/badge/Device-Redmi%20K90%20Ultra%20(warsaw)-ff6900?style=flat-square)](#device-comparison)
[![SoC](https://img.shields.io/badge/SoC-SM8750%20%2F%20Snapdragon%208%20Elite-3b82f6?style=flat-square)](#device-comparison)
[![Base](https://img.shields.io/badge/System-ColorOS%2017%20%2F%20Android%2017-22c55e?style=flat-square)](#core-architecture)
[![Release](https://img.shields.io/badge/Release-v2.0.0-10b981?style=flat-square)](./CHANGELOG.md)
[![License](https://img.shields.io/badge/License-MIT-black?style=flat-square)](./LICENSE)

*Pure-super Virtual A/B architecture · `SELinux Enforcing` · `Widevine L1` · Clean non-root release by default · Dual-slot Skyward Recovery v5*

</div>

---

## Before Flashing

> Please read these safety requirements carefully before flashing any build:

- **NEVER relock the Bootloader.** Relocking on a ported ROM will brick the device.
- **Back up first:** Save your personal data and back up the critical device partitions **`modemst1` / `modemst2` / `fsg` / `fsc` / `persist`** before flashing.
- **PC Flash (`Windows-Flash.bat`):**
  - Mode **`Y`**: Full firmware flash + **wipes all user data** (clean install).
  - Mode **`N`**: Flashes **`super` only** and keeps user data (in-place upgrade).
- **Recovery Flash (Skyward Recovery v5):**
  - **`FIRST.zip`** (first install): After flashing, **reboot back into Recovery and perform `Format Data`**.
  - **`UPDATE.zip`** (upgrade): Flash directly, **keeps user data**.
- **Scope:** Packages and scripts target **Redmi K90 Ultra (`warsaw`)** only. ROM packages are distributed outside GitHub (GitHub hosts source scripts, patches, native bridges, and documentation only).

---

## Core Architecture

- **Pure-`super` system replacement:** Keeps stock `warsaw` `boot`, `init_boot`, `vendor_boot`, `dtbo`, `vendor`, `odm`, `modem`, and kernel `6.6.118` (43 official low-level alignments) without mixing donor firmware.
- **Embedded `my_*` partitions:** Repacks donor `my_stock`, `my_product`, `my_region`, `my_manifest`, etc. directly into `super.img` to fit Xiaomi's partition table.
- **Security & recovery baseline:** Keeps `vbmeta flags=3`, `SELinux Enforcing`, `Widevine L1`, and non-root release builds by default; integrates self-built **Skyward Recovery v5** on both slots (`recovery_a` + `recovery_b`).
- **Open-source contents:** Scripts, C / C++ / Java / Python / HTML source, bytecode patches, and documentation. See [`CHANGELOG.md`](./CHANGELOG.md) for the release history.

---

## Device Comparison

| Item | Target (Redmi K90 Ultra) | Donor (OnePlus Ace 6) |
| :--- | :--- | :--- |
| Codename / Model | `warsaw` (`M332BF`) | `PLQ110` |
| SoC | Snapdragon 8 Elite (`SM8750`) | Snapdragon 8 Elite (`SM8750`) |
| Base / OS | HyperOS 4 `OS4.0.8.0.XHPCNXM` (Android 17) | ColorOS `17.0.1.200(CN01)` (Android 17 / SDK 37) |
| Display | 6.83" `1280×2772` · 165Hz | 6.83" `1272×2800` · 165Hz |
| Battery & Charge | 8550mAh · 100W wired fast charge | 7800mAh · 120W wired fast charge |

---

## Highlights (V2.0.0 — 32 Fixes)

See [`CHANGELOG.md`](./CHANGELOG.md) for the categorized summary and [`README.zh-CN.md`](./README.zh-CN.md) for full Chinese technical notes.

### 1. Display, Touch & AOD
- **Touch & 165Hz bridge:** [`native/warsaw_touch_bridge.c`](./native/warsaw_touch_bridge.c) bridges stock `warsaw` touch and 165Hz refresh rate policies.
- **Brightness curve & AOD fixes:** [`scripts/patch_oplus_services_aod_bypass.py`](./scripts/patch_oplus_services_aod_bypass.py) patches `OplusDisplayBrightnessExponentModel.getBacklightFromBrightness(F)F` (`classes.dex @ 0x4e6d42`) to prevent linear bypass below `AOD_BRIGHTNESS`; paired with [`configs/displayconfig/`](./configs/displayconfig/), [`app/MuneotOSAodOverlay/`](./app/MuneotOSAodOverlay/), and [`scripts/patch_panel_feature_217.py`](./scripts/patch_panel_feature_217.py).
- **Wake gestures & About Phone:** Double-tap / raise to wake, Fluid Cloud punch-hole calibration, and `ro.product.cpuinfo` / `ro.product.oplus.cpuinfo` so About Phone correctly displays `SM8750` via [`app/MuneotOSAboutOverlay/`](./app/MuneotOSAboutOverlay/).

### 2. Biometrics, Camera & Payments
- **Ultrasonic in-display fingerprint & 2D face unlock:** Bytecode patch/verification scripts ([`scripts/patch_services_fp.py`](./scripts/patch_services_fp.py), [`scripts/patch_oplus_services_fp.py`](./scripts/patch_oplus_services_fp.py), [`scripts/verify_services_fp.py`](./scripts/verify_services_fp.py)) and [`configs/coolapk_fixes/facehal/`](./configs/coolapk_fixes/facehal/).
- **Rootless WeChat Soter fingerprint payment:** Framework-side per-app identity patch toolchain in [`tools/WeChat_Fingerprint_DevKit_Sanitized/`](./tools/WeChat_Fingerprint_DevKit_Sanitized/) and optional Zygisk source [`native/wechat_soter_zygisk.cpp`](./native/wechat_soter_zygisk.cpp).
- **MiuiCamera port:** 7-lens auxiliary camera integration with `PROP_VALUE_MAX` truncation fix.

### 3. Cooling Fan, Thermal & Scheduler
- **Active fan AIDL bridge:** [`native/warsaw_fan_misc_bridge.c`](./native/warsaw_fan_misc_bridge.c), [`native/dsu_fand.c`](./native/dsu_fand.c), [`app/DsuFanControl/`](./app/DsuFanControl/), and [`configs/coolapk_fixes/fan/`](./configs/coolapk_fixes/fan/).
- **Built-in scheduler daemon (`muneot_sched_tune`):** [`configs/coolapk_fixes/sched/muneot_sched_tune`](./configs/coolapk_fixes/sched/muneot_sched_tune) with Snapdragon 8 Elite `8elite/` profiles.
- **False thermal lockout fix (`horae`):** Disables `horae` and remaps invalid `thermal_zone84` (`-273000`) to `thermal_zone59` in [`scripts/build_release_rom.sh`](./scripts/build_release_rom.sh) to prevent bogus `thermalLevel 18` lockouts during charging.

### 4. Connectivity, Media & Charging
- **5G SA / VoLTE & Wi-Fi:** CMCC 5G `NR_SA` carrier config fix, `dpmserviceapp` power-drain fix, and [`native/oplus_netd_stub.c`](./native/oplus_netd_stub.c) to stop 5G Wi-Fi log spam.
- **100W SuperVOOC transition:** [`native/xmchgshim.c`](./native/xmchgshim.c) triggers immediate battery uevent re-query on `PD -> PD_PPS` negotiation.
- **Audio & screen recording:** Internal-audio screen-recording soft-reboot fix, volume curve tuning, and Bluetooth A2DP/LHDC properties.

### 5. Recovery, Flashing & Companion Tools
- **Skyward Recovery v5 (dual-slot):** Patch [`configs/skyward/skyward_warsaw_os4_coloros17.patch`](./configs/skyward/skyward_warsaw_os4_coloros17.patch) and roadmap [`docs/Skyward_warsaw_OS4_适配评估与路线.md`](./docs/Skyward_warsaw_OS4_适配评估与路线.md).
- **Cross-patch `-38` fix:** [`release_scripts/META-INF/com/google/android/update-binary.first`](./release_scripts/META-INF/com/google/android/update-binary.first) clears stale `/metadata/vold/{metadata_encryption,checkpoint}` while preserving `/metadata/skyward`.
- **Flash & rollback scripts:** [`release_scripts/Windows-Flash.bat`](./release_scripts/Windows-Flash.bat), [`release_scripts/9-一键回滚原厂HyperOS.bat`](./release_scripts/9-一键回滚原厂HyperOS.bat), and [`release_scripts/tools/sparse2raw.c`](./release_scripts/tools/sparse2raw.c).
- **Companion tools:** Hardware NXP NFC static UID emulator v1.4 ([`configs/coolapk_fixes/nfc_emu/`](./configs/coolapk_fixes/nfc_emu/)), device logger ([`app/MuneotLog/`](./app/MuneotLog/)), PC toolbox ([`tools/Muneot_ADB_Toolbox.bat`](./tools/Muneot_ADB_Toolbox.bat)), and monitor ([`tools/K90U_Monitor.ps1`](./tools/K90U_Monitor.ps1), [`app/K90UMonitor/`](./app/K90UMonitor/)). Built-in browser switched to `ViaBrowser` (`mark.via`).

---

## Repository Structure

| Directory | Purpose |
| :--- | :--- |
| [`app/`](./app/) | Companion Android apps and resource overlays (`MuneotLog`, `K90UMonitor`, `DsuFanControl`, `MuneotOSAboutOverlay`, `MuneotOSAodOverlay`) |
| [`configs/`](./configs/) | Subsystem configs and fixes (`coolapk_fixes/`, `displayconfig/`, `panel/`, `skyward/`, `vbmeta/`) |
| [`docs/`](./docs/) | Build notes, status logs, Skyward porting roadmap, and release documentation |
| [`native/`](./native/) | C / C++ native bridges and stubs (touch, fan, charger, `oplus_netd_stub`, Zygisk Soter) |
| [`release_scripts/`](./release_scripts/) | PC flash script (`Windows-Flash.bat`), recovery updaters (`update-binary.{first,update}`), rollback script, and `sparse2raw` |
| [`scripts/`](./scripts/) | ROM build, recovery zip packaging, super image packing, and smali/DEX patch & verification scripts |
| [`tools/`](./tools/) | Host ADB toolbox, monitoring PowerShell script, and sanitized WeChat fingerprint devkit |

---

## Quick Build Notes

Development environment: Windows PowerShell 5.1 + WSL (`mkfs.erofs`, `zstd`, `secilc`, `python3`).

### 1. Build the NFC Emulator Standalone App (WSL)

```bash
cd configs/coolapk_fixes/nfc_emu/app
chmod +x build_apk.sh
./build_apk.sh
```

> Uses `javac`, `dx`, `aapt`, `zipalign`, `apksigner`, `keytool`, and `android-23/android.jar` (no Gradle required). Auto-generates a local keystore if `muneot_nfc_release.jks` is absent.

### 2. Apply the `oplus-services.jar` AOD Brightness Bypass Patch

```bash
python3 scripts/patch_oplus_services_aod_bypass.py
```

### 3. Build Release ROM & Recovery Packages

See [`scripts/build_release_rom.sh`](./scripts/build_release_rom.sh), [`scripts/build_recovery_zips.sh`](./scripts/build_recovery_zips.sh), and [`docs/BUILD_NOTES.md`](./docs/BUILD_NOTES.md).

---

## Feedback & Bug Reports

Please report bugs and suggestions via [GitHub Issues](https://github.com/12484649/warsaw-coloros-port/issues) (see [`CONTRIBUTING.md`](./CONTRIBUTING.md) and the [bug report template](./.github/ISSUE_TEMPLATE/bug_report.md)).

When opening a bug report, please include:
1. **Base firmware version** (e.g. HyperOS 4 `OS4.0.8.0.XHPCNXM`)
2. **Flashing method** (PC flash `Y`/`N`, or Recovery `FIRST`/`UPDATE`)
3. **Reproduction steps** (expected vs. actual behavior)
4. **Relevant logs** (`logcat` / `dmesg` / `MuneotLog`, with personal info redacted)

---

## Disclaimers

1. Flashing custom ROMs carries a risk of data loss or bricking. Back up your data and critical partitions (`modemst1/2`, `fsg`, `fsc`, `persist`) before proceeding, and **never relock the Bootloader**.
2. Skyward Recovery patches and flashing scripts are strictly for Redmi K90 Ultra (`warsaw`) with matching firmware.
3. The NFC UID emulator only supports **unencrypted 4-byte / 7-byte static UID access cards** (not encrypted sectors, transit cards, or bank cards).

---

## Credits & Upstream References

- **Technical support (Coolapk):** `@SakiA梦`, `@gxyyy`
- **LineageOS 24.0 / Android 17 `warsaw` trees** by [lrqtech](https://github.com/lrqtech):
  - [android_device_xiaomi_warsaw_lineage24](https://github.com/lrqtech/android_device_xiaomi_warsaw_lineage24)
  - [android_vendor_xiaomi_warsaw_lineage24](https://github.com/lrqtech/android_vendor_xiaomi_warsaw_lineage24)
  - [android_kernel_xiaomi_warsaw_lineage24](https://github.com/lrqtech/android_kernel_xiaomi_warsaw_lineage24)
- **Xiaomi official kernel source:** [MiCode/Xiaomi_Kernel_OpenSource](https://github.com/MiCode/Xiaomi_Kernel_OpenSource) (`warsaw-w-oss`)
- **Donor reference:** OnePlus Ace 6 (`PLQ110`) ColorOS `17.0.1.200(CN01)`

---

## License

Original code, scripts, patches, and documentation in this repository are licensed under the [MIT License](./LICENSE).
