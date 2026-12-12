# warsaw-coloros-port

把一加 Ace 6 的 ColorOS 移植到红米 K90 Ultra（代号 `warsaw`），通过 DSU 测试，不动原厂 HyperOS 系统。

## 设备对比

| | 目标机 | 捐赠机 |
|---|---|---|
| 设备 | 红米 K90 Ultra（`warsaw`，M332BF） | 一加 Ace 6（`PLQ110`） |
| 芯片 | 骁龙 8 Elite（SM8750） | 骁龙 8 Elite（SM8750） |
| 原厂系统 | HyperOS 4 / Android 17（OS4.0.11.0.XHPCNXM） | ColorOS 17.0.1.200 / Android 17 |
| 屏幕 | 6.83 英寸 1280×2772 165Hz | 6.83 英寸 1272×2800 165Hz |
| 电池 | 8550mAh，100W 充电 | 7800mAh，120W 充电 |

## 移植策略

- **只换系统层。** 保留 warsaw 的 boot / init_boot / vendor_boot / dtbo / vendor / odm / modem 及全部固件分区，绝对不刷捐赠机的 xbl/abl/tz/hyp/modem/dsp 等分区。
- **用 DSU 测试**（Dynamic System Updates）：临时逻辑分区 + 沙箱 userdata，重启即回 HyperOS，原系统和数据不受影响。
- 多分区 DSU：`system` + `system_ext` + `product` 分别作为 DSU 分区安装（捐赠机的 system_ext/product 保持原样不修改）。
- 捐赠机的 `my_*` 分区（my_stock、my_product、my_region 等）在 warsaw 的 fstab 里没有挂载点，所以把它们的内容嵌入重建的 system 镜像。
- 救砖底线：可线刷的官改包保存在电脑上。

## 已知硬件适配难题

- 散热风扇：warsaw 的风扇驱动在内核/设备树里（`/sys/firmware/devicetree/base/soc/xiaomi_fan/`），但 HyperOS 的风扇控制界面和服务在 ColorOS 里不存在，需要自写风扇控制服务。
- 超声波指纹、相机、D2 独显芯片、Bose 调音、充电协议与 8550mAh 电量校准。
- 嵌入的 `my_*` 路径的 SELinux 上下文；缺失的欧加 HAL 服务。

## 进度

- [x] 阶段 0：设备信息采集（Android 17、槽位 _a、DSU 前置条件确认：Treble、动态分区、gsi_tool、/data 可用约 151GB）
- [x] 捐赠机全量包下载并校验 MD5（`fb2483582de5a67d44598b85adc498b4`）
- [x] 从 payload.bin 提取系统层分区
- [ ] 构建 DSU 镜像组（重建 system 并嵌入 my_*）
- [ ] 首次 DSU 开机测试
- [ ] 硬件适配

## 状态

开发中，先保持私密；可用后再开源。

## 上游参考

红米 K90 Ultra（warsaw）设备树三件套（LineageOS 24.0 / Android 17），由 lrqtech 开源：

- 设备树：[android_device_xiaomi_warsaw_lineage24](https://github.com/lrqtech/android_device_xiaomi_warsaw_lineage24)
- Vendor：[android_vendor_xiaomi_warsaw_lineage24](https://github.com/lrqtech/android_vendor_xiaomi_warsaw_lineage24)
- 内核：[android_kernel_xiaomi_warsaw_lineage24](https://github.com/lrqtech/android_kernel_xiaomi_warsaw_lineage24)

参考用途：风扇控制实现（其设置中已集成手动风扇控制）、warsaw SELinux 策略与文件上下文、vendor 专有文件清单。

官方内核开源：[MiCode/Xiaomi_Kernel_OpenSource](https://github.com/MiCode/Xiaomi_Kernel_OpenSource)，warsaw 分支为 `warsaw-w-oss`。

捐赠机固件：OnePlus Ace 6（PLQ110）ColorOS 17.0.1.200 全量 OTA 包。
relay test
