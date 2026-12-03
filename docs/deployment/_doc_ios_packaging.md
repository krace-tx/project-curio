# iOS 打包与 Xcode 归档指南

> 本指南描述 `Project Curio` 在 macOS 环境下从 Godot 导出 iOS Xcode 工程、接入硬件视频与 Spine 原生框架、装配 `Shield` 定制引擎静态库到 Xcode 真机调试与 App Store 归档分发的完整流程。

---

## 一、 导出与归档流水线

Godot 4 的 iOS 打包遵循先生成 Xcode 工程再签名归档的两段式链路，集成防解包加密后的完整流程如下：

```mermaid
flowchart LR
    A["Godot iOS 预设启用 export_project_only"] --> B["BuildIsolation 裁剪与原生库汇聚"]
    B --> C["生成 Xcode 工程与同级 .pck"]
    C --> D["ShieldExportPlugin 自动覆写加密 .pck"]
    D --> E["链接定制 libgodot.xcframework"]
    E --> F["Xcode Signing 与 Embed & Sign"]
    F --> G["真机调试或 Product Archive 导出 .ipa"]
```

---

## 二、 前置环境与导出预设基线

### 2.1 本机前置工具

- **macOS 工作站**与 **Xcode**：需提前安装完整 Xcode 及命令行工具 `xcode-select --install`。
- **Apple 开发者账号**：准备团队 `Team ID`、已登记的 `Bundle Identifier` 与对应描述文件。

### 2.2 `[preset.3]` 核心参数核对

[`export_presets.cfg`](../../export_presets.cfg) 中 `iOS` 预设当前基线参数如下：

| 配置项 | 当前配置或发版要求 | 说明 |
| :--- | :--- | :--- |
| **指令集与设备家族** | `architectures/arm64=true` · `targeted_device_family=2` | 仅支持 64 位真机；`2` 同时覆盖 iPhone 与 iPad |
| **最低系统版本** | `application/min_ios_version="15.0"` | 对齐项目运行库与媒体框架最低要求 |
| **团队与包标识** | 发版前须填入 `app_store_team_id` 与 `bundle_identifier` | 当前预设为空字符串，正式打包前务必补齐 |
| **工程导出模式** | 推荐设为 `application/export_project_only=true` | 导出为完整 `.xcodeproj` 后在 Xcode 内核查动态库嵌入与签名 |
| **加密模板关联** | `shield/enable=true` · `encrypt_pck=false` | 定制防解包版须挂载 [`_doc_ci_templates.md`](_doc_ci_templates.md) 编出的 `libgodot.xcframework` |

---

## 三、 原生插件与动态框架装配

### 3.1 视频硬件解码 [`addons/video_player_ios`](../../addons/video_player_ios/README.md)

- **工作方式**：通过 [`godot_video_player.gdip`](../../addons/video_player_ios/godot_video_player.gdip) 声明 `AVPlayer` 插件，打包预编译静态库 `godot_video_player.a`，自动链接系统 `AVFoundation.framework`、`AVKit.framework`、`CoreMedia.framework`、`UIKit.framework` 与 `-ObjC` 链接参数。
- **重编与校验**：在 Godot 导出面板 `Plugins` 栏勾选 `AVPlayer`；若修改了 [`src/`](../../addons/video_player_ios/README.md) 中的 Objective-C++ 源码，执行如下命令重新构建与核验 `_register_avplayer_types` 符号导出：

```bash
./addons/video_player_ios/build_ios.sh --check
GODOT_HEADERS=/path/to/godot ./addons/video_player_ios/build_ios.sh
```

### 3.2 Spine 2D 骨骼动态库 [`addons/spine_godot`](../../addons/spine_godot/spine_godot_extension.gdextension)

- iOS 端引用 `ios/libspine_godot.ios.template_debug.framework` 与 `ios/libspine_godot.ios.template_release.framework`。
- 打开导出的 `.xcodeproj` 后，必须在 **Target -> General -> Frameworks, Libraries, and Embedded Content** 中检查 `libspine_godot.*.framework` 的 Embed 列严格设置为 **`Embed & Sign`**，严禁保持 `Do Not Embed`。

---

## 四、 Xcode 配置、加密整合与归档分发

1. **在 Godot 导出 Xcode 工程**：在 **Project -> Export -> iOS** 确认启用 `AVPlayer`、`shield/enable=true`、正式包 `custom_features` 留空不含 `perf_overlay`，导出目标路径选择如 `build/ios/project_curio.xcodeproj`。
2. **确认加密包覆盖**：[`shield_export_plugin.gd`](../../addons/shield_exporter/editor/pipeline/shield_export_plugin.gd) 会在导出收尾自动把加密生成的 `.spck` 覆写至同目录 `.pck`；若使用加密模式，在 Xcode 工程中确保链接嵌入的是包含 `modules/shield` 的定制 `libgodot.xcframework`。
3. **配置签名与图标隐私项**：
   - 在 Xcode 选中主 Target，于 **Signing & Capabilities** 勾选自动签名、选择 `Team` 并核对 `Bundle Identifier`。
   - 根据实际接入权限与 App Store Connect 问卷，在 Godot 导出预设 `privacy/*` 补全麦克风、相机、相册描述与文件时间戳 / 磁盘空间访问理由枚举。
4. **真机调试与上传**：
   - 真机调试：顶部设备选中已连接测试机，使用 `Cmd + R` 安装运行。
   - 正式归档：顶部设备切换为 **Any iOS Device**，执行 **Product -> Archive**，于 Organizer 窗口分发至 TestFlight 或 App Store Connect。

---

## 五、 常见问题排查

1. **真机启动瞬间闪退并触发 `SIGABRT` 且提示 `dyld: Library not loaded`**：检查 Xcode 中 `libspine_godot.*.framework` 是否被设为 `Do Not Embed`，将其改为 **Embed & Sign** 后重新编译即可。
2. **自定义隐私 API 审核告警**：核查 `export_presets.cfg` 中 `privacy/file_timestamp_access_reasons`、`system_boot_time_access_reasons`、`disk_space_access_reasons` 等选项与 `PrivacyInfo.xcprivacy` 清单是否与实际引擎插件调用一致。
3. **点击播放视频后黑屏无原生控制器**：核查导出预设 `Plugins` 中 `AVPlayer` 是否已启用，并检查 Xcode 链接标记是否包含 `-ObjC`。
