# Addon · ShieldExporter

> 单目录自包含拖拽式 Godot 4.7 防反编译、白盒加密、反大模型混淆与运行期完整性格栅套件。
> 整个系统收敛于 [`addons/shield_exporter/`](.) 目录：完整操作流程与故障排查见 [`_doc_shield_manual.md`](_doc_shield_manual.md)，编辑器导出门禁由 `editor/` 三层模块驱动，随包运行时桥接仅保留 [`shield_runtime.gd`](runtime/shield_runtime.gd)，底层 C++构建器与引擎模块隔离于带 `.gdignore` 的 [`native/`](native/_doc_shield.md) 子目录内，对新项目支持单目录拖拽接入。

```text
addons/shield_exporter/
├── _doc_shield_exporter.md                     # 本文档，架构契约与参数接口总览
├── _doc_shield_manual.md                       # 全流程安装、换机、模板构建、发版与排错使用手册
├── plugin.cfg                                  # 插件注册清单
├── plugin.gd                                   # 极薄 EditorPlugin 入口，仅挂摘 ShieldExportPlugin
├── editor/                                     # 编辑器与打包期分层目录，导出时由 .exportignore 剥离
│   ├── contracts/                              # 纯强类型契约与会话值对象层
│   │   ├── shield_export_options.gd            # 导出预设面板 5 项强类型参数定义
│   │   ├── shield_export_session.gd            # 单次导出会话上下文与跨平台路径推导
│   │   └── shield_step_result.gd               # 统一步骤结果值对象，承载 ok/exit_code/stdout/error
│   ├── pipeline/                               # 宿主适配与 Fail-Closed 流程编排层
│   │   ├── shield_export_plugin.gd             # 薄 EditorExportPlugin 宿主钩子，组装会话并转发编排器
│   │   └── shield_export_pipeline.gd           # 两阶段状态机编排器，串联前检/封包/审计/替换与熔断
│   └── infra/                                  # 外部进程、工具链与产物落盘层
│       ├── shield_cli_toolchain.gd             # 源码时间戳感知重编、路径解析与主密钥存在校验
│       ├── shield_cli_client.gd                # 封装 doctor、build、audit 与 embed 子命令调用
│       ├── shield_android_deployer.gd          # Android APK/AAB 明文剥离、无压缩注入与重签部署器
│       └── shield_artifact_deployer.gd         # 六端产物替换内嵌与未加密残留包物理清理
├── runtime/                                    # 唯一白名单保留的运行时双态门面
│   └── shield_runtime.gd                       # ShieldRuntime 状态链推进与受控热更挂载接口
└── native/                                     # 外部 C++ 工程隔离区
	├── .gdignore                               # 屏蔽 Godot 编辑器扫描与资源导入
	├── _doc_shield.md                          # 二进制容器协议与密码学设计总纲
	├── profiles/                               # 分级保护策略 default_policy.toml 与伪装词库
	├── shield-cli/                             # 离线多态构建器、audit 审计、doctor 体检与 shield-verify
	├── godot-module/shield/                    # 自包含 Godot C++ 解密、虚拟机、跳板自检与抗枚举模块
	├── engine-patches/                         # 三段 MODULE_SHIELD_ENABLED 隔离微补丁
	└── scripts/                                # 模板构建 build_custom_templates.py、shield_doctor.py 与演练脚本
```

---

## 一、 架构总览与四层纵深防线

```mermaid
flowchart LR
	K["build/master.skey 离线主密钥"] --> CLI["shield-cli 离线构建与 codegen"]
	CLI --> GEN["godot-module/shield/generated 生成头组"]
	CLI --> SPCK["ShieldArchive 加密包 + shield.map"]
	GEN --> TPL["build_custom_templates.py + 三补丁编出定制模板"]
	TPL --> MAN["shield_template.manifest.json 指纹清单"]
	K --> DOC["shield-cli doctor 五方体检与 shield-verify"]
	GEN --> DOC
	MAN --> DOC
	SPCK --> AUD["shield-cli audit 零锚点与熵/Merkle 审计"]
	TPL --> AUD
```

| 防线层级 | 防护目标 | 核心实现 |
| :--- | :--- | :--- |
| **包体隐身层** | 阻断 `GDPC` 特征识别与路径枚举 | 废除 `GDPC` 包头与明文目录表，改用动态构建魔数与 128 位带盐 `SipHash-2-4` 路径哈希；打包期直链 `.remap` 至物理资产并清除导入元数据 |
| **分页锁死与即焚层** | 阻断改包、热更回滚与内存 dump | 16KB 分页独立 `HKDF` + `ChaCha20-Poly1305` 加密加全包 `Merkle Tree` 与 `Ed25519` 签名；翻页及句柄析构即时 `secure_zero`；热更强校验序列号单调递增与代码覆盖禁令 |
| **源码畸变与黑盒层** | 抵御脚本反编译与 AI 语义分析 | 四趟管线执行语义投毒重命名、引擎 API 数字槽位网关、`#@vm` 加密寄存器虚拟机及前置轨迹状态链耦合，并输出加密还原表 `shield.map` |
| **匿名反逆向与静默污染层** | 阻断字面量扫描、跳板 Hook 与 NOP 绕过 | `SHIELD_OBF_STR` 编译期字面量打散、每次构建多态桥梁类名与 `-fvisibility=hidden` 隐藏符号；触发跳板、基线篡改、插桩或连续路径未命中超过阈值时无分支污染密钥流产出废数据 |

---

## 二、 导出隔离与 Fail-Closed 熔断流水线

- **编辑器零干扰**：[`native/.gdignore`](native/.gdignore) 使 Godot 编辑器跳过 C++ 源码、词库与构建脚本，不产生多余的 `.uid` 或导入缓存。
- **精准裁剪**：[`.exportignore`](../../.exportignore) 忽略 `addons/shield_exporter/` 后以 `!addons/shield_exporter/runtime/` 放行唯一运行时双态脚本 [`shield_runtime.gd`](runtime/shield_runtime.gd)。
- **源码感知重编**：[`shield_cli_toolchain.gd`](editor/infra/shield_cli_toolchain.gd) 自动对比 `native/shield-cli/` 与非生成模块源码修改时间与二进制时间戳，源码更新后导出前自动调用 CMake 增量重编。
- **Fail-Closed 四阶段拦截**：[`shield_export_plugin.gd`](editor/pipeline/shield_export_plugin.gd) 将预设参数收集为 [`ShieldExportSession`](editor/contracts/shield_export_session.gd) 后交由 [`shield_export_pipeline.gd`](editor/pipeline/shield_export_pipeline.gd) 按顺序执行，任一环节失败立即由 [`shield_artifact_deployer.gd`](editor/infra/shield_artifact_deployer.gd) 清理同目录 `.pck`、`.app` 内部明文包及临时 `.spck`：
  1. `_export_begin` 解析目标平台并校验 `custom_template/release` 非空，随后经 [`shield_cli_client.gd`](editor/infra/shield_cli_client.gd) 调用 `shield-cli doctor --strict-templates` 核验五方指纹与预设开关。
  2. `_export_end` 首先检查前检标记 `session.preflight_ok`，未通过直接清理明文包并报错中止。
  3. 强制调用 `require_key_exists` 核验主密钥已存在后执行 `shield-cli build`，缺失密钥绝不静默重生成。
  4. 构建产出 `.spck` 后调用 `shield-cli audit --key` 复检零明文锚点、密文熵与全量哈希树，再按桌面外置覆写、`.exe` 单文件 `embed` 尾标内嵌、`.app` 注入重签或 Android `.apk/.aab` 明文剥离与无压缩 `assets/assets.sparsepck` 注入对齐重签完成替换。

---

## 三、 导出预设与五方指纹强配对契约

### 3.1 导出预设必配参数

以下 5 个选项由 [`shield_export_options.gd`](editor/contracts/shield_export_options.gd) 注册至各导出预设面板，同时须保持 Godot 原生项 `encrypt_pck=false`、`encrypt_directory=false`、`script_export_mode=2` 及跨机相对路径 `custom_template/release`：

| 配置键名 | 类型 | 默认值 | 用途说明 |
| :--- | :--- | :--- | :--- |
| `shield/enable` | `bool` | `true` | 控制当前导出预设是否启用 Fail-Closed 加密封包流水线 |
| `shield/key_file` | `String` | `build/master.skey` | 团队离线根种子与签名私钥路径，须提前同步存在 |
| `shield/policy_file` | `String` | `addons/shield_exporter/native/profiles/default_policy.toml` | 语义投毒、反射白名单与热更默认权限配置路径 |
| `shield/map_output` | `String` | `build/shield.map` | 当次构建加密双向符号映射表，线上堆栈还原必需产物 |
| `shield/patch_seq` | `int` | `0` | 归档序列号，`0` 为底包，大于 `0` 为递增热更补丁包 |
| `shield/enable_pack_slicing` | `bool` | `false` | 启用后自动执行 `shield-cli slice` 输出分包切片与签名热更清单 |
| `shield/slice_output_dir` | `String` | `build/patch_release` | 分包切片、底包与 `manifest.json` / `manifest.sig` 输出目录 |
| `shield/cdn_mirror` | `String` | `""` | 可选写入清单的默认 CDN 镜像基础地址 |

### 3.2 五方强配对与重编触发规则

[`doctor_runner.h`](native/shield-cli/src/doctor/doctor_runner.h) 计算 `build_id`、`pubkey_sha256`、`policy_sha256`、`patches_sha256`、`module_sha256` 与 `bridge_class` 六项指纹写入 `shield_template.manifest.json`，任一变更须同步联动：

| 变更触发源 | 受影响侧 | 必须执行的对齐动作 |
| :--- | :--- | :--- |
| 新建或轮换 `build/master.skey` | 全部生成头、全部平台定制模板与底包 | 运行 [`build_custom_templates.py`](native/scripts/build_custom_templates.py) 全平台重编定制模板 |
| 修改 [`default_policy.toml`](native/profiles/default_policy.toml) 内 `routed_methods` 或网关/VM 开关 | 数字网关生成头 `shield_gateway_slots.gen.h` 与定制模板指纹 `policy_sha256` | 运行 `build_custom_templates.py` 重编模板 |
| 修改 `engine-patches/*.patch` 或 `godot-module/shield/` 非生成源码 | `modules/shield` 二进制与清单指纹 | 运行 `build_custom_templates.py` 重编目标平台定制模板 |
| 新增 `project.godot` Autoload、`.tscn`/`.tres` 信号/动画轨道、`Resource` 或调用 `get_property_list()` 的基类序列化属性 | 由 `ScanPass` 与 `PinSolver` 零配置自动推导并固定，特殊动态拼接反射可加 `# @shield:keep` | 无需外部策略文件，直接导出即生效 |

> [!NOTE]
> [`03_tokenizer_shuffle.patch`](native/engine-patches/03_tokenizer_shuffle.patch) 仅作用于同批次定制编辑器导出的 `.gdc` 二进制字节码；常规导出流程由 `shield-cli build` 打包混淆后的 `.gd` 并替换官方 `.pck`。

---

## 四、 运行时双态门面 `ShieldRuntime` API

[`shield_runtime.gd`](runtime/shield_runtime.gd) 在编辑器开发态无依赖放行；打包期间 [`pipeline_driver.h`](native/shield-cli/src/passes/pipeline_driver.h) 仅在内存态替换引号包裹的单例与方法字符串常量，使运行端无需写死静态反射名称即可对接C++多态桥梁：

| 接口签名 | 用途说明 | 开发态回退行为 |
| :--- | :--- | :--- |
| `ShieldRuntime.is_native_active() -> bool` | 查询引擎是否已静态链接并激活底层多态桥梁单例 | 未链接定制模块时返回 `false` |
| `ShieldRuntime.commit_state(step_token: int) -> void` | 推进虚拟机轨迹状态链，解锁带 `#@vm state=0x...` 的受保护逻辑 | 引擎单例不存在时静默空操作 |
| `ShieldRuntime.mount_verified_patch(patch_path: String) -> bool` | 经受控沙盒验签、防回滚与寄生脚本过滤后挂载 `.spck` 补丁 | 仅核验文件存在且长度不少于 `160` 字节头长 |
| `ShieldRuntime.verify_payload_sha256(payload: PackedByteArray, expected_hex: String) -> bool` | 挂载下载热更前离线或运行时核对字节流 SHA-256 指纹 | 全环境统一执行真实 SHA-256 摘要比对 |
| `ShieldRuntime.verify_manifest_signature(manifest_bytes: PackedByteArray, sig_bytes: PackedByteArray) -> bool` | 使用定制引擎内嵌公钥校验热更清单原始字节流的 64 字节 Ed25519 签名 | 编辑器未链接模块时校验长度后放行 |

---

## 五、 `.spck` 加密运行时影响与编码约束

启用 `.spck` 独占虚拟文件系统后，发布态与编辑器开发态存在以下底层行为差异，所有业务与框架代码必须遵守：

| 影响维度 | `.spck` 发布态真实表现 | 必须遵守的工程约束 |
| :--- | :--- | :--- |
| **`res://` 目录枚举失效** | 索引表仅存 64 位带盐路径散列，不向引擎注入目录树，`DirAccess.open` 与 `ResourceLoader.list_directory` 对 `res://` 均返回空或失败 | 严禁在运行时枚举 `res://` 目录；改用精确资源路径或静态清单文件驱动加载 |
| **原生挂载接口封禁** | 发布态引擎补丁强制令 `ProjectSettings.load_resource_pack` 恒返回 `false` | 严禁裸调引擎挂载接口，所有热更包统一通过 `ShieldRuntime.mount_verified_patch` 挂载 |
| **反枚举 256 次熔断** | 连续 256 次路径查询或打开未命中将永久触发会话静默污染，后续解密输出随机损坏数据 | 禁止在 `res://` 上编写循环探测 `file_exists` 的盲猜逻辑，存在性查询须查静态配表 |
| **原生插件路径隔离** | 第三方原生动态库无法通过 OS 文件描述符直接打开 `.spck` 虚拟路径 | 音视频等外部原生插件消费 `res://` 大文件前，须先流式实体化至 `user://` 缓存目录 |
| **热更权限与序列号** | 无脚本权限标志的补丁禁止覆盖底包脚本槽位；默认单序列号校验要求后挂补丁序号严格递增 | 含脚本热更须显式授予 `--allow-scripts`；多模块并行热更须由签名清单统一控制全局防回滚 |
| **性能与体积开销** | 16 KB 分页认证解密与 Merkle 复检，单句柄固定 16 KB 明文缓冲，换页即擦除 | 包体膨胀低于 1%，内存峰值极低；发版须归档 `master.skey` 与 `shield.map` 以支持线上堆栈还原 |

---

## 六、 跨机调度与常用命令速查

跨机与 CI 统一以 [`build_custom_templates.py`](native/scripts/build_custom_templates.py) 作为单一真相源，密钥按 `--key` ➔ `SHIELD_KEY_FILE` ➔ `SHIELD_KEY_B64` ➔ `build/master.skey` 顺序解析；首次建项仅在显式追加 `--init-key` 时初始化新密钥，详见 [`shield_templates.yml`](../../.github/workflows/shield_templates.yml) 与 [`_doc_shield_cli.md`](native/shield-cli/_doc_shield_cli.md)。

```bash
# 1. 首次建项显式初始化团队主密钥，日常换机直接复用既有 build/master.skey
./build/shield-cli/shield-cli keygen --out build/master.skey

# 2. 五方一致性体检与 JSON 报告输出，支持 --platform <plat> 定向检查
python3 addons/shield_exporter/native/scripts/shield_doctor.py
python3 addons/shield_exporter/native/scripts/shield_doctor.py --json

# 3. 跨平台编译定制模板、刷新生成头、写出清单并自动跑 verify 与 binary audit
python3 addons/shield_exporter/native/scripts/build_custom_templates.py \
  --clone \
  --branch 4.7.1-stable \
  --platform macos \
  --arch universal

# 4. 发版前后手动执行纯防御回归、包体与二进制审计及全工程攻防演练
./build/shield-cli/shield-verify build/shield-cli/shield-demo
./build/shield-cli/shield-cli audit --key build/master.skey --in build/base.spck --binary build/shield-cli/shield-demo
./addons/shield_exporter/native/scripts/run_security_demo.sh

# 5. 使用离线存档私钥与 shield.map 还原线上混淆报错堆栈
./build/shield-cli/shield-cli symbolicate --key build/master.skey --map build/shield.map --in crash.log --out restored.log
```
