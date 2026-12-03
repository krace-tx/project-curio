# iOS Native Video Player Plugin (AVPlayer)

本插件底座用于在 iOS 导出时接管全屏视频播放，调用 Apple iOS 平台原生硬件加速解码框架（AVFoundation / AVKit）。

## 特性
* **硬件优先**：调用 Apple 芯片专属解码通道，降低 CPU 软解负担；实际能力取决于设备；
* **系统框架解码**：直接链接 iOS 系统内置 `AVFoundation.framework` 与 `AVKit.framework`，无需打包 FFmpeg 解码库；
* **原生 UI 控件**：内嵌 `AVPlayerViewController`，支持原生手势、跳过按钮与全屏响应；
* **Godot 4 官方规范**：提供标准的 `plugin.cfg`、`export_plugin.gd` 与 `.gdip` 插件描述。

## 目录结构
```text
addons/video_player_ios/
├── plugin.cfg                  # Godot 插件配置
├── export_plugin.gd            # Godot 导出插件 (自动注册 .gdip 插件)
├── godot_video_player.gdip     # Godot iOS 插件清单 (自动链接 AVFoundation/AVKit)
├── godot_video_player.a        # 由 build_ios.sh 生成的静态库 (arm64 真实设备支持)
├── build_ios.sh                # 本地编译脚本
├── src/                        # 完整原生源码
│   ├── GodotVideoPlayer.h
│   └── GodotVideoPlayer.mm
└── README.md                   # 本文档
```

## 导出与编译说明

> **自动注入**：本插件通过 Godot 4.7 官方 `EditorExportPlugin` Apple Embedded 接口在 iOS 导出阶段自动注入 `godot_video_player.a`、系统框架与 `dummy.cpp` 初始化钩子，无需将文件拷贝至 `res://ios/plugins/`。

若修改了 Objective-C++ 源码或升级了 Godot 引擎版本，需使用对应版本的 Godot 源码头文件重新构建，并保持 `IOS_MIN_VERSION=15.0`：

```bash
# 校验现有静态库有效性与符号导出
./addons/video_player_ios/build_ios.sh --check

# 重新构建静态库
GODOT_HEADERS=/path/to/godot-src/4.7.1-stable ./addons/video_player_ios/build_ios.sh
```

1. 确保项目设置中已启用 `GodotVideoPlayerIOS` 插件；
2. 导出 iOS Xcode 工程时，插件会自动将 `godot_video_player.a` 复制至导出目录、链接 `AVFoundation` / `AVKit` / `CoreMedia` / `UIKit` 与 `-ObjC`，并向 `dummy.cpp` 写入 `register_avplayer_types()` 注册调用；
3. 运行期 `NativeMobileVideoAdapter` 通过 `Engine.has_singleton("AVPlayer")` 自动接管原生全屏硬件播放。
