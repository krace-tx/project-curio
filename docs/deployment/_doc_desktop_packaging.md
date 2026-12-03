# 桌面端 Windows / macOS / Linux 与 Steam 打包指南

> 本指南说明 `Project Curio` 在 Windows、macOS、Linux 三大桌面平台的导出预设配置、原生媒体与骨骼动态库随包规则、防解包加密形态以及 Steam 渠道发行规范。

---

## 一、 桌面端公共工程基线

基于 [`project.godot`](../../project.godot) 与 [`export_presets.cfg`](../../export_presets.cfg)，三端共享以下运行时规格：

- **渲染与显示**：`4.7 Forward Plus` 管线，基准视口 `1920 x 1080`，拉伸模式 `canvas_items / expand`。
- **物理与沙盒**：`120 Hz` 物理步进配 `Jolt Physics`；开启自定义用户目录 `user://` 独立存档路径 `project_curio`。
- **桌面纹理压缩**：`Windows Desktop` 已开启 `texture_format/s3tc_bptc=true`，确保高质量桌面贴图直接进入 VRAM 压缩格式。
- **QA 性能监控开关**：仅内测包在 `custom_features` 添加 `perf_overlay`，正式发布留空以物理剔除 `addons/perf_stat/internal/`。

---

## 二、 Windows Desktop 打包指南

对应 [`export_presets.cfg`](../../export_presets.cfg) 中 `preset.0`，核心参数与随包原生组件如下：

| 配置项 | 推荐值与真实配置 | 说明 |
| :--- | :--- | :--- |
| **目标架构与图形驱动** | `x86_64` · `rendering_device/driver.windows="d3d12"` | 默认优先启用 Direct3D 12 现代渲染后端 |
| **控制台包装器** | 正式包建议设为 `debug/export_console_wrapper=0` | 当前预设为 `1`，对玩家发行建议关闭黑框终端窗口 |
| **加密打包模式** | `encrypt_pck=false` · `shield/enable=true` | 交由 `ShieldExportPlugin` 产出 `.spck` 加密归档 |
| **单文件内嵌可选** | `binary_format/embed_pck=false` 或 `true` | 为 `false` 时用 `.spck` 覆写同级 `.pck`；为 `true` 时通过 `shield-cli embed` 写进 `.exe` 尾标 |

### 随包原生插件动态库

- **视频解码 `addons/ffmpeg`**：[`export_plugin.gd`](../../addons/ffmpeg/export_plugin.gd) 自动在 `win64` 导出目录随包写入 `avutil-58.dll`、`swresample-4.dll`、`swscale-7.dll`、`avcodec-60.dll`、`avformat-60.dll`、`avfilter-9.dll` 及对应版本 `libgdffmpeg.windows.*.x86_64.dll`。
- **Steam 集成 `addons/godotsteam`**：[`godotsteam.gdextension`](../../addons/godotsteam/godotsteam.gdextension) 自动随包写入 `steam_api64.dll` 与 `libgodotsteam.windows.*.dll`。
- **2D 骨骼 `addons/spine_godot`**：[`spine_godot_extension.gdextension`](../../addons/spine_godot/spine_godot_extension.gdextension) 自动随包写入 `libspine_godot.windows.*.x86_64.dll`。

> [!NOTE]
> 发布正式 Steam 与独立 PC 版时，若选用定制加密模板，需填入对应 `shield-template-windows-x86_64` 产物作为 `custom_template/release`，避免加载未包含 `modules/shield` 的官方明文模板。

---

## 三、 macOS 打包指南

对应 [`export_presets.cfg`](../../export_presets.cfg) 中 `preset.1`，本地已预编译 `build/templates/godot.macos.template_release.arm64` 单架构测试模板；正式跨芯片分发推荐使用 `universal` 通用二进制模板。

| 配置项 | 推荐值与约束 | 说明 |
| :--- | :--- | :--- |
| **架构与最低版本** | `universal` · `x86_64 11.00` · `arm64 13.00` | 同时兼容 Apple Silicon 与 Intel Mac |
| **渲染驱动依赖** | Vulkan / MoltenVK | 编译定制模板时须随带 `VULKAN_SDK` 或官方安装脚本产物 |
| **应用包注入机制** | `ShieldExportPlugin` 自动处理 `.app` 束 | 自动把加密 `.spck` 拷贝为 `<AppName>.app/Contents/Resources/<AppName>.pck` 并清理散落 `.spck` |
| **Bundle ID 与版本** | `application/bundle_identifier` 必填唯一标识 | 发版前填写正式反域名包名、`short_version` 与 `version` |
| **代码签名与公证** | `codesign/codesign=3` · `notarization/notarization` | 正式上架或外网分发须绑定 `apple_team_id`、Developer ID 证书并开启 Apple 公证 |

### 原生扩展与签名注意点

- [`godotsteam.gdextension`](../../addons/godotsteam/godotsteam.gdextension) 携带 `libgodotsteam.macos.template_release.dylib` 与 `libsteam_api.dylib`。
- [`spine_godot_extension.gdextension`](../../addons/spine_godot/spine_godot_extension.gdextension) 携带 `libspine_godot.macos.template_release.framework`。
- [`ffmpeg.gdextension`](../../addons/ffmpeg/ffmpeg.gdextension) 声明了 `libgdffmpeg.macos.*.framework` 与 6 个 `libav*.dylib`；开启签名或公证前须核验 `.app/Contents/Frameworks/` 下全部 `.framework` 与 `.dylib` 均已完成硬化运行时重签，避免 Gatekeeper 拦截动态库加载。

---

## 四、 Linux Desktop 打包指南

当前 [`export_presets.cfg`](../../export_presets.cfg) 尚未预设 Linux 条目，如面向 SteamOS / Steam Deck 或桌面 Linux 发行，可在导出面板新增 `Linux` 预设后按以下规格配置：

- **目标架构与模板**：选用 `x86_64`，正式加密版挂载 CI 产物 `shield-template-linux-x86_64`，保持 `encrypt_pck=false` 与 `shield/enable=true`。
- **加密落地方式**：与 Windows 一致，开启 `embed_pck=true` 时自动执行 `shield-cli embed` 合成单文件可执行程序，否则用 `.spck` 覆写同目录 `.pck`。
- **随包原生库**：[`addons/ffmpeg/export_plugin.gd`](../../addons/ffmpeg/export_plugin.gd) 自动随包 6 个 `libav*.so` 与 `libgdffmpeg.linux.*.so`；[`godotsteam.gdextension`](../../addons/godotsteam/godotsteam.gdextension) 与 [`spine_godot_extension.gdextension`](../../addons/spine_godot/spine_godot_extension.gdextension) 分别附带 `libsteam_api.so` 与 `libspine_godot.linux.*.so`。

---

## 五、 Steam 自动化发布与排查 FAQ

### 5.1 `SteamPublisher` 发布台与无头 CLI

桌面端 Steam 打包与上传统一收口至 [`addons/steam_publisher/`](../../addons/steam_publisher/_doc_steam_publisher.md)：

- **编辑器可视化发布**：点击编辑器右上角 `发布台` 按钮或菜单 `Project -> Tools -> Steam发布`，切换 `试玩版` / `正式版` / `测试版` 与 `Windows` / `macOS` / `Linux`，一键完成无头导出、符号隔离、PE `.bind` 检测加壳、零拷贝 VDF 渲染及终端交互或后台静默上传。
- **CI 命令行直推**：调用 [`steam_upload_cli.gd`](../../addons/steam_publisher/cli/steam_upload_cli.gd) 执行跨平台无头导出与 SteamPipe 上传。

### 5.2 `steam_appid.txt` 处理规则

仓库根目录 [`steam_appid.txt`](../../steam_appid.txt) 当前写入的是 Valve 公共测试 ID `480`：

- **本地研发与直启调试**：保留该文件即可在脱离 Steam 客户端启动按钮的情况下通过 `Steam.steamInitEx` 初始化测试态。
- **正式提交 SteamPipe Depot**：**严禁把写有 `480` 的测试 [`steam_appid.txt`](../../steam_appid.txt) 原样留存在发布包根目录下**，正式发行包应删除该文件或由 Steamworks 正式审核后替换为游戏专属正式 AppID，确保由 Steam 客户端注入真实应用身份并开启对应 Steam Cloud 云存档隔离。

### 5.3 常见问题排查

1. **Windows 导出启动弹窗提示找不到 `avcodec-60.dll` 或 `steam_api64.dll`**：确认对应插件在 `Project Settings -> Plugins` 中保持启用，且发布压缩包完整保留与主 `.exe` 同级的全部 `.dll` 文件。
2. **macOS 外发启动被提示已损坏或动态库校验失败**：在未完成 Apple Developer ID 签名公证的纯内测机器上，需核对 `.app` 内全部 `.dylib` 与 `.framework` 签名团队 ID 一致，或按内测流程重新执行 `codesign --deep` 完整重签。
3. **开启 `embed_pck=true` 后双击无法加载加密资产**：检查 `custom_template/release` 是否指向 `Shield` 定制编译模板，且与最近一次 `master.skey` 同步重新编译。
