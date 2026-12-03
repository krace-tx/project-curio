# Godot Env Sync · 跨版本工具链动态契约与可视化对齐插件

> 独立编辑器插件，自动解析当前引擎版本的工具链契约，通过宿主能力矩阵、统一 `Toolchain Root` 收纳目录与声明式预制体窗口完成 macOS / Windows 全平台巡检、一键补齐与配置回写。

```text
addons/godot_env_sync/
├── _doc_godot_env_sync.md                      # 本文档
├── plugin.cfg                                  # 插件清单
├── plugin.gd                                   # 顶层门面：工具栏挂载、菜单入口与启动漂移自检
├── model/                                      # 纯值对象与枚举契约
│   ├── env_sync_contract.gd                    # 引擎与工具链版本契约与默认路径/包名规则
│   ├── env_sync_paths.gd                       # Toolchain Root 与各组件路径值对象
│   └── env_sync_report.gd                      # 巡检快照、组件状态与版本漂移模型
├── core/                                       # 无 UI 依赖领域服务层
│   ├── env_host_profile.gd                     # macOS / Windows / Linux 宿主能力矩阵与路径工具
│   ├── env_contract_resolver.gd                # 解析 android_source.zip、本地源码与远程标签契约
│   ├── env_lock_store.gd                       # 读写 .godot/godot_env_lock.json 与版本漂移判定
│   ├── env_settings_gateway.gd                 # EditorSettings / ProjectSettings 与路径发现网关
│   ├── env_probe_service.gd                    # 按宿主能力裁剪的全平台组件巡检服务
│   ├── env_command_builder.gd                  # Unix / macOS 安装脚本生成器与平台分发器
│   ├── env_win_command_builder.gd              # Windows PowerShell 安装与构建脚本生成器
│   ├── env_shield_manifest_checker.gd          # Shield 定制模板指纹清单加载与漂移检测器
│   ├── env_shell_runner.gd                     # 跨平台非阻塞后台管道执行器
│   └── env_sync_service.gd                     # 环境同步无头应用门面
└── ui/                                         # 声明式 .tscn 预制体与哑视图层
    ├── env_editor_theme.gd                     # DPI 缩放、内置图标、字体与语义色板
    ├── env_toolbar_button.gd                   # 编辑器顶部工具栏状态徽章按钮
    ├── env_sync_dialog.tscn / .gd              # 薄窗口装配壳，编排子视图与 EnvSyncService
    └── components/
        ├── env_header_bar.tscn / .gd           # 顶部状态徽章与全局操作栏
        ├── env_path_row.tscn / .gd             # 可复用单行目录/文件输入与浏览叶组件
        ├── env_paths_panel.tscn / .gd          # Toolchain Root 与可折叠覆写路径卡片
        ├── env_action_cell_painter.gd          # 组件树 Action 列胶囊按钮与矢量图标绘制器
        ├── env_component_tree.tscn / .gd       # 分组状态矩阵视图与行内交互控制器
        └── env_terminal_panel.tscn / .gd       # 底部构建日志终端与进度条卡片
```

---

## 统一收纳目录结构

默认 `Toolchain Root` 为 `<Home>/Tools/godot-tools`，可由顶部表单或 `GODOT_TOOLCHAIN_HOME` 覆写：

```text
<ToolchainRoot>/
├── android-sdk/                                # 未配置已有 Android SDK 时的默认安装目录
├── keystores/debug.keystore                    # 统一调试签名，自动回写 EditorSettings
├── vulkan-sdk/<ver>/                           # 仅 macOS，MoltenVK 安装目录
└── godot-src/<git_tag>/                        # 按引擎版本隔离源码，本地与 CI 共用

<ProjectRoot>/build/templates/<git_tag>/        # 项目级定制模板与 shield_template.manifest.json 指纹清单
```

## 宿主能力裁剪

- **macOS**：展示 `Apple` 工具组、MinGW-w64 与 `macos`、`ios`、`android`、`windows`、`web` 五端 Shield 模板，并结合 `shield_template.manifest.json` 检测密钥或源码变更导致的过期模板。
- **Windows**：自动隐藏 `Apple`、`Vulkan SDK`、`MinGW-w64` 与苹果端模板，展示 `Windows` 工具组与 `windows`、`android`、`web` 三端 Shield 模板，后台统一调用 PowerShell 与跨平台 [build_custom_templates.py](../shield_exporter/native/scripts/build_custom_templates.py)。
- **Linux**：展示 `linuxbsd`、`windows`、`android`、`web` 四端 Shield 模板，统一按项目绑定 `build/master.skey` 执行构建。
