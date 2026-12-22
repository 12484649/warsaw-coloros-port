# 架构、移植流程与证据边界

本指南只描述合法恢复目标设备原厂 MITEE/Soter 的兼容性。五字段对齐用于应用内选择该硬件的官方接口，不更改硬件证明，不改变安全判定结果；官方服务、TEE 和服务器仍自行决定是否接受请求。供体系统与目标 vendor 的组合需要逐版本适配，不能通过品牌字符串保证任何支付资格。

## 第一层：单包局部环境对齐

入口为 `android.app.OplusActivityThreadExtImpl.hookBindApplication(ApplicationInfo)`。须在目标供体中确认 ActivityThread 确实调用该入口，且调用发生在微信读取 Build 字段之前。参数可能为空，必须先做空值判断。

精确比较 `ApplicationInfo.packageName.equals("com.tencent.mm")`。同包子进程仍共享该 packageName，因此可覆盖微信子进程；不要比较带冒号的进程名，不使用 `startsWith`。相似包名不应获得兼容调整。helper 必须在应用 bind 后仅作用于该应用进程，不能从 zygote、system_server 或其他应用公共初始化路径无条件调用。Build 是进程内静态状态，同进程其他代码也可能看到变化，应确认目标实际进程隔离情况。

全局修改 `ro.product.*` 会把供体系统组件、厂商框架及所有应用放到与其真实运行接口不一致的环境，可能破坏组件分支与兼容性。本包不写全局属性，只在明确的单包调用路径中写五个字符串，`SDK_INT` 保持实际运行框架值，避免把 API 能力声明误降到原厂旧版本。

| 字段 | 正确 owner | 官方来源 |
| --- | --- | --- |
| MANUFACTURER | android.os.Build | ro.product.manufacturer |
| MODEL | android.os.Build | ro.product.model |
| RELEASE | android.os.Build.VERSION | ro.build.version.release |
| INCREMENTAL | android.os.Build.VERSION | ro.build.version.incremental |
| DISPLAY | android.os.Build | ro.build.display.id |

特别注意 DISPLAY 属于 Build，不属于 Build.VERSION。应在目标实际 framework DEX 中核实 owner、字段名与 String 类型。CLI 对值采用保守的可打印字符集，拒绝路径、转义或指令注入；遇到不支持字符应先审查官方值，不能随意改值。

历史对照是 **1-field FAIL / 5-field PASS**，没有五字段逐一消融，不能声称每一个字段独立必要。历史成功路径包含局部模块实验；旧免 Root smali 构建工具把反射 final 字段可写性、设备运行时五字段效果、boot classpath/ART 一致性与真实支付列为待验。不能把历史模块支付成功直接当成本包生成的免 Root 工件已验证。本包只以 synthetic 输入验证文本结构，所有目标机型运行时结果为 UNTESTED。

注入结构：

```text
实例 hookBindApplication(p1: ApplicationInfo)
  invoke-static/range {p1 .. p1} -> wxDevkitApply
  原有指令与参数声明逐字保留

wxDevkitApply (.locals 2)
  null guard -> packageName -> String.equals -> false 返回
  true -> wxDevkitSetFive

wxDevkitSetFive (.locals 3)
  五组 const-class / 字段名 / 官方值 -> wxDevkitSetField

wxDevkitSetField (.locals 2，三个参数独占 p0/p1/p2)
  getDeclaredField -> setAccessible(true) -> Field.set(null, value)
  ReflectiveOperationException / SecurityException
    -> move-exception v0 -> Log.w(tag, p1, v0)
```

range 调用避免原方法局部寄存器较多时 p1 超出普通 invoke 的短寄存器范围。setter 的 `.locals 2` 对应总共五个寄存器，p1 是字段名，不能被临时 StringBuilder 或异常对象覆盖。`Log.w(String,String,Throwable)` 保留字段与异常可见性；不打印字段值、不静默吞异常、不把继续运行当作五字段成功。不能捕获并掩盖所有 VM 错误。异常记录只供开发者本地受控排查，不能直接外发原始日志。

工具拒绝重复注入与覆盖输出。独立校验器逐条检查 scope 控制流、空值判断、精确 equality、owner、五字段调用、参数和异常处理；可通过 `--original-smali` 检查移除新增调用与 helper 后的原文完全保留。它不是通用 smali/DEX 验证器：尚需目标版本汇编、反汇编回读和 ART 验证。来源结构不符应停止适配，不用降低检查来猜测兼容。

## 第二层：官方 SoterService、soterd 与 MITEE

在已观察的供体/目标组合中，供体 `/system_ext/app/SoterService/SoterService.apk` 和目标官方服务使用相同包名 `com.tencent.soter.soterserver`，但证书不同。必须在离线候选 ROM 中删除供体这一冲突项，不能靠同包升级、并存或重签目标 APK 处理。其他版本的实际冲突路径须重新枚举，不可按目录名推定证书一致。

从目标机型、对应 vendor 版本的官方原厂包合法提取原件：识别官方容器，离线解析 payload/分区，必要时只读解包 product，然后提取 `app/SoterService/SoterService.apk`。验证官方来源、包名、版本、证书链、所需权限、uses-library 与 persistent 属性。保持字节不变放入候选 `/product/app/SoterService/`。文件 `0644`、`uid=0/gid=0`、`u:object_r:system_file:s0`；目录 `0755`，所有元数据从最终镜像回读确认。证书摘要只能用于比对公开身份，不能代替可靠的官方包来源。

核查目标原厂服务要求的共享库、签名权限、系统权限及 manifest 声明。不要把普通 app 自动提升为 priv-app，不放宽签名权限以容纳供体。历史路线还恢复过 IFAAService 与 MipayService，但没有分别证明三者对微信路径的独立必要性；不能宣称所有移植都必须引入三件套。

vendor 侧要核对 `vendor.xiaomi.hardware.soterservice@1.0` 的实际 VINTF transport、版本、接口与 instance；只看到名字不等于能成功调用。保留目标官方 `soterd`、依赖、TEE 组件、文件标签及最小必要的原厂策略，不能用其他机型的 vendor/TEE 替换或放开 SELinux。

沿原厂 init 配置检查 `service soterd` 的真实服务名、可执行文件、class、user/group、disabled/oneshot 等属性，以及 `on property:sys.boot_completed=1` 触发是否最终启动该服务。如果原厂采用不同服务名/触发器，应记录为适配项，不机械添加通用 `start` 规则。VINTF 声明存在、服务进程运行、HAL 注册、Binder 可调用、TEE 成功各是独立验收项。只读脚本不能证明 boot_completed 触发器来源，须离线对照 init 定义。

## 第三层：Android 15/16/17 完整性与 ART

以下是跨版本检查清单，具体策略取决于内核、ART 和 OEM 实现，不能宣称这三个版本或所有 ROM 都使用同一组文件。

1. **DEX/JAR**：只替换含目标类的完整 DEX，其他 DEX、MANIFEST 与 ZIP 元数据按原工件保留。反汇编回读确认类集合不变，无删除方法；仅目标类增加三个 helper，其他类语义不变。核对日志调用寄存器与参数类型。保持原压缩布局并检查未压缩 DEX 的至少四字节对齐及目标运行时的额外对齐要求。
2. **ART**：修改 JAR 或删换 APK 后，不可沿用不匹配的 `oat/arm64/*.{odex,vdex,art}`。检查其他架构、邻接预编译目录、boot image/boot classpath 中该 JAR 的所有依赖。只在候选构建中移除确定失效的对应工件或按目标构建规则重编译；boot image 可能连带依赖，不能只删一个文件假定能自愈。重新生成时保留目标校验与标签，不全局清空设备数据或 ART 缓存。本包不执行这些操作。
3. **fs-verity sidecar**：内容变化后，其 `.fsv_meta` 中 descriptor、Merkle 信息及所需签名必须由目标受信流程重建。旧 sidecar 不再证明新内容正确；不删除校验配置来掩盖不一致。注意 ART 工件也可能有自己的 sidecar。
4. **OEM BuildManifest**：检查各分区 `BuildManifest*.apk` 的 `assets/build_manifest.pb` 等实际格式与覆盖范围。更新覆盖修改文件的摘要/descriptor；删除被覆盖文件时按原厂格式同步清单。若某个被删 APK 完全不在清单中且所有被覆盖内容不变，清单可以不变，但须验证并记录覆盖检查。旧镜像实验曾发现供体 Soter APK 没有命中 system_ext 清单，这只是该候选的观察，不是通用豁免。
5. **APK/v4 与信任链**：清单 APK 内容变更后，必须用构建者有权使用且该 ROM 接受的签名链重新签署，重新生成与最终 APK 配套的 `.idsig`，验证 v2/v3 与 v4；需要的清单自身 sidecar 也须按目标规则重建。v4 基于 APK 全字节 Merkle 树，依赖配套 v2 或 v3 签名，外置 `.idsig` 不是可复用的通用证书。[AOSP v4 规范](https://source.android.com/docs/security/features/apksigning/v4)。OEM 清单签名、fs-verity 与 AVB 是不同层，不能用通过其中一层代替其余层。没有受信签名能力就将集成判为阻塞，不改写信任根来绕过要求。
6. **最终镜像回读**：校验 namespace、文件集合、内容、uid/gid/mode、标签、sidecar、清单与 idsig 配对。旧 EROFS 追加 idsig 实验依赖特定 compact inode、布局、容量与校验和，不可作为通用工具直接移用。本包不提供固定偏移补丁或镜像构建脚本。

## 验收分级

| 状态 | 含义与边界 |
| --- | --- |
| CONFIRMED | 有对应范围的直接证据；本包宿主测试只能确认 synthetic 文本行为 |
| INFERRED | 从源码/历史实现推导的移植机制，尚无当前目标运行时证据 |
| UNTESTED | 当前目标未做运行时、真实付款或完整集成验证 |
| FAILED | 对照中实际失败；历史 1-field 实验属于此类，不隐去 |
| OBSOLETE | 已被替代的版本专属构建假设，不能拿来作为当前授权或配置 |
| UNKNOWN | 档案不可访问、权限不足、工具缺失或证据不足，不能改写成 PASS |
| KEYCHAIN_OK | 授权测试已证明进程/服务/密钥生成及签名链通过，仍不是付款证明 |
| REAL_PAYMENT_CONFIRMED | 机主在当前版本确认真实小额指纹付款及实际扣款 |

历史资料记载一次真实支付成功；后续复现明确未再次实测支付，只能视为 KEYCHAIN_OK。该历史区别不能覆盖当前目标的 UNTESTED。静态 PASS、soterd 运行、HAL 名称出现、API 返回成功都不能单独推出 REAL_PAYMENT_CONFIRMED。不要把支付日志、账户或设备标识加入验收回执。

## 脱敏证据索引

此包不复制历史源码、旧设备值或专有工件；按机制重新编写工具。已只读审查下列仓库文件。原档案当前未挂载，故这里只确认仓库记录的内容，不声明本次重验档案或设备；为外发脱敏仅保留原档案相对尾路径和报告名，绝对路径绑定由持有者私下保管。

| 机制/边界 | 仓库证据 | 原档案相对路径尾部或定位锚点 |
| --- | --- | --- |
| 历史签名冲突与恢复路径 | docs/research/wechat-fingerprint-payment.md；tools/rootless_c17/r79/payment_core3.py | reports/45_soter_signature_collision.md；reports/49_payment_restore_bundle_manifest.md；candidate_payment_restore/CORE3_MINIMAL/product/app |
| 五字段与历史验证范围 | docs/research/wechat-fingerprint-payment.md | reports/96_s5_s6_v1_v3_results.md；reports/101_soter_model_key_remote_cert.md；reports/WECHAT_PAYMENT_SUCCESS_BASELINE.md；reports/210_p6_wechat_fingerprint_reproduced.md |
| 精确 scope、owner、异常可见性 | tools/rootless_c17/r69/wechat/patch_wechat_identity.py；tests/test_rootless_c17_r69_wechat.py | 通过上述研究文档关联的局部 scope 源码及报告定位；免 Root 候选以仓库源码为直接证据，档案映射 UNKNOWN |
| 完整 DEX 回读、寄存器与 JAR 布局 | tools/rootless_c17/r69/wechat/build_framework_identity.py；tools/rootless_c17/r69/wechat/verify_identity_artifact.py | 免 Root 候选的直接证据为仓库脚本，不补写未经复核的档案映射 |
| 删除项清单覆盖检查 | tools/rootless_c17/r89/build_payment_images.py | 候选集成脚本为直接证据，档案映射 UNKNOWN |
| idsig 更新与配对验证 | tools/rootless_c17/r90/append_erofs_idsig.py | 候选实验脚本为直接证据，档案映射 UNKNOWN |
| 历史结案索引 | BUG_TRACKER.md 的 HIST-003 | 索引不能代替各版本验收证据 |

共享本包前运行独立测试中的逐文件脱敏检查，并以宿主项目隐私扫描器再次检查所有文件。检查器不回显命中的原文。模式扫描不能证明任意未知秘密不存在，需结合“仅原创通用文本与 synthetic 数据、无工件复制”的来源审查。
