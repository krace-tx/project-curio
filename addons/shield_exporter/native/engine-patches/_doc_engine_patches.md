# Shield · Engine Patches · Godot 源码最小侵入微补丁集

> 面向 Godot `4.7.1-stable` 官方源码的三段 `git` 隔离微补丁，用于在不长期 Fork 维护整套引擎仓库的前提下，将 [`modules/shield`](../godot-module/shield/_doc_shield_module.md) 静态安全核接入引擎 VFS、热更加载入口与 GDScript 字节码编解码路径。

```text
addons/shield_exporter/native/engine-patches/
├── _doc_engine_patches.md                      # 本文档，微补丁原理、接入点与维护规范
├── 01_main_vfs_hook.patch                      # PackedData 与 DirAccessPack 独占 VFS 拦截补丁
├── 02_classdb_hash_bind.patch                  # 发布态封禁裸调 load_resource_pack 补丁
└── 03_tokenizer_shuffle.patch                  # GDScript .gdc 词法字节流多态洗牌补丁
```

---

## 一、 设计定位与生效闭环

### 1.1 为什么采用微补丁而非 Fork 引擎仓库
- **只动三个不可绕过的底层写死节点**：`modules/shield` 作为常规 Godot 模块可以注册单例与扩展类，但无法在外部拦截引擎内部写死的 `PackedData` 构造逻辑、`ProjectSettings::load_resource_pack` 全局通道以及 `GDScriptTokenizerBuffer` 的 `^ 0xb6` 固定编解码。
- **双宏隔离保证零副作用**：三份补丁全部由 `#ifdef MODULE_SHIELD_ENABLED` 包裹，未编译接入安全核时零行为变化；关键封禁逻辑叠加 `!defined(TOOLS_ENABLED)`，保证本地编辑器开发调试不受影响。
- **可重复自动化应用**：每次执行 [`build_custom_templates.py`](../scripts/build_custom_templates.py) 时均会先清理还原官方 Godot 源码，再按编号顺序检查并应用全部补丁。

```mermaid
flowchart LR
    RST["git checkout -- . 还原干净引擎源码"] --> CHK["git apply --check 01~03 预检"]
    CHK --> APP["按序应用三份微补丁并同步 modules/shield"]
    APP --> BLD["SCons 静态编译六端定制模板"]
    BLD --> MAN["写入 patches_sha256 至 shield_template.manifest.json"]
    MAN --> DOC["shield-cli doctor --strict-templates 五方核验"]
```

---

## 二、 三份微补丁详解

| 序号 | 补丁文件 | 目标 Godot 源码文件 | 隔离宏条件 | 核心拦截能力 |
| :--- | :--- | :--- | :--- | :--- |
| `01` | [`01_main_vfs_hook.patch`](01_main_vfs_hook.patch) | `core/io/file_access_pack.cpp` 与 `core/io/file_access_pack.h` | `MODULE_SHIELD_ENABLED` 与 `!TOOLS_ENABLED` | 独占安装 `ShieldPackSource` 并抢先接管全部归档路径查询与打开 |
| `02` | [`02_classdb_hash_bind.patch`](02_classdb_hash_bind.patch) | `core/config/project_settings.cpp` | `MODULE_SHIELD_ENABLED && !TOOLS_ENABLED` | 发布态封禁原生 `ProjectSettings::load_resource_pack` 入口 |
| `03` | [`03_tokenizer_shuffle.patch`](03_tokenizer_shuffle.patch) | `modules/gdscript/gdscript_tokenizer_buffer.cpp` | `MODULE_SHIELD_ENABLED` 与头文件存在检测 | 在 `.gdc` 字节码编码与解码链路叠加单次构建词法置换表 |

### 2.1 `01_main_vfs_hook.patch` · VFS 独占路由钩子
- **挂载独占包源**：在 `PackedData::PackedData` 构造阶段调用 `shield::install_exclusive_pack_source` 注入 `ShieldPackSource`；在非工具构建下通过 `#if !defined(MODULE_SHIELD_ENABLED) || defined(TOOLS_ENABLED)` 移除官方默认 `PackedSourcePCK`，阻断引擎回退解析明文 `GDPC` 包。
- **抢先拦截四个路径接口**：在引擎查询原始 `HashMap` 明文索引前，直接将以下入口路由至 `shield::*` 带盐 `SipHash-2-4` 有序路由表：
  - `PackedData::has_path`：转发至 `shield::has_shield_path`。
  - `PackedData::get_size`：转发至 `shield::get_shield_size`，命中则返回真实明文长度。
  - `PackedData::try_open_path`：转发至 `shield::try_open_shield_path`，返回 16KB 按页即焚解密流句柄。
  - `DirAccessPack::file_exists`：拼接 `res://` 全路径后优先查询 `shield::has_shield_path`。

### 2.2 `02_classdb_hash_bind.patch` · 热更裸入口封禁钩子
- **封堵旁路覆写攻击**：原生 Godot 允许运行期脚本直接调用 `ProjectSettings.load_resource_pack` 加载任意外部 `.pck` 并覆盖底包脚本。本补丁在发布态下强制让 `ProjectSettings::load_resource_pack` 直接返回 `false`，不进入内部 `_load_resource_pack`。
- **强制收口安全沙盒**：发布态一切补丁包加载必须经 [`ShieldRuntime.mount_verified_patch`](../../runtime/shield_runtime.gd) 调用多态 C++ 桥梁的 `mount_patch`，强制完成动态魔数、`target_build_id`、`Ed25519` 签名、单调递增序列号及禁止覆盖底包代码的检查。

### 2.3 `03_tokenizer_shuffle.patch` · 词法字节码多态洗牌钩子
- **打破固定 `0xB6` 特征**：Godot 原生 `.gdc` 字节码仅对编码后的 `uint32_t` 令牌序列逐字节执行 `^ 0xb6`，逆向工具无需密钥即可还原源码结构。本补丁在存在 [`shield_tokenizer_perm.gen.h`](../godot-module/shield/generated/shield_tokenizer_perm.gen.h) 时激活 `SHIELD_TOKEN_SHUFFLE_ACTIVE`：
  - 编码侧 `GDScriptTokenizerBuffer::parse_code_string`：写出前查表 `GDSCRIPT_TOKEN_ENCODE[tmp[b] ^ 0xb6]`。
  - 解码侧 `GDScriptTokenizerBuffer::set_code_buffer`：读取时查表 `GDSCRIPT_TOKEN_DECODE[b[...]] ^ 0xb6` 还原。

> [!NOTE]
> `03_tokenizer_shuffle.patch` 仅对同批次编译且内置相同 `shield_tokenizer_perm.gen.h` 的定制编辑器所导出的 `.gdc` 生效；日常经 `shield-cli build` 打包经过四趟反 AI 混淆的 `.gd` 脚本并替换 `.pck` 时，运行期按混淆 `.gd` 直接加载，不触发 `.gdc` 词法置换分支。

---

## 三、 指纹联动与引擎升级维护规范

### 3.1 清单指纹强绑定
- `shield-cli doctor` 与 [`build_custom_templates.py`](../scripts/build_custom_templates.py) 会按固定文件名顺序计算三份补丁内容的拼接摘要写入 `shield_template.manifest.json` 的 `patches_sha256` 字段。
- 修改任意 `.patch` 后，必须重新运行 [`build_custom_templates.py`](../scripts/build_custom_templates.py) 重编目标平台定制导出模板，否则导出前检 `doctor --strict-templates` 会直接熔断。

### 3.2 升级 Godot 引擎版本时的补丁校对流程
当从 `4.7.1-stable` 升级至更高维护版本时，按以下四步验证并更新补丁上下文：

```bash
# 1. 在目标官方源码目录先检查三份补丁能否干净合入
git -C /path/to/godot-src checkout -- .
for p in addons/shield_exporter/native/engine-patches/*.patch; do
  git -C /path/to/godot-src apply --check "$p"
done

# 2. 若某份补丁因上下文行号偏移失败，手动合并冲突后回写规范 patch
git -C /path/to/godot-src diff core/io/file_access_pack.cpp core/io/file_access_pack.h \
  > addons/shield_exporter/native/engine-patches/01_main_vfs_hook.patch
```
