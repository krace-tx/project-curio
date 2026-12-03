# Deployment · 全平台打包与发布总纲

> `Project Curio` 基于 Godot 4.7.1 构建，整合了自动工具链巡检 `GodotEnvSync`、导出资源裁剪 `BuildIsolation`、防反编译白盒加密套件 `ShieldExporter` 与多端原生媒体及平台插件，覆盖桌面端、移动端与网页端完整发布链路。

---

## 一、 部署文档拓扑导航

| 文档 | 核心职责 | 适用角色 |
| :--- | :--- | :--- |
| [`_doc_deployment.md`](_doc_deployment.md) | 打包流水线总览、六端能力矩阵、`.exportignore` 裁剪与发版终检清单 | 全员与发布负责人 |
| [`_doc_shield_packaging.md`](_doc_shield_packaging.md) | `ShieldArchive` 防解包机制实现、白盒加密打包流程与热更防踩坑红线 | 客户端、安全与构建维护 |
| [`_doc_desktop_packaging.md`](_doc_desktop_packaging.md) | Windows / macOS / Linux 导出参数、FFmpeg / Spine 依赖与 Steam 发行规范 | 桌面端发布人员 |
| [`_doc_android_packaging.md`](_doc_android_packaging.md) | OpenJDK 17、SDK 36 / NDK 29 环境对齐、Gradle 模板、AAR 视频硬解与 APK / AAB 打包 | Android 构建与测试人员 |
| [`_doc_ios_packaging.md`](_doc_ios_packaging.md) | Xcode 工程导出、AVPlayer 静态库与 Spine 动态框架签名归档流程 | iOS 构建与上架人员 |
| [`_doc_ci_templates.md`](_doc_ci_templates.md) | 本地 [`build_custom_templates.sh`](../../addons/shield_exporter/native/scripts/build_custom_templates.sh) 与 GitHub Actions 六端定制加密模板构建 | 引擎工具链与 CI 维护 |

关联核心配置与插件文档：

- 导出裁剪规则：[`.exportignore`](../../.exportignore) 与 [`_doc_build_isolation.md`](../../addons/build_isolation/_doc_build_isolation.md)
- 导出预设配置：[`export_presets.cfg`](../../export_presets.cfg) 与工程配置 [`project.godot`](../../project.godot)
- 工具链对齐插件：[`_doc_godot_env_sync.md`](../../addons/godot_env_sync/_doc_godot_env_sync.md)
- Steam 自动化发版插件：[`_doc_steam_publisher.md`](../../addons/steam_publisher/_doc_steam_publisher.md)
- 防反编译插件体系：[`_doc_shield_exporter.md`](../../addons/shield_exporter/_doc_shield_exporter.md)、[`_doc_shield.md`](../../addons/shield_exporter/native/_doc_shield.md)
- 运行时 QA 性能监控：[`_doc_perf_stat.md`](../../addons/perf_stat/_doc_perf_stat.md)

---

## 二、 全链路打包流水线总览

每次执行 `Project -> Export` 导出时，编辑器插件链按如下顺序协同完成校验、裁剪、原生库绑定与防解包加密落盘：

```mermaid
flowchart LR
    A["Env Sync 环境巡检对齐"] --> B["BuildIsolation 反向依赖扫描"]
    B --> C[".exportignore 物理剥离研发产物"]
    C --> D["原生插件与 GDExtension 随包汇聚"]
    D --> E["Godot 导出产物生成"]
    E --> F["ShieldExportPlugin 调用 shield-cli"]
    F --> G["四趟反 AI 混淆与分页加密封装"]
    G --> H["按六端宿主约定覆写或内嵌 .spck"]
```

---

## 三、 六端平台与原生扩展支持矩阵

当前 [`export_presets.cfg`](../../export_presets.cfg) 已预设 `Windows Desktop`、`macOS`、`Android`、`iOS` 四端配置；`Linux` 与 `Web` 已在原生插件及 CI 模板体系就绪，按需在导出面板新增对应预设即可。

| 目标平台 | 默认架构与渲染 | 视频解码通道 | 平台与骨骼扩展 | 加密交付形态 | 定制加密模板产物 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Windows** | `x86_64` · `D3D12` | [`addons/ffmpeg`](../../addons/ffmpeg/export_plugin.gd) | `GodotSteam` + `Spine` | `.spck` 覆写 `.pck` 或内嵌单文件 `.exe` 尾标 | `windows*template_release*` |
| **macOS** | `universal` · `Vulkan / MoltenVK` | `FFmpeg` + `AV` 系统能力 | `GodotSteam` + `Spine` | 加密 `.pck` 自动写入 `.app/Contents/Resources/` | `godot.macos.template_release.universal` 或 `arm64` |
| **Linux** | `x86_64` · `Vulkan` | [`addons/ffmpeg`](../../addons/ffmpeg/export_plugin.gd) | `GodotSteam` + `Spine` | `.spck` 覆写 `.pck` 或内嵌可执行文件尾标 | `linuxbsd*template_release*` |
| **Android** | `arm64-v8a` · `Vulkan` | [`addons/video_player_android`](../../addons/video_player_android/README.md) | `GodotSteam` + `Spine` | `APK` / `AAB` 资产流封装加密包 | `android_release.apk` 与 `android_source.zip` |
| **iOS** | `arm64` · `Metal` | [`addons/video_player_ios`](../../addons/video_player_ios/README.md) | `Spine` | 覆写 Xcode 工程同级 `.pck` 后归档 `.ipa` | `libgodot.xcframework` |
| **Web** | `wasm32` · `WebGL / WebGPU` | 引擎 Web 兼容通道 | `Spine` | 同目录加密 `.pck` 替换明文包 | `web*template_release*.zip` |

---

## 四、 导出裁剪与特性标签策略

### 4.1 物理剥离规则

根目录 [`.exportignore`](../../.exportignore) 由 `ExportIgnoreGuard` 在导出期执行，确保开发期调试与发布包零残留完全兼容：

- **测试与演练目录**：`src/test/` 在所有导出预设中自动剔除，编辑器内仍可随时运行场景。
- **纯编辑器与 MCP 插件**：`addons/build_isolation/`、`addons/godot_mcp/`、`addons/blender_mcp/`、`addons/locate_in_filesystem/`、`addons/godot_env_sync/`、`addons/steam_publisher/` 全量剥离。
- **白盒安全套件精准保留**：先忽略 `addons/shield_exporter/` 全目录，再通过 `!addons/shield_exporter/runtime/` 取反放行 [`shield_runtime.gd`](../../addons/shield_exporter/runtime/shield_runtime.gd)；底层 C++ 源码由 [`addons/shield_exporter/native/.gdignore`](../../addons/shield_exporter/native/.gdignore) 在编辑器阶段即完全屏蔽。
- **性能浮层自启动入口剔除**：`addons/perf_stat/plugin.cfg` 与 `addons/perf_stat/plugin.gd` 在导出时剥离，保留无内部耦合的轻量门面 [`perf_stat.gd`](../../addons/perf_stat/perf_stat.gd)。

### 4.2 条件特性标签 `[!perf_overlay]`

| 发布场景 | `custom_features` 设置 | `addons/perf_stat/internal/` 去留 | 实际效果 |
| :--- | :--- | :--- | :--- |
| **正式对外发布包** | 不填写 `perf_overlay` | 自动随 `.exportignore` 物理删除 | 零调试 UI 体积与零残留风险 |
| **QA 真机性能压测包** | 填写 `perf_overlay` | 完整打入加密包体 | 按 `F3` / `F5` / 三指手势随时唤起性能浮层 |

---

## 五、 凭据安全边界与发版前终检清单

### 5.1 Git 忽略与严禁入库文件

以下敏感凭据与构建中间产物已在 [`.gitignore`](../../.gitignore) 强制拦截，严禁手动强制提交至代码仓库：

- **导出签名凭据**：`export_credentials.cfg`，存放 Android Release Keystore 密码、Apple Team ID 与证书标识。
- **加密根私钥与还原映射**：`*.skey` 如 `build/master.skey` 与 `shield.map` 如 `build/shield.map`，丢失将导致无法验证热更或还原线上混淆堆栈，泄漏则破坏白盒密钥体系。
- **成品安装包与临时构建**：`*.pck`、`*.spck`、`*.vbc`、`*.apk`、`*.aab`、`*.ipa` 及 `/build/` 目录，同时白名单放行 `addons/` 下跨平台预编译 `.dll` / `.so` / `.dylib` / `.framework` / `.a` / `.aar` / `.wasm`。

### 5.2 发版前逐项核对清单

1. **包名与版本**：确认对应平台的包名或 Bundle Identifier、主版本号与构建递增号已脱离示例占位符。
2. **自定义加密模板**：正式发布预设务必指定与当前 `build/master.skey` 同批次编译的 `custom_template/release`，禁止混用官方明文默认模板。
3. **官方加密关闭**：确认导出预设内 `encrypt_pck=false` 与 `encrypt_directory=false`，仅保留 `shield/enable=true`。
4. **平台必需权限**：Android 如启用联网请求必须勾选 `internet` 与 `access_network_state`；iOS 如涉及权限或第三方库需完善隐私说明。
5. **合规与测试隔离**：正式 Steam 发版替换或按需处理根目录 [`steam_appid.txt`](../../steam_appid.txt) 中的测试 AppID `480`；正式包关闭 `perf_overlay` 特性标签并核查控制台无 `[ExportIgnore] Reverse dependency leak` 断链报错。
