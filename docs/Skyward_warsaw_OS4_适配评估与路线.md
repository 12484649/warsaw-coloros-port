# Skyward (`kirklin/skyward`) 适配 Redmi K90 Ultra (`warsaw`) OS4.0.8.0 + ColorOS 17 差距与路线

- **上游仓库**：`https://github.com/kirklin/skyward`（Rust，AGPL-3.0-or-later）
- **参考 TWRP 树**：`https://github.com/lingqiqi5211/twrp_device_xiaomi_sm8750_sm8850`（确认 `warsaw` 为 NXP eSE Weaver + `kiwi_v2` WLAN）
- **当前阶段**：只读源码审计已完成，待搭建 Rust/NDK 环境做独立实验线 bring-up（**不阻塞当前 `FIRST`/`UPDATE` 双包交付**）。

## 1. 上游基线 vs 我们当前基线

| 维度 | 上游 `skyward/devices/warsaw.toml` | 当前 MuneotOS V2.0.0 (`warsaw`) |
| --- | --- | --- |
| 原厂底包版本 | `OS3.0.309.0.WHPCNXM` (Android 16) | `OS4.0.8.0.XHPCNXM` (HyperOS 4) |
| `recovery.img` SHA-256 | `b0e79e0e71706d58c8fbb2a7a6bff35f40fc3f8bfa624c8f532a673a81020104` | `600a181d79c95d7155b9241fae15263586af7b527da2e6403c56f1d9834217d3`（100 MiB, v4, AVB footer） |
| 触摸驱动 | `goodix_core`, `enable_touch_raw=0` | 同款硬件，待实测确认 |
| WLAN | `rfkill` + `qca_cld3_kiwi_v2` | 同款硬件，待实测确认 |
| 系统版本属性 | `ro.mi.os.version.incremental` | ColorOS 17 下需核对是否为空，必要时改读 `ro.build.display.id.show` |

## 2. 加密与解密链路审计结论（来自 GPT/Codex 源码核查）

- **`skyward-crypto` 现有代码已具备基础能力**：
  - `encryption.rs:33–40`、`fscrypt.rs:91–92` 已识别 `wrappedkey_v0` 与 metadata encryption。
  - `locksettings.rs:9–28,45–58` 读取标准 AOSP `sp-handle`。
  - `weaver.rs:16–29,70–121` 支持 AIDL Weaver v1/v2。
  - `user.rs:24–44,247–255` 支持 v1 Weaver slot 记录与 v3 credential protector。
  - `phone.rs:18–45`、`keys.rs:37–61`、`secure.rs:170–212,257–293` 会按本机 init/VINTF 自动发现并拉起 QTI KeyMint、Gatekeeper、`qseecomd`、NXP Weaver（`nxp-nci` → eSE HAL → OMAPI）。
- **必须提前关注的 3 个缺口**：
  1. **eSE/ADSP 启动门控**：参考 `twrp_warsaw` 的 `init.recovery.sm8750.rc:88–105,141–148`，在启动 eSE HAL 前需先挂载 modem-firmware / persist 并等待 ADSP 就绪，否则早期启动必失败。
  2. **`mifs` 文件系统分支**：实机 `fstab.qcom` 同时列出 `f2fs` 与 `mifs`；`skyward` 的 `data.rs:96–108` 与 `fsck.rs:51–52` 目前只处理 `f2fs`，若实际为 `mifs` 需补显式识别与检查。
  3. **ColorOS 17 合成密码实测验证**：目前**没有**证据表明 ColorOS 17 改写了 `sp-handle` 格式，因此应**先跑起来抓实测日志**（先验 DE 挂载，再验有 PIN 的 CE 解锁），确认失败点再改 Rust 代码。StrongBox 与 MiTEE 守护进程不在 Skyward 默认启动图中，仅当实机 HAL 日志明确报错时再补依赖。

## 3. 构建与实验验证步骤（独立分支，绝不直接替换稳定 REC）

1. 在 `devices/warsaw.toml` 将 `[stock]` 更新为 `OS4.0.8.0.XHPCNXM` 与本地 `recovery.img` SHA-256 `600a181d79c95d7155b9241fae15263586af7b527da2e6403c56f1d9834217d3`。
2. 安装 **Rust 1.100**、**Android NDK r29**、**`cargo-ndk` 4.1.2**（当前 WSL 尚未安装 `rustc`/`cargo`）。
3. 按上游 `.github/workflows/build.yml` 构建：
   ```sh
   cargo ndk -t arm64-v8a --platform 30 build --release -p skyward
   RUSTFLAGS="-C target-feature=+crt-static" cargo ndk -t arm64-v8a --platform 30 build --release -p skyward-system-init --target-dir target/system-init
   cargo build --release -p skyward-pack
   target/release/skyward-pack recovery \
     --stock /mnt/e/museeee/Warsaw_ColorOS17_V1_Flash/images/recovery.img \
     --binary target/aarch64-linux-android/release/skyward \
     --system-init target/system-init/aarch64-linux-android/release/system-init \
     --config devices/warsaw.toml \
     --font resources/fonts/MiSansVF.ttf \
     --mono resources/fonts/KirkMono-Regular.ttf \
     --mono-license resources/fonts/KirkMono-OFL.txt \
     --out target/skyward-warsaw-os4.img
   ```
4. 先用 `fastboot boot` 或仅刷单槽测试（提前留存原厂 `recovery.img` 兜底），依次验证：屏幕/触控 → 振动/Wi-Fi → `adb sideload` 与 `exFAT OTG` → DE 挂载 → ColorOS 17 有 PIN 状态下的 CE 解密 → 实测 `MuneotOS-warsaw-V2.0.0-UPDATE.zip` 流式刷写。
