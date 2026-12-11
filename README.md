# warsaw-coloros-port

Porting ColorOS from OnePlus Ace 6 to Redmi K90 Ultra (codename `warsaw`), tested via DSU so the stock HyperOS install stays untouched.

## Devices

| | Target | Donor |
|---|---|---|
| Device | Redmi K90 Ultra (`warsaw`, M332BF) | OnePlus Ace 6 (`PLQ110`) |
| SoC | Snapdragon 8 Elite (SM8750) | Snapdragon 8 Elite (SM8750) |
| Stock OS | HyperOS 4 / Android 17 (OS4.0.11.0.XHPCNXM) | ColorOS 17.0.1.200 / Android 17 |
| Display | 6.83" 1280x2772 165Hz | 6.83" 1272x2800 165Hz |
| Battery | 8550mAh, 100W | 7800mAh, 120W |

## Strategy

- **Only replace the system layer.** Keep warsaw boot / init_boot / vendor_boot / dtbo / vendor / odm / modem and all firmware partitions. Never flash donor xbl/abl/tz/hyp/modem/dsp etc.
- **Test with DSU** (Dynamic System Updates): temporary logical partitions + sandbox userdata; reboot returns to HyperOS, stock system and data untouched.
- Multi-partition DSU: `system` + `system_ext` + `product` as separate DSU partitions (donor system_ext/product kept byte-identical).
- Donor `my_*` partitions (my_stock, my_product, my_region, ...) have no fstab entries on warsaw, so their contents are embedded into the rebuilt system image.
- Rescue baseline: flashable modified stock ROM (fastboot package) kept on the PC.

## Known hardware gaps to solve

- Cooling fan: warsaw fan driver exists in kernel/DT (`/sys/firmware/devicetree/base/soc/xiaomi_fan/`), but HyperOS fan control UI/service will be gone; needs a custom control service.
- Ultrasonic fingerprint, camera, D2 display chip, Bose tuning, charging protocol / 8550mAh calibration.
- SELinux contexts for embedded `my_*` paths; missing oplus HAL services.

## Progress

- [x] Stage 0: device info collected (Android 17, slot _a, DSU prerequisites verified: Treble, dynamic partitions, gsi_tool, ~151GB free on /data)
- [x] Donor full package downloaded and MD5-verified (`fb2483582de5a67d44598b85adc498b4`)
- [x] System-layer partitions extracted from payload.bin
- [ ] DSU image set built (rebuilt system with embedded my_*)
- [ ] First DSU boot test
- [ ] Hardware adaptation

## Status

Private while work in progress; will open-source when usable.
