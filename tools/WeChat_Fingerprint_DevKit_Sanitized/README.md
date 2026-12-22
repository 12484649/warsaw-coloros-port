# 免 Root 微信 Soter 指纹支付开发者参考包

适用目标：在小米/红米 MITEE 硬件上制作跨品牌移植 ROM，例如 ColorOS 供体与目标机型原厂 vendor 的组合，在免 Root、`SELinux = Enforcing` 的前提下恢复设备自身原厂 Soter 硬件支付兼容性。这里的“免 Root”指最终应用运行不依赖 Root 或注入模块；ROM 集成仍需开发者离线完成。

本包是通用源码与工程指南，不是可刷镜像，也不是任意机型支付成功的保证。只恢复设备自身官方能力，不绕过风控、不伪造硬件认证、不提供厂商闭源 APK、密钥或签名材料，不关闭 SELinux 或削弱签名/完整性验证。遇到缺少合法信任链、权限或签名材料的情况，应停止集成并明确记录阻塞。

```text
+--------------------------------------------------------------+
| 1. 微信应用进程：ApplicationInfo.packageName == com.tencent.mm |
|    hookBindApplication -> 仅本进程对齐五个官方 Build 字段        |
|    SDK_INT 不变；不写全局属性；包含同包子进程                    |
+-------------------------------+------------------------------+
                                | 官方 Soter API / Binder
+-------------------------------v------------------------------+
| 2. 目标官方 SoterService -> vendor Soter HAL -> soterd -> MITEE |
|    保留官方 APK 签名，移除供体同包冲突，核查 init/VINTF/权限     |
+-------------------------------+------------------------------+
                                | 每个工件必须一致且受信
+-------------------------------v------------------------------+
| 3. ART / fs-verity / BuildManifest / v4 idsig / 分区验证        |
|    修改内容 -> 更新受影响元数据 -> 验签与回读 -> 授权真机验收   |
+--------------------------------------------------------------+
```

Step 1 — 确认适配基线。合法取得目标机型官方原厂包与供体源码/工件的使用权，离线保留只读原件，在开发者自己的候选工作区操作。确认原厂指纹、MITEE 与 Soter 能力确实存在，核查 vendor ABI、VINTF、init 与 SELinux。由官方 `build.prop` 填写 [设备配置模板](examples/device_profile.example.json)，五字段来自同一目标原厂版本。模板不包含设备唯一标识。

Step 2 — 准备官方服务。离线解析官方包的 payload 或分区镜像，提取目标的 `SoterService.apk`，用 SDK `apksigner verify --print-certs` 验签，并以可信官方来源比对包名、版本与公开证书摘要。不同品牌的 `com.tencent.soter.soterserver` 不能直接覆盖或并存；从候选 ROM 中移除供体 `/system_ext/app/SoterService/SoterService.apk`，将未改签原件置于 `/product/app/SoterService/SoterService.apk`。文件 `0644`、`uid=0/gid=0`、`u:object_r:system_file:s0`；目录 `0755`。核查依赖与原有数据分区更新包的签名兼容性，不能用清数据代替修正来源。细节见 [移植指南](docs/ARCHITECTURE_AND_PORTING_GUIDE.md)。

Step 3 — 对候选 smali 做局部对齐。反汇编自己有权处理的 `oplus-framework.jar` 中包含目标类的完整 DEX。工具只接受具有实例方法 `hookBindApplication(ApplicationInfo)` 的目标类，输入版本须人工审查；不会按旧设备的硬编码摘要放行。下列参数全部要替换为目标官方值，路径均为开发者工作区相对示例：

```sh
PYTHONDONTWRITEBYTECODE=1 python3 scripts/patch_wechat_identity_smali.py \
  --input-smali work/OplusActivityThreadExtImpl.smali \
  --output-smali work/OplusActivityThreadExtImpl.patched.smali \
  --manufacturer YOUR_STOCK_MANUFACTURER --model YOUR_MODEL_CODE \
  --release YOUR_STOCK_RELEASE --incremental YOUR_STOCK_INCREMENTAL \
  --display YOUR_STOCK_DISPLAY_ID
PYTHONDONTWRITEBYTECODE=1 python3 scripts/verify_patched_smali.py \
  --input-smali work/OplusActivityThreadExtImpl.patched.smali \
  --original-smali work/OplusActivityThreadExtImpl.smali
```

输出必须不存在。二次运行在已补丁输入上会拒绝注入，已有输出也拒绝覆盖。脚本仅用 Python 标准库和包内校验器，不依赖原参考仓库。配置模板通过五个 CLI 参数传入，不自动加载 JSON。它只生成文本，不负责重建 JAR、签名、生成镜像或操作设备。

Step 4 — 离线集成与完整性验证。用自己的合法构建链重建完整目标 DEX，保持其他 DEX 与 JAR 成员不变；做反汇编回读、类/方法集合比较、寄存器类型校验和 DEX 对齐验证。按实际依赖处理旧 ART 预编译文件，并重建受影响的 `.fsv_meta`、BuildManifest 内容、APK 签名和 v4 `.idsig`；同时完成分区 AVB 信任链。保留安全校验，缺少受信签名能力时停止。不能照抄旧镜像偏移、容量、inode 或摘要。

Step 5 — 分级验收。先在包根目录运行独立宿主测试：

```sh
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s tests -v
bash -n scripts/diagnose_soter_readonly.sh
```

真机环节由开发者另行取得机主明确授权。本次整理未执行任何设备命令；诊断脚本只供开发者后续在自己的单台已授权 USB 设备上运行，不枚举或打印连接标识，不采集全量日志、不修改系统状态：

```sh
bash scripts/diagnose_soter_readonly.sh \
  --stock-apk inputs/official/SoterService.apk \
  --apksigner apksigner \
  --service-action YOUR_STOCK_MANIFEST_ACTION
```

诊断需要 adb；证书核查另需 Python 3 与 SDK apksigner。`--service-action` 来自原厂 manifest，不要照用占位符。脚本只输出固定状态项与两条允许的系统 APK 路径。它通过已注册 APK 的内容摘要与经验签的官方输入逐字节同一性，绑定公开签名证书 SHA-256；不会把 dumpsys 的短签名哈希冒充证书摘要。未提供官方输入、工具缺失、多签名、路径不同或内容不匹配均为 UNKNOWN，需本地调查；不复制设备 APK。组件查询只覆盖指定动作、主用户，不证明全部进程可绑定。

`KEYCHAIN_OK` 需要在单独授权的功能测试中确认进程、服务调用、密钥生成与签名链通过；只读脚本本身不能给出该结论。`REAL_PAYMENT_CONFIRMED` 还要求机主在真实场景实测小额指纹支付并确认实际扣款；不在外发资料中记录账户、商户或交易内容。

| 现象 | 优先核查 | 安全处理方向 |
| --- | --- | --- |
| 同包不同签冲突、服务扫描异常 | 供体与目标 APK、数据分区更新包来源 | 候选镜像仅保留目标官方包，保持签名验证 |
| 系统组件异常、其他应用身份漂移 | 是否全局修改属性或在 zygote 执行 helper | 只在微信 bind 时按精确 packageName 对齐 |
| 微信子进程遗漏或相似包被命中 | 是否使用进程名或 startsWith | 使用 ApplicationInfo.packageName 的 String.equals |
| 新 JAR 未生效、启动异常 | 旧 oat/odex/vdex/art 与 boot classpath | 在候选构建中重建受影响 ART 工件，回读核对 |
| verity/清单校验异常 | .fsv_meta、BuildManifest、签名、idsig 是否同源 | 重建受影响链并使用合法受信签名验证 |
| soterd 未运行、HAL 不可见 | VINTF、init 定义、boot_completed 启动链、依赖 | 对照目标原厂定义修复移植集成，保持 Enforcing |
| helper 运行却字段未改变 | Log.w、反射限制、final 字段、执行时机 | 标为 FAILED/UNKNOWN，做授权运行时验证 |
| 能生成密钥但支付未验证 | 只有 API/服务成功，尚无付款确认 | 记 KEYCHAIN_OK，真实支付仍为 UNTESTED |

包内文件：本说明、[移植指南](docs/ARCHITECTURE_AND_PORTING_GUIDE.md)、[补丁工具](scripts/patch_wechat_identity_smali.py)、[独立校验器](scripts/verify_patched_smali.py)、[只读诊断脚本](scripts/diagnose_soter_readonly.sh)、[配置模板](examples/device_profile.example.json)、[独立测试](tests/test_devkit.py)。不包含任何厂商二进制或签名材料。
