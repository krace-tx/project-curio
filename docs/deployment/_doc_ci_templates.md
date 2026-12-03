# 六端定制导出模板编译与 CI 流水线指南

> 启用 `ShieldExporter` 防解包加密打包时，客户端必须使用静态注入 `modules/shield` 与同批次多态头文件编译出的定制 Godot 发布模板，不可使用官方默认模板。本指南说明本地一键构建与 GitHub Actions 六端自动化矩阵。

---

## 一、 何时必须重建定制模板

发生以下任一变更时，必须重新编译并替换 `build/templates/` 中全部平台定制导出模板：

1. **首次搭建或轮换主密钥**：新生成 `build/master.skey` 会刷新白盒查找表、分片公钥与词法置换头文件。
2. **变更混淆策略或引擎补丁**：修改 `addons/shield_exporter/native/profiles/default_policy.toml` 中的 `routed_methods` 或更新 `engine-patches/*.patch` / `godot-module/shield`。
3. **升级 Godot 4.7.x 引擎版本**：切换官方分支标签时需要重新把微补丁和 `shield` 模块编入模板二进制。

---

## 二、 本地与跨机统一脚本 [`build_custom_templates.py`](../../addons/shield_exporter/native/scripts/build_custom_templates.py)

本地命令行、`Env Sync` 与 GitHub Actions 全部通过同一脚本驱动，按「CMake 编译 `shield-cli` / `shield-demo` / `shield-verify` ➔ 强制读取既有离线密钥 ➔ 运行 `codegen` ➔ 重置官方源码改动并严格打入 3 个补丁与 `modules/shield` ➔ 启动 SCons 编译并封装平台成品 ➔ 写出 `shield_template.manifest.json` 并运行 `shield-verify` 与 `audit`」流程执行。缺密钥时默认直接报错中止，绝不静默新建分裂密钥，仅首次建项显式传入 `--init-key` 时允许创建新密钥。

### 2.1 脚本参数速查

| 参数 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- |
| `--godot-src` | 否 | `<ToolchainRoot>/godot-src/<branch>` | 本地 Godot 源码根目录，可由 `GODOT_TOOLCHAIN_HOME` 覆盖 |
| `--clone` | 否 | 关闭 | 源码缺失或分支标签不一致时自动从官方仓库浅克隆或重置到目标标签 |
| `--branch` | 否 | `4.7.1-stable` | 目标 Godot 官方版本标签 |
| `--platform` | 否 | `macos` | 目标平台，支持 `windows`、`macos`、`linuxbsd`、`android`、`ios`、`web` |
| `--arch` | 否 | 按平台默认 | 指定架构，如 `macos` 传 `universal` 或 `arm64`，`windows` 传 `x86_64` |
| `--key` | 否 | 依次查 `--key`、`SHIELD_KEY_FILE`、`SHIELD_KEY_B64`、`build/master.skey` | 离线主密钥输入源 |
| `--init-key` | 否 | 关闭 | 仅首次建项缺失密钥时允许调用 `keygen` 初始化新密钥 |
| `--out` | 否 | `build/templates/<branch>` | 定制模板及 `shield_template.manifest.json` 输出目录 |
| `--jobs` | 否 | `8` | SCons 并行编译线程数 |

### 2.2 常用本地编译命令示例

```bash
# 1. 构建 macOS Universal 定制发布模板及 macos.zip，缺源码时自动同步 4.7.1-stable
python3 addons/shield_exporter/native/scripts/build_custom_templates.py \
  --clone \
  --branch 4.7.1-stable \
  --platform macos \
  --arch universal

# 2. 跨编译或本机构建 Windows x86_64 定制发布模板
python3 addons/shield_exporter/native/scripts/build_custom_templates.py \
  --clone \
  --branch 4.7.1-stable \
  --platform windows \
  --arch x86_64

# 3. 构建 Android 定制发布模板与 Gradle 源码包
python3 addons/shield_exporter/native/scripts/build_custom_templates.py \
  --clone \
  --branch 4.7.1-stable \
  --platform android

# 4. 构建 iOS 真机与模拟器合并 xcframework，并在本地含官方 ios.zip 时自动重打包 ios.zip
python3 addons/shield_exporter/native/scripts/build_custom_templates.py \
  --clone \
  --branch 4.7.1-stable \
  --platform ios
```

### 2.3 本地产物目录与导出预设映射

当前项目 `build/templates/4.7.1-stable/` 为项目级定制模板隔离目录，与 [`export_presets.cfg`](../../export_presets.cfg) 全部采用跨机项目相对路径绑定：

| 平台 | `build/templates/<tag>/` 产出文件名 | 导出预设绑定方式 |
| :--- | :--- | :--- |
| **macOS** | `macos.zip` 与原生二进制 | `custom_template/release` 固定填 `build/templates/4.7.1-stable/macos.zip` |
| **Windows** | `godot.windows.template_release.x86_64.exe` | `custom_template/release` 固定填相对路径 `.exe` |
| **Linux** | `godot.linuxbsd.template_release.x86_64` | 填入相对路径原生模板二进制 |
| **Android** | `android_release.apk` 与 `android_source.zip` | `custom_template/release` 与 `android_source_template` 同步填相对路径 |
| **iOS** | `ios.zip` 与 `libgodot.xcframework` | `custom_template/release` 固定填 `build/templates/4.7.1-stable/ios.zip` |
| **Web** | `*web*template_release*.zip` | 填入相对路径网页模板压缩包 |

---

## 三、 GitHub Actions 六端 CI 矩阵

工程已配备 [`.github/workflows/shield_templates.yml`](../../.github/workflows/shield_templates.yml)，通过 `workflow_dispatch` 指定 `godot_ref`，使用仓库 Secret `SHIELD_KEY_B64` 作为离线主密钥载体，全六端统一调用 `build_custom_templates.py` 并同步产出带 `shield_template.manifest.json` 指纹清单的模板 Artifact：

| CI Job | 运行环境 | 关键构建参数 | 上传产物 Artifact 名 |
| :--- | :--- | :--- | :--- |
| `windows-desktop` | `windows-latest` | 校验 `SHIELD_KEY_B64` 后调用 `--platform windows --arch x86_64/arm64` | `shield-template-windows-x86_64` / `arm64` |
| `macos-universal` | `macos-latest` | 调用 `--platform macos --arch universal` 产出通用模板及 `macos.zip` | `shield-template-macos-universal` |
| `linux-desktop` | `ubuntu-latest` | 安装 X11 / Wayland / Vulkan 依赖后调用 `--platform linuxbsd --arch x86_64` | `shield-template-linux-x86_64` |
| `android-mobile` | `ubuntu-latest` | Java 17 下调用 `--platform android` 自动生成 APK 与源码包 | `shield-template-android` |
| `ios-mobile` | `macos-latest` | 调用 `--platform ios` 打包真机与模拟器 `libgodot.xcframework` | `shield-template-ios-xcframework` |
| `web-wasm` | `ubuntu-latest` | Emscripten `3.1.64` 下调用 `--platform web` 编出 Wasm 发布包 | `shield-template-web-wasm32` |

> [!TIP]
> 在 GitHub Actions Settings 中配置团队主密钥的 Base64 密文为 `SHIELD_KEY_B64` 后，任意 CI 构建产出均可与本地打出的 `.spck` 完全对齐；缺失 Secret 时流程将立即快速失败，避免误产回退零公钥模板。

---

## 四、 编译排错与构建特性说明

1. **macOS 缺失 `Vulkan SDK` / `accesskit` / `angle` 依赖目录**：[`build_custom_templates.py`](../../addons/shield_exporter/native/scripts/build_custom_templates.py) 会自动探测 `~/VulkanSDK` 或调用源码内置 `install_vulkan_sdk_macos.sh` 安装 MoltenVK，并在缺失第三方 `bin/build_deps` 子目录时自动追加 `accesskit=no` 与 `angle=no`。
2. **Android Gradle 下载依赖偶发超时**：脚本默认附带 `-Djava.net.useSystemProxies=true` 并在失败后自动重试一次 `./gradlew generateGodotTemplates`。
3. **跨多平台连续编译清理还原**：脚本在同步官方精确标签后先执行 `git checkout -- .` 并清理旧 `modules/shield`，再严格执行 `git apply --check` 与 `git apply`，杜绝脏源码或静默跳过补丁。
