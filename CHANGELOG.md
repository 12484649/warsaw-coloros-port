# Changelog

All notable changes to **MuneotOS (`warsaw-coloros-port`)** are documented in this file.
Format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

---

## [v2.0.0] - 2026-12-21

Major public release of **MuneotOS V2.0.0** — ColorOS `17.0.1.200` (Android 17 / SDK 37) ported from OnePlus Ace 6 (`PLQ110`) to Redmi K90 Ultra (`warsaw`, `SM8750`) on stock HyperOS 4 `OS4.0.8.0.XHPCNXM` vendor / odm / kernel `6.6.118` (43 low-level alignments, 32 fixes in total). See [`README.md`](./README.md) / [`README.zh-CN.md`](./README.zh-CN.md) and the GitHub `v2.0.0` Release notes for full details and SHA-256 verification values.

### Partitions & Flashing
- Pure-`super` Virtual A/B architecture keeping stock `warsaw` boot/vendor/odm/modem/kernel intact with embedded `my_*` partitions.
- Dual-slot **Skyward Recovery v5** (`recovery_a` + `recovery_b`) integrated into PC flash (`Windows-Flash.bat` `Y`/`N`), `FIRST.zip`, and `UPDATE.zip`.
- Fixed cross-patch `-38` wipe/decryption failure by clearing stale `/metadata/vold/{metadata_encryption,checkpoint}` while preserving `/metadata/skyward`.
- Default public release packages remain clean and non-root; unsigned `vbmeta flags=3` resolves fastboot stalls in `Y` mode.

### Standby & SELinux
- Maintained `SELinux Enforcing` and `Widevine L1` across all custom bridges and overlays.
- Resolved `dpmserviceapp` abnormal standby power drain and added required `system_ext_sepolicy.cil` rules for fan/charger/display bridges.
- Fixed `/system/system_ext` and `/system/product` symlink SELinux xattrs so framework ext libraries load properly.

### Display & AOD
- Recalibrated brightness table (`max="8191" min="2"`) and patched `OplusDisplayBrightnessExponentModel.getBacklightFromBrightness(F)F` to fix low-light auto-brightness and AOD bypass.
- Enabled AOD / panoramic AOD brightness (`ro.oplus.display.aod.brightness=1600`, `IDisplayPanelFeature` feature `217 -> 0x0E`), double-tap & raise to wake, and 165Hz touch bridge.
- Fixed cold-start app flicker by stripping 4 incompatible display features while keeping fan & panoramic AOD intact; calibrated Fluid Cloud punch-hole coordinates.

### Performance, Thermal & Charging
- Built-in `muneot_sched_tune` scheduler daemon with Snapdragon 8 Elite (`8elite`) profiles (newline fix, `oneshot`, `cpu6/core_ctl` loop).
- Fixed false charging over-temperature lockouts (`thermalLevel 18`) by disabling `horae` and remapping `thermal_zone84` (`-273000`) to `thermal_zone59`.
- Native 100W SuperVOOC transition via `xmchgshim` uevent refresh and full 8550mAh battery reporting.
- Integrated ColorOS native active cooling fan AIDL bridge (`IOplusMisc/default`) with screen-off manual keep-spinning support.

### Connectivity & Media
- Fixed CMCC 5G `NR_SA` drops (removed conflicting `1435_CableWireless`, added `fiveg_visible=1` & VoLTE/SA props).
- Eliminated 5G Wi-Fi log spam via Ace 6 HAL cleanup and minimal `liboplusNetd.so` stub (`native/oplus_netd_stub.c`).
- Fixed screen-recording internal-audio soft reboot (`libaudiopolicy.so` V6 ABI), tuned volume curves, and enabled Bluetooth A2DP/LHDC properties.

### Biometrics & Built-in Apps
- Fixed ultrasonic in-display fingerprint enroll/unlock (`FOD iconlocation=690`), 2D face unlock (`IFace/default` v4), and **rootless WeChat Soter fingerprint payment**.
- Completed 7-lens `MiuiCamera` port (`PROP_VALUE_MAX` truncation fix) and fixed About Phone processor display to show `SM8750`.
- Debloated unused apps, kept `com.oplus.keyboard`, built in `ViaBrowser` (`mark.via`), restored `FileManager`, added `MuneotLog`, and released standalone hardware NXP NFC static UID emulator v1.4.

---

## Earlier Git-Verified Milestones

- **v1.6.4** (`2026-12-15`, `d324d9a`): Fixed rootless WeChat Soter fingerprint payment.
- **v1.6.3** (`2026-12-15`, `470ca76`): Fixed CMCC 5G `NR_SA`, 5G Wi-Fi log spam, and native 100W SuperVOOC transition.
- **V1 final** (`2026-12-13`, `2e33ddc`): Fixed `dpmserviceapp` power drain, aligned Redmi K90 Ultra model info, clean stock `boot`/`init_boot`, and added `K90UMonitor` v2.0.
