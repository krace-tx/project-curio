# Addon · SteamPublisher

> 原生单目录自包含 Godot 4.7 Steamworks 发行档位同步、跨平台无头导出、PE DRM 加壳与 SteamPipe 零拷贝上传插件。

```text
addons/steam_publisher/
├── _doc_steam_publisher.md                     # 本文档
├── plugin.cfg                                  # 插件注册清单
├── plugin.gd                                   # 工具栏按钮、菜单入口与主窗口装配门面
├── model/                                      # 纯值对象契约层
│   ├── steam_edition_profile.gd                # 单档位 AppID 与三端 DepotID 模型
│   ├── steam_publish_config.gd                 # 全局发行配置与运行门控派生规则
│   ├── steam_build_status.gd                   # 导出目录指标与预设健康度快照
│   └── steam_publish_request.gd                # 单次上传命令参数包
├── core/                                       # 无 UI 依赖领域服务层
│   ├── steam_config_store.gd                   # ConfigFile 与 EditorSettings 双端存储网关
│   ├── steam_config_syncer.gd                  # 幂等同步 steam_appid.txt、ProjectSettings 与五重上传防呆门禁
│   ├── steam_preset_inspector.gd               # 直接解析 export_presets.cfg 预设、导出路径与只读合规状态
│   ├── steam_pe_inspector.gd                   # 原生 FileAccess 解析 Windows PE 节表检测 .bind 节并备份原文件
│   ├── steam_artifact_sanitizer.gd             # 清理脏文件、隔离符号文件并自动解包跨端 macOS .zip 为 .app
│   ├── steam_vdf_renderer.gd                   # 无 BOM 动态渲染 AppBuild 与 DepotBuild VDF，直指 build/<platform>
│   ├── steam_cmd_locator.gd                    # 多级寻址 SteamCMD 并支持一键拉取官方安装包至 ToolchainRoot
│   ├── steam_shell_runner.gd                   # 跨平台后台流式管道与系统交互终端拉起器
│   └── steam_publisher_service.gd              # 导出、安装与上传全链路编排门面
├── ui/                                         # 声明式 .tscn 预制体与哑视图层，配色对齐 Godot 4.7 Modern 主题
│   ├── i18n/
│   │   └── steam_editor_i18n.gd                # 自动跟随编辑器界面语言的中繁英三语字典服务
│   ├── steam_editor_theme.gd                   # 动态采样 EditorTheme 中性色阶、无边框卡片与沉浸式深色标题栏
│   ├── steam_toolbar_button.gd                 # 编辑器右上角发布台状态按钮
│   ├── steam_publisher_dialog.tscn / .gd       # 发布台主窗口薄装配壳
│   └── components/
│       ├── steam_header_bar.tscn / .gd         # 顶部状态徽章、参数抽屉开关与全局操作栏
│       ├── steam_build_card.tscn / .gd         # 左栏：发行版本、原生导出预设、构建状态与导出卡
│       ├── steam_upload_form.tscn / .gd        # 右栏：登录账号、发布分支、版本说明与上传卡
│       ├── steam_settings_drawer.tscn / .gd    # 折叠抽屉：工具路径、档位编号与安全加固策略
│       └── steam_terminal_panel.tscn / .gd     # 底部全宽输出日志终端与进度条
├── cli/
│   └── steam_upload_cli.gd                     # CI 与命令行无头构建上传入口
└── steampipe/
	├── .gdignore                               # 屏蔽编辑器资源扫描与导入
	└── templates/                              # app_build_template.vdf 与 depot_build_template.vdf
```

---

## 一、 核心架构机制

- **唯一事实源双向联动**：切换 `试玩版`、`正式版`、`测试版` 或 `离线免验` 时，[`SteamConfigSyncer`](core/steam_config_syncer.gd) 自动覆写工程根目录 `steam_appid.txt` 并同步 `ProjectSettings` 中的 `steam/initialization/app_id` 与 `steam/store/wishlist_app_id`，供任意运行时 Steam 鉴权模块读取。
- **上传五重防呆拦截**：离线免验模式锁止、`Spacewar 480` 档位锁止、正式 `AppID` 与平台 `DepotID` 完整性校验、导出产物就绪核验，以及单端直推 `default` 正式分支前的平台互踢二次确认。
- **零二次拷贝 VDF 映射**：[`SteamVdfRenderer`](core/steam_vdf_renderer.gd) 将 `ContentRoot` 直接指向所选预设 `export_path` 所在目录，免除百兆至数十吉字节包体的冗余复制。
- **原生 PE 检测与单会话 DRM 串联**：[`SteamPeInspector`](core/steam_pe_inspector.gd) 通过 `FileAccess` 读取偏移 `0x3C` 及节表判定 `.exe` 是否已含 `.bind` 节；未加壳时先归档 `.unwrapped` 备份至 `build/symbols/<edition>/windows/`，随后在同一 `steamcmd` 会话内串联 `+login`、`+drm_wrap` 与 `+run_app_build`，无需二次输入验证码。
- **原生预设直连与只读合规体检**：[`SteamPresetInspector`](core/steam_preset_inspector.gd) 全部统一读取 `export_presets.cfg` 中的预设列表与 `export_path`，默认执行只读合规巡检并通过 `EditorExport.export_presets_updated` 信号实时同步原生导出面板变更，仅在无头 CLI 传入 `--align-preset` 时按需覆写预设。

---

## 二、 命令行无头调用

```bash
# 指定导出预设并开启 --align-preset 自动对齐合规参数后导出正式包体
godot --headless --path . -s res://addons/steam_publisher/cli/steam_upload_cli.gd -- --edition=full_game --platform=windows --preset="Windows Desktop" --align-preset --export-only

# 一键导出并执行预检模式校验 VDF
godot --headless --path . -s res://addons/steam_publisher/cli/steam_upload_cli.gd -- --edition=demo --platform=macos --export --user=your_account --preview

# 直推已导出的包体至 internal_test 测试分支
godot --headless --path . -s res://addons/steam_publisher/cli/steam_upload_cli.gd -- --edition=full_game --platform=windows --user=your_account --branch=internal_test
```
