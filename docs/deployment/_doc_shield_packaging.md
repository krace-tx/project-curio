# 防解包加密与反反编译打包实战指南

> `Project Curio` 采用自研 `ShieldExporter` + `ShieldArchive` 双端协同体系替代 Godot 官方原生加密包，面向商业发版场景从包体格式、密钥白盒、代码语义混淆与热更沙盒四个维度阻断逆向拆包。

---

## 一、 与官方加密的关键差异与配置禁忌

| 维度 | Godot 官方 `encrypt_pck` | Project Curio `ShieldArchive` 方案 |
| :--- | :--- | :--- |
| **包头与路径索引** | 保留明文 `GDPC` 魔数与 `res://` 路径目录表 | 废除 `GDPC`，使用动态混淆魔数与带盐 64 位 `SipHash-2-4` 哈希槽位 |
| **密钥存储形式** | 二进制只读段连续 256 位静态密钥数组，易被自动化脚本提取 | 离线私钥不入包，运行时通过四维 MBA 混淆 S 盒网络动态求值 |
| **资产加密粒度** | 整表连续流，缺少单页实时认证与磁盘防篡改机制 | 16KB 分页 `HKDF-SHA256` + `ChaCha20-Poly1305` 与全密文 `Merkle Tree` |
| **脚本源码保护** | `.gdc` 字节码可被工具高精度反编译为可读 GDScript | 词法置换补丁 + 异域词库语义投毒 + API 数字网关 + `#@vm` 寄存器虚拟化 |

> [!CAUTION]
> 导出预设中必须保持官方加密开关 `encrypt_pck=false` 与 `encrypt_directory=false`，并启用 `shield/enable=true`。若同时开启官方加密与 `Shield`，会造成包体双层损坏或解密通道冲突。

---

## 二、 防解包加密核心机制实现

底层密码学与虚拟机原理总纲详见 [`_doc_shield.md`](../../addons/shield_exporter/native/_doc_shield.md)，插件接入、换机初始化与报错速查手册详见 [`_doc_shield_manual.md`](../../addons/shield_exporter/_doc_shield_manual.md)，构建与发版直接依赖以下五大机制：

1. **多态白盒密钥生成与零明文密钥**：
   - 离线根密钥文件 `build/master.skey` 仅存于构建机，内部存储 `root_seed`、`ed25519_seed`、`ed25519_pubkey` 与单次构建 `build_seed`。
   - 每次打包由 [`shield-cli`](../../addons/shield_exporter/native/shield-cli/_doc_shield_cli.md) 生成非线性 S 盒与分片公钥写入 [`shield_polymorphic.gen.h`](../../addons/shield_exporter/native/godot-module/shield/generated/shield_polymorphic.gen.h)，编译期随 LTO 打散进机器码。
2. **无明文索引与 `.remap` 静态收编**：
   - 打包期读取 [`.exportignore`](../../.exportignore) 剔除研发文件后，直接把 `.remap` 重定向指向的 `.godot/imported/` 产物重绑定到原始 `res://` 路径哈希下，物理丢弃 `.remap`、`.import` 与 `uid_cache.bin`。
3. **16KB 分页认证加密与实时防篡改**：
   - 每个资产按 16KB 切页并生成独立 `16` 字节随机盐 `asset_salt` 加密，任意页从本地或 `user://` 读取时实时验证 `Poly1305` 标签与 `Merkle` 哈希分支，阻断先验签后替换文件的竞态漏洞。
4. **反大模型四趟变换与 `#@vm` 虚拟化**：
   - `build` 命令依次执行符号扫描、反 AI 异域词库语义重命名投毒、高频引擎方法收敛至数字网关、标记 `#@vm` 的核心数值函数降维编译为多态寄存器字节码，并输出加密映射文件 `build/shield.map`。
5. **三大引擎源码微补丁强绑定**：
   - [`01_main_vfs_hook.patch`](../../addons/shield_exporter/native/engine-patches/01_main_vfs_hook.patch)：在 `PackedData` 初始化阶段强制接管独占文件源。
   - [`02_classdb_hash_bind.patch`](../../addons/shield_exporter/native/engine-patches/02_classdb_hash_bind.patch)：在发布态硬封禁 `ProjectSettings.load_resource_pack` 裸调用。
   - [`03_tokenizer_shuffle.patch`](../../addons/shield_exporter/native/engine-patches/03_tokenizer_shuffle.patch)：在读取 `.gdc` 二进制字节码时叠加单次构建词法置换表，仅当由同批次定制编辑器导出 `.gdc` 时生效，常规 `shield-cli build` 直接打包混淆后 `.gd` 并替换 `.pck`。

---

## 三、 导出预设关键参数配置

在 [`export_presets.cfg`](../../export_presets.cfg) 中每个目标平台预设底部均包含如下参数，由 [`shield_export_options.gd`](../../addons/shield_exporter/editor/contracts/shield_export_options.gd) 统一注册：

| 配置键名 | 当前默认值 | 发版注意事项 |
| :--- | :--- | :--- |
| `script_export_mode` | `2` | 必须保持为 `2` 二进制编码字节码，使词法置换补丁生效 |
| `shield/enable` | `true` | 控制 [`shield_export_plugin.gd`](../../addons/shield_exporter/editor/pipeline/shield_export_plugin.gd) 是否接入导出流；任一前检、加密或审计失败会主动删去残留明文 `.pck` |
| `shield/key_file` | `build/master.skey` | 必须提前同步至本地，[`shield_cli_toolchain.gd`](../../addons/shield_exporter/editor/infra/shield_cli_toolchain.gd) 缺密钥会直接失败中止，绝不静默新建分裂密钥 |
| `shield/policy_file` | `addons/shield_exporter/native/profiles/default_policy.toml` | 控制语义投毒开关、反射白名单与热更默认沙盒权限 |
| `shield/map_output` | `build/shield.map` | 当次构建加密符号还原表，线上发版必须归档妥善保管 |
| `shield/patch_seq` | `0` | 正式整包或底包固定为 `0`；仅制作热更补丁时按递增正整数填写 |
| `custom_template/release` | 指向 `build/templates/4.7.1-stable/` 相对路径 | 必须使用项目级相对路径并与 `shield_template.manifest.json` 指纹严格匹配 |

---

## 四、 标准加密发版工作流与注意事项

### 4.1 首次搭建与跨机复用流程

1. 团队首次建项或需要生成全新根密钥时，显式执行 `./build/shield-cli/shield-cli keygen --out build/master.skey` 并妥善离线保管；日常换机只需将 `build/master.skey` 放入 `build/`，切勿在各台机器分别重生成密钥。
2. 参考 [`_doc_ci_templates.md`](_doc_ci_templates.md) 运行 [`build_custom_templates.py`](../../addons/shield_exporter/native/scripts/build_custom_templates.py) 或在 `Env Sync` 点击对应平台构建定制模板至 `build/templates/4.7.1-stable/`，并同目录生成 `shield_template.manifest.json` 指纹清单。
3. 执行 `python3 addons/shield_exporter/native/scripts/shield_doctor.py` 一键体检密钥、多态生成头、模板指纹、导出预设与反射白名单均无 `FAIL` 后，即可在 Godot `Project -> Export` 触发 Fail-Closed 加密导出。

### 4.2 必须严守的五项工程红线

> [!IMPORTANT]
> 1. **白盒头与导出模板强绑定铁律**
> 重新执行 `keygen` 生成新 `master.skey`，或变更词法置换与虚拟机生成头 `generated/*.gen.h` 后，**必须重新编译定制导出模板**。否则底包 `.spck` 中的 `target_build_id` 与新生成白盒表无法匹配，客户端将在启动首帧因密文验签污染失败而无法加载。
>
> 2. **动态反射与序列化自动保留**
> `ScanPass` 已固化通用零配置自动保留规则，自动覆盖 `Resource`、调用 `get_property_list` 的序列化基类及子类、`project.godot` Autoload、`.tscn`/`.tres` 信号与动画轨道及字面量反射；仅极少数动态拼接反射需在函数上方添加 `# @shield:keep`。当前 `res://addons/` 默认整体豁免。
>
> 3. **`#@vm` 虚拟化与轨迹状态链耦合**
> 仅在核心伤害公式、掉落概率与校验逻辑函数上方添加 `#@vm` 注释指令，避免对每帧高频循环滥用降低执行效率。若声明了状态锁 `#@vm state=0x...`，游戏运行期进入该函数前必须按顺序调用 [`ShieldRuntime.commit_state`](../../addons/shield_exporter/runtime/shield_runtime.gd) 推进底层哈希链。
>
> 4. **离线密匙与还原表按版本归档**
> 每次正式版本上线后，立即将当次使用的 `build/master.skey`、`build/shield.map` 与对应版本定制模板打包归档至团队离线加密保管库。无 `master.skey` 无法签发后续合法热更包，无 `shield.map` 无法还原线上用户发回的混淆报错堆栈。
>
> 5. **六端落地形态核验**
> [`shield_export_plugin.gd`](../../addons/shield_exporter/editor/pipeline/shield_export_plugin.gd) 会按目标产物形态自动处理加密包：外置桌面与 Web 导出直接用 `.spck` 覆盖同目录 `.pck`；Windows 与 Linux 开启 `embed_pck=true` 时调用 `shield-cli embed` 写入可执行文件尾部并删去外置 `.spck`；macOS 注入 `.app/Contents/Resources/`；iOS 覆写 Xcode 导出目录内同级 `.pck`；Android 使用自定义 `android_release.apk` 模板导包时需配合定制源码与模板确认内部资产流已切换为加密构建产物。

---

## 五、 热更新补丁制作、线上堆栈还原与盲测

### 5.1 生成与挂载热更补丁

```bash
# 1. 仅打包纯美术与普通场景补丁，禁止覆盖底包脚本且严禁内置内联代码
./build/shield-cli/shield-cli pack \
  --key build/master.skey \
  --in build/hotfix_assets \
  --out build/patch_01.spck \
  --seq 1

# 2. 若确需下发受信任热更脚本，必须显式追加 --allow-scripts 并保持 --seq 严格递增
./build/shield-cli/shield-cli pack \
  --key build/master.skey \
  --in build/hotfix_code \
  --out build/patch_02.spck \
  --seq 2 \
  --allow-scripts

# 3. 离线校验补丁签名、build_id 与序列号防回滚下界
./build/shield-cli/shield-cli verify \
  --key build/master.skey \
  --in build/patch_02.spck \
  --min-seq 1
```

客户端运行期严禁直接调用原生 `ProjectSettings.load_resource_pack`，须统一先调用 [`ShieldRuntime.verify_payload_sha256`](../../addons/shield_exporter/runtime/shield_runtime.gd) 核对下载流指纹，再通过 [`ShieldRuntime.mount_verified_patch`](../../addons/shield_exporter/runtime/shield_runtime.gd) 挂载并触发 `Merkle` 验签沙盒。

### 5.2 还原线上混淆报错堆栈

当发布版本传回经异域词库混淆过的崩溃路径或函数名日志时，在团队受控环境执行：

```bash
./build/shield-cli/shield-cli symbolicate \
  --key build/master.skey \
  --map build/shield.map \
  --in crash_report.log \
  --out crash_restored.log
```

### 5.3 发版前安全盲测与质量门禁

可直接执行内置攻防演练脚本 [`run_security_demo.sh`](../../addons/shield_exporter/native/scripts/run_security_demo.sh)，在真实全工程加密包 `build/base.spck` 上验证 `GDPC` 零命中、明文脚本路径零命中、业务脚本投毒效果、`#@vm` 公式抹除、中间人恶意脚本注入拦截与堆栈还原全链路。

正式发版归档前须额外通过以下自动化质量门禁：

```bash
# 1. 五方配置与指纹配对体检
python3 addons/shield_exporter/native/scripts/shield_doctor.py

# 2. 运行密码学向量、字面量残留、防篡改、跳板自检与抗枚举全套回归验真
./build/shield-cli/shield-verify build/shield-cli/shield-demo

# 3. 对发版加密包与目标二进制执行静态特征零暴露、香农熵及全量 Merkle/AEAD 审计
./build/shield-cli/shield-cli audit \
  --key build/master.skey \
  --in build/base.spck \
  --binary build/shield-cli/shield-demo
```

---

## 六、 `.spck` 加密对本工程代码与热更新的实际影响

由于 `.spck` 物理剔除了明文目录树、封禁了原生挂载接口并内置反路径枚举熔断，本工程在真机导出与多包热更时存在以下必须处理的架构影响：

### 6.1 仓内受影响模块与改造清单

| 影响级别 | 受影响位置 | 具体影响 | 应对方案 |
| :--- | :--- | :--- | :--- |
| **已适配** | [`_doc_addressables.md`](../../addons/addressables/_doc_addressables.md) | 彻底退役散落的 `pack.json` 与运行时目录扫描，由 `Addressables` 插件统一编译产出 `runtime_catalog.json`、`slice_plan.json` 与 `AddressKeys`，进场自动串联拓扑依赖下载、验签挂载与引用计数加载 | 业务目录零配置污染，100% 兼容 `.spck` 无目录树归档与按需分包 |
| **已适配** | [`shield_pack_source.h`](../../addons/shield_exporter/native/godot-module/shield/vfs/shield_pack_source.h)、[`shield_patch_guard.h`](../../addons/shield_exporter/native/godot-module/shield/vfs/shield_patch_guard.h) | 支持 `@pack::` 单包级独立序列号防回滚水位与 `@unmount::` 纯资源分包运行期热解挂，`base.spck` 自动内置 `res://.shield/baseline_manifest.json` 并配合 `PatchMountBootStep` 看门狗回滚 | 未改动大体积美术包跨发版零重下复用，纯资源包退场可解挂删包回收空间 |
| **已加固** | [`sandbox_fs.gd`](../../src/framework/platform/io/sandbox_fs.gd)、[`shader_warmer.gd`](../../src/framework/media/shader/internal/shader_warmer.gd) | 已移除 `ShaderWarmer` 死目录扫描方法；自动化门禁 `R21` 强制拦截 `SandboxFS` 以外的一切 `DirAccess` 与 `ResourceLoader.list_directory` | `SandboxFS` 目录枚举仅限 `user://` 与真实 OS 沙盒，`FileIO` 自身零 `DirAccess`；对 `res://` 一律使用精确路径加载 |
| **已适配** | [`video_cache_manager.gd`](../../src/framework/media/video/internal/video_cache_manager.gd) | FFmpeg 与移动端原生播放器无法直读 `.spck` 虚拟路径 | 已通过 `SandboxFS.materialize_res_file` 流式实体化至 `user://cache/video` 后播放 |
| **已适配** | [`app_env_config.gd`](../../src/game/bootstrap/types/app_env_config.gd) | 发布态 `ProjectSettings.load_resource_pack` 被引擎补丁硬禁用 | 已在 `App.patch` 挂载适配器中优先转发至 `ShieldRuntime.mount_verified_patch` |

### 6.2 业务开发持续遵守红线

- **禁止 `res://` 盲猜探测循环**：连续 256 次路径查询未命中将触发 `ShieldVfsRegistry` 反枚举熔断并向后续解密流注入静默污染；资源、皮肤、关卡与多语言存在性必须查静态配表，禁止循环探测 `FileAccess.file_exists("res://...")`。
- **禁止绕开 `App.patch` 裸挂载**：所有分包下载、验签、热挂载与重启分流统一收口于 `App.patch` 与 `ShieldRuntime`。
- **发版资产强配对归档**：每次发版同步归档 `build/master.skey`、`build/shield.map` 与平台定制导出模板，确保线上崩溃堆栈可还原且后续热更分包可正常签发。
