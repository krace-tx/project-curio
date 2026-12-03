# ShieldExporter · 全流程使用手册

> 本手册面向日常开发、新项目接入、跨机团队协作、六端模板编译、正式加密发版、热更新签发与线上问题排查；架构契约与底层协议详见 [`_doc_shield_exporter.md`](_doc_shield_exporter.md) 与 [`_doc_shield.md`](native/_doc_shield.md)。

---

## 一、 前置环境与依赖清单

### 1.1 基础必备工具

| 工具 | 最低要求 | 用途说明 |
| :--- | :--- | :--- |
| `CMake` 与 C++20 编译器 | Clang / GCC / MSVC 2022+ | 编译 `shield-cli`、`shield-demo` 与 `shield-verify` |
| `Python` | `3.10+` | 运行模板构建 [`build_custom_templates.py`](native/scripts/build_custom_templates.py) 与体检脚本 [`shield_doctor.py`](native/scripts/shield_doctor.py) |
| `Git` | `2.30+` | 浅克隆官方 Godot `4.7.1-stable` 源码并严格应用三段引擎微补丁 |
| `SCons` | `4.x` | 静态编译接入 `modules/shield` 的六端定制导出模板 |

### 1.2 分平台编译依赖

- **macOS 宿主**：安装 `Xcode` 与命令行工具、官方 `MoltenVK` / `Vulkan SDK`；若需在 macOS 跨编译 Windows 模板需安装 `mingw-w64`，编译网页端需安装 `emscripten`。推荐使用项目内 `Env Sync` 面板一键对齐，或由 `build_custom_templates.py` 自动下载 `Vulkan SDK`。
- **Windows 宿主**：安装带 C++ 桌面的 Visual Studio Build Tools、`Python 3`、`scons`；打包 Android 需安装 `OpenJDK 17` 与 `Android SDK / NDK`。
- **Linux 宿主**：安装 `build-essential`、`pkg-config` 及 X11 / Wayland / Vulkan 开发库；打包网页端需安装与 Godot 版本匹配的 `Emscripten`。

---

## 二、 新项目首次接入与初始化

### 2.1 一键接入目标工程

在已启用或新拉取的 Godot 4.7 工程中执行安装脚本，或直接将整个 `addons/shield_exporter/` 目录拷入目标工程 `addons/`：

```bash
./addons/shield_exporter/native/scripts/install_to_project.sh /path/to/your_godot_project
```

脚本会自动完成四件事：

1. 同步插件目录并剔除旧生成头 `native/godot-module/shield/generated/*.gen.h`，避免误带旧项目的白盒密钥表。
2. 创建 `native/.gdignore`，确保 Godot 编辑器忽略全部 C++ 源码、词库与构建脚本。
3. 向目标工程 [`.exportignore`](../../.exportignore) 追加 `addons/shield_exporter/` 加 `!addons/shield_exporter/runtime/` 取反规则，保证仅 [`shield_runtime.gd`](runtime/shield_runtime.gd) 随包发布。
4. 向目标工程 [`.gitignore`](../../.gitignore) 追加 `*.spck`、`*.skey`、`*.vbc` 与 `shield.map`，防止离线私钥与符号表误提交仓库。

### 2.2 启用插件并初始化团队主密钥

1. 打开 Godot `Project -> Project Settings -> Plugins`，启用 `ShieldExporter`。
2. 团队首次建项时显式执行一次密钥初始化，日常换机严禁重复执行此步：

```bash
cmake -S addons/shield_exporter/native/shield-cli -B build/shield-cli
cmake --build build/shield-cli --config Release -j4
./build/shield-cli/shield-cli keygen --out build/master.skey
```

> [!CAUTION]
> 初始化后立即将 `build/master.skey` 备份至团队离线密码库。该文件决定底包加密根密钥、签名私钥与后续热更序列准入权限，丢失后将无法再签发兼容旧客户端的热更包。

### 2.3 配置导出预设与首个定制模板

1. 在 Godot `Project -> Export` 中配置或编辑 [`export_presets.cfg`](../../export_presets.cfg)，确保启用 `shield/enable=true` 的预设满足：
   - 官方 `encrypt_pck` 与 `encrypt_directory` 为 `false`，`script_export_mode` 为 `2`。
   - `shield/key_file` 为 `build/master.skey`，`shield/policy_file` 为 `addons/shield_exporter/native/profiles/default_policy.toml`，`shield/map_output` 为 `build/shield.map`，底包 `shield/patch_seq` 为 `0`。
   - `custom_template/release` 使用项目相对路径指向 `build/templates/4.7.1-stable/` 对应产物，严禁填入本机绝对路径。
2. 编出首个对应平台的定制导出模板：

```bash
python3 addons/shield_exporter/native/scripts/build_custom_templates.py \
  --clone \
  --branch 4.7.1-stable \
  --platform macos \
  --arch universal
```

---

## 三、 换机与团队新成员接入流程

新电脑或新成员拉取项目仓库后，严禁重新运行 `keygen`；按以下四步即可无缝对齐加密与模板环境：

1. **同步离线主密钥**：从团队离线密钥库获取原版 `build/master.skey` 放入 `<ProjectRoot>/build/master.skey`。
2. **对齐工具链**：在 Godot 顶部打开 `Project -> Tools -> Env Sync` 对齐 `Android SDK`、`Java JDK`、`Vulkan SDK` 与 `Engine Source`。
3. **获取同批次定制模板**：使用 `Env Sync` 点击对应平台构建模板，或在本地运行 `build_custom_templates.py`，或从受控 CI 下载对应版本的制品解压至 `build/templates/4.7.1-stable/`，保留同级 `shield_template.manifest.json`。
4. **运行五方体检**：执行定向检查确认退出码为 `0` 后再导出，示例检查目标平台 `windows`：

```bash
python3 addons/shield_exporter/native/scripts/shield_doctor.py --platform windows
```

---

## 四、 日常开发、加密导出与发版归档

### 4.1 编辑器开发与 `#@vm` 注释用法

- **编辑器零依赖运行**：按 F5 / F6 直接调试时引擎未静态链接 `modules/shield`，[`ShieldRuntime`](runtime/shield_runtime.gd) 自动回退放行，不阻塞任何编辑器开发效率。
- **标记高价值计算函数**：在核心伤害公式、掉落校验或关键判定上方加 `#@vm` 即可在导出期将整段函数体编译为多态寄存器字节码；如需强制绑定前置流程防跳关，追加 `#@vm state=0x...` 并在游戏到达前置节点时调用 `ShieldRuntime.commit_state` 推进状态链。
- **注意事项**：避免对每帧高频循环滥用 `#@vm`；带状态锁函数前必须按既定顺序提交同一 `token`，否则运行期由暗桩静默产出无效计算值。

### 4.2 Fail-Closed 正式加密导出

在 Godot `Project -> Export` 点击导出后，插件会自动执行四步强熔断流：

1. **导出前检查**：自动对比源码时间戳按需增量重编 `shield-cli`，随后运行 `shield-cli doctor --strict-templates` 校验密钥、生成头、`shield_template.manifest.json` 哈希及预设配置。
2. **混淆与分块封包**：调用 `shield-cli build` 刷新 `generated/*.gen.h`，在打包内存态对脚本注入多态桥梁调用、`#@vm` 降维、API 数字网关与异域语义投毒，按 16KB 分页加密生成 `.spck` 并写出 `build/shield.map`。
3. **出厂审计**：自动调用 `shield-cli audit --key build/master.skey --in <spck>` 验证零明文锚点、密文香农熵与全量 `Merkle` 哈希树。
4. **安全替换或熔断清盘**：按目标形态替换同级 `.pck`、注入 `.app/Contents/Resources/` 或随 `embed_pck=true` 追加至可执行文件尾部；以上任一环节失败时自动删除残留明文 `.pck` 并报错中止。

### 4.3 发版归档清单

每次正式发版后，务必将以下 4 项打包入同一版本号归档目录并离线保存：

- `build/master.skey`：后续同系列客户端签发合法热更补丁的唯一私钥来源。
- `build/shield.map`：解密该版本线上用户混淆崩溃堆栈的唯一映射表。
- `build/templates/4.7.1-stable/shield_template.manifest.json`：该版本对应的 6 项构建指纹基准。
- 实际发布的客户端整包及对应定制导出模板归档。

---

## 五、 六端定制模板构建与 GitHub Actions CI 调度

### 5.1 本地全六端命令行

本地命令行、`Env Sync` 与 CI 全部统一入口为 [`build_custom_templates.py`](native/scripts/build_custom_templates.py)，产物统一输出至 `build/templates/4.7.1-stable/`：

```bash
# macOS Universal 模板及 macos.zip
python3 addons/shield_exporter/native/scripts/build_custom_templates.py --clone --branch 4.7.1-stable --platform macos --arch universal

# iOS xcframework 及重打包 ios.zip，要求本机已安装 Godot 官方 ios.zip
python3 addons/shield_exporter/native/scripts/build_custom_templates.py --clone --branch 4.7.1-stable --platform ios

# Android 模板 APK 与 android_source.zip
python3 addons/shield_exporter/native/scripts/build_custom_templates.py --clone --branch 4.7.1-stable --platform android

# Windows x86_64 模板，macOS / Linux 下需先安装 MinGW-w64
python3 addons/shield_exporter/native/scripts/build_custom_templates.py --clone --branch 4.7.1-stable --platform windows --arch x86_64

# Linux x86_64 模板
python3 addons/shield_exporter/native/scripts/build_custom_templates.py --clone --branch 4.7.1-stable --platform linuxbsd --arch x86_64

# Web Wasm 模板，要求本机已安装 Emscripten
python3 addons/shield_exporter/native/scripts/build_custom_templates.py --clone --branch 4.7.1-stable --platform web
```

### 5.2 GitHub Actions 云端并行编译

1. 将离线主密钥转换为单行 Base64 写入仓库 Secret `SHIELD_KEY_B64`：

```bash
# macOS 或 Linux
base64 -i build/master.skey | tr -d '\n'
```

```powershell
# Windows PowerShell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("build/master.skey"))
```

2. 在 GitHub Actions 运行工作流 [`.github/workflows/shield_templates.yml`](../../.github/workflows/shield_templates.yml)，`godot_ref` 保持 `4.7.1-stable`。
3. 构建完成后下载对应平台 Artifact 解压到 `build/templates/4.7.1-stable/`；若同时下载多平台 Artifact，以最后一份兼容的 `shield_template.manifest.json` 覆盖或单独分平台执行 `shield_doctor.py --platform <plat>` 核验后即可导出。

---

## 六、 白名单维护、热更签发与堆栈还原

### 6.1 维护反射白名单

`shield-cli doctor` 会扫描 `project.godot` 的 `[autoload]` 与 `.gd`/`.tscn` 中的 `call`、`call_deferred`、`has_method`、`connect`、`rpc` 及动画方法引用，与 [`default_policy.toml`](native/profiles/default_policy.toml) 比对后在 `whitelist_audit` 给出提醒。确需通过字符串动态反射或场景轨道跨文本调用的自定义方法与 Autoload 名称，加入 `keep_symbols` 后再重打包或更新网关即可。

### 6.2 签发与校验热更补丁

```bash
# 1. 默认安全模式仅更新美术资源、配置与不含内联脚本的场景，严格顺延递增 --seq
./build/shield-cli/shield-cli pack \
  --key build/master.skey \
  --in build/hotfix_assets \
  --out build/patch_01.spck \
  --seq 1

# 2. 确需下发受信任核心脚本补丁时显式追加 --allow-scripts
./build/shield-cli/shield-cli pack \
  --key build/master.skey \
  --in build/hotfix_scripts \
  --out build/patch_02.spck \
  --seq 2 \
  --allow-scripts

# 3. 上线前核验热更包签名、build_id 与序列号单调下界
./build/shield-cli/shield-cli verify \
  --key build/master.skey \
  --in build/patch_02.spck \
  --min-seq 1
```

客户端下载补丁流到沙盒 `user://` 后，禁止直接调用官方 `ProjectSettings.load_resource_pack`，须先调用 `ShieldRuntime.verify_payload_sha256` 校验哈希，再调用 `ShieldRuntime.mount_verified_patch` 通过 `Merkle` 与防回滚沙盒挂载。

### 6.3 还原线上混淆报错堆栈

收到用户传回的含异域伪装方法名或 `0x...` VM 编号的崩溃日志时，使用当次发布的 `build/master.skey` 与 `build/shield.map` 一键还原：

```bash
./build/shield-cli/shield-cli symbolicate \
  --key build/master.skey \
  --map build/shield.map \
  --in crash_report.log \
  --out crash_restored.log
```

---

## 七、 发版前质检门禁与常见报错速查

### 7.1 发版前四步例行质检

```bash
python3 addons/shield_exporter/native/scripts/shield_doctor.py
./build/shield-cli/shield-verify build/shield-cli/shield-demo
./build/shield-cli/shield-cli audit --key build/master.skey --in build/base.spck --binary build/shield-cli/shield-demo
./addons/shield_exporter/native/scripts/run_security_demo.sh
```

### 7.2 常见故障速查表

| 现象或报错信息 | 根因定位 | 处理方案 |
| :--- | :--- | :--- |
| `Shield master key missing` | 本机缺少 `build/master.skey` 且拒绝静默新建 | 从离线保管库复制既有 `master.skey` 至 `build/`；仅新项目首建传 `--init-key` 或运行 `keygen` |
| `template_manifest` 报 `policy_sha256` / `module_sha256` / `build_id` 漂移 | 修改了密钥、策略、引擎补丁或安全模块源码，但模板未重编 | 按修复命令重跑 `build_custom_templates.py --platform <plat>` 并确认清单更新 |
| `export_presets` 报 `使用了本机绝对路径` 或官方加密冲突 | `export_presets.cfg` 含个人磁盘路径或同时开启了 `encrypt_pck` | 将 `custom_template/release` 改为 `build/templates/4.7.1-stable/...` 相对路径并关闭官方加密 |
| `generated_headers` 报头文件与密钥或 `routed_methods` 不一致 | 手改 `default_policy.toml` 或换密钥后未刷新生成头 | 运行 `./build/shield-cli/shield-cli codegen --key build/master.skey --policy addons/shield_exporter/native/profiles/default_policy.toml --out addons/shield_exporter/native/godot-module/shield/generated` |
| 导出过程终止且未生成 `.pck` / `.spck` | 触发 Fail-Closed 保护，前检、`build` 或 `audit` 失败并清理明文包 | 查看控制台 `[Shield]` 首条红色报错并先跑 `shield_doctor.py` 修复 |
| 导出包运行即黑屏或读取资产返回乱码 | 模板内嵌白盒表与 `.spck` 来自不同批次密钥，或使用了官方未修改模板 | 确保导出预设绑定定制模板，并使用 `build_custom_templates.py` 同批重编模板 |
| 发布包报某自定义方法或 Autoload 找不到 | 该符号经动态字符串反射调用但未纳入 `keep_symbols` | 先跑 `shield_doctor.py` 查看 `whitelist_audit`，补充至 `default_policy.toml` |
| 热更挂载返回 `ERR_ROLLBACK_SEQUENCE` 或脚本未生效 | `--seq` 小于等于已挂载最高序列号，或脚本补丁未加 `--allow-scripts` | 将热更 `--seq` 严格递增，确认授权后按需追加 `--allow-scripts` |
