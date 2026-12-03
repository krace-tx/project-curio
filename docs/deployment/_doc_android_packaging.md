# Android 打包与导出环境配置指南

> 本指南面向 `Project Curio` 在 Godot 4.7.1 + macOS / 桌面工作站环境下完成 Android 工具链对齐、Gradle 原生视频解码与骨骼插件集成、防解包加密配置以及 `.apk` / `.aab` 发布导出。

---

## 一、 Godot 4.7.1 工具链版本契约

根据工程 [`android/build/config.gradle`](../../android/build/config.gradle)、[`android/.build_version`](../../android/.build_version) 与工具链巡检契约 [`env_sync_contract.gd`](../../addons/godot_env_sync/model/env_sync_contract.gd)，本项目锁定的 Android 构建基线如下：

| 组件名称 | 锁定版本与要求 | 配置与校验来源 |
| :--- | :--- | :--- |
| **引擎模板基线** | `4.7.1.stable` | [`android/.build_version`](../../android/.build_version) |
| **Java SDK** | `OpenJDK 17` | 必须使用 JDK 17，高版本 JDK 会触发 Gradle 字节码版本不兼容报错 |
| **Android Gradle Plugin** | `8.6.1` | [`android/build/config.gradle`](../../android/build/config.gradle) |
| **Kotlin 版本** | `2.1.21` | [`android/build/config.gradle`](../../android/build/config.gradle) |
| **Compile SDK / Target SDK** | `36` | `platforms;android-36` |
| **Min SDK** | `24` | 最低支持 Android 7.0 |
| **Build Tools** | `36.1.0` | `build-tools;36.1.0` |
| **Android NDK** | `29.0.14206865` | `ndk;29.0.14206865` |
| **CMake** | `3.22.1` | `cmake;3.22.1` |

---

## 二、 推荐配置方式：使用 `Env Sync` 一键对齐环境

本项目内置了无头环境巡检与修复插件 [`_doc_godot_env_sync.md`](../../addons/godot_env_sync/_doc_godot_env_sync.md)，团队新成员拉取项目后优先通过编辑器菜单自动完成环境对齐：

1. 在 Godot 顶部菜单点击 **Project -> Tools -> Env Sync** 打开环境对齐窗口。
2. 插件会自动解析当前引擎 `android_source.zip` 与本地契约，逐项检测 Java 17、Android SDK Platform-Tools、`platforms;android-36`、`build-tools;36.1.0`、`ndk;29.0.14206865`、`cmake;3.22.1` 与导出模板状态。
3. 点击缺失项行内安装按钮或顶部 **Align All**，等待后台安装完成后自动回写 `EditorSettings` 导出路径与 `.godot/godot_env_lock.json` 版本锁。

---

## 三、 手工配置全流程

如在无图形界面的 CI 构建机或离线环境下手工搭建，按以下四步配置：

### 3.1 安装并固定 OpenJDK 17

```bash
brew install openjdk@17
cat << 'EOF' >> ~/.zshrc
export JAVA_HOME="/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home"
export PATH="$JAVA_HOME/bin:$PATH"
EOF
source ~/.zshrc
javac -version
```

在 Godot **Editor -> Editor Settings -> Export -> Android** 中将 `Java SDK Path` 指向 `/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home`。

### 3.2 安装 SDK 36、NDK 29 与 CMake 3.22.1

```bash
cat << 'EOF' >> ~/.zshrc
export ANDROID_HOME="$HOME/Library/Android/sdk"
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"
EOF
source ~/.zshrc

sdkmanager "platform-tools" "platforms;android-36" "build-tools;36.1.0" "ndk;29.0.14206865" "cmake;3.22.1"
```

在 Godot **Editor Settings -> Export -> Android** 将 `Android SDK Path` 指向 `/Users/<用户名>/Library/Android/sdk`。

### 3.3 签名证书配置

- **本地调试证书**：若 `~/.android/debug.keystore` 不存在，使用如下命令生成并填入编辑器设置 `Debug Keystore`，用户 `androiddebugkey`，密码 `android`：

```bash
keytool -genkey -v -keystore ~/.android/debug.keystore \
  -storepass android -alias androiddebugkey -keypass android \
  -keyalg RSA -keysize 2048 -validity 10000 \
  -dname "CN=Android Debug,O=Android,C=US"
```

- **正式发布证书**：使用 `keytool` 生成团队发布 `.keystore` 后置于安全受控位置，并在导出面板填写 Release Keystore 路径、别名与密码。Godot 会把密码保存在 [`export_presets.cfg`](../../export_presets.cfg) 之外的 `export_credentials.cfg` 中，该文件已被 [`.gitignore`](../../.gitignore) 屏蔽，严禁明文入库。

---

## 四、 Gradle 构建模板与原生插件集成

项目根目录已安装 `4.7.1.stable` 版 `android/build/` 原生模板；使用以下原生硬件与扩展能力时须核查配置：

1. **视频硬件解码 [`addons/video_player_android`](../../addons/video_player_android/README.md)**：
   - 仓库已预置 `godot_video_player.aar`，通过 [`godot_video_player.gdap`](../../addons/video_player_android/godot_video_player.gdap) 注册 `GodotVideoPlayer` 单例并由 Gradle 拉取 `androidx.media3:media3-exoplayer:1.2.0` 与 `media3-ui:1.2.0`。
   - 当前 [`export_presets.cfg`](../../export_presets.cfg) 的 `[preset.2]` 默认 `gradle_build/use_gradle_build=false`；**正式打入原生 AAR 视频插件或定制权限清单时，必须勾选 `Use Gradle Build` 并启用 `GodotVideoPlayer` 插件**。
   - 若修改过 Java 源码，执行如下脚本校验证书与字节码完整性：

```bash
./addons/video_player_android/build_android.sh --check
```

2. **Spine 2D 骨骼与 Steam 移动端库**：
   - [`spine_godot_extension.gdextension`](../../addons/spine_godot/spine_godot_extension.gdextension) 已内置 `arm64` 与 `x86_64` `.so` 产物。
   - [`project.godot`](../../project.godot) 已默认开启 `textures/vram_compression/import_etc2_astc=true`，保障移动端贴图以硬件压缩纹理进入显存。

---

## 五、 导出预设核对、加密打包与常见排错

### 5.1 `[preset.2]` 正式发版必改项

当前 [`export_presets.cfg`](../../export_presets.cfg) 中 Android 预设尚处于初始骨架状态，正式发布前务必完成以下调整：

- **修改占位包名**：将 `package/unique_name="com.example.$genname"` 替换为项目正式唯一包名，并填写 `package/name`、`version/code` 与 `version/name`。
- **按需开启系统权限**：当前 `permissions/internet`、`permissions/access_network_state` 与 `permissions/vibrate` 均为 `false`；凡涉及网络接口或联机逻辑务必开启网络权限，否则真机网络请求会报错 `_sock == -1`。
- **架构与分发格式**：默认已勾选 `architectures/arm64-v8a=true`。内测手机直装保持 `gradle_build/export_format=0` 输出 `.apk`；上架 Google Play 改为 `export_format=1` 输出 `.aab`。
- **绑定防解包加密模板**：保持 `encrypt_pck=false` 与 `shield/enable=true`，将 [`_doc_ci_templates.md`](_doc_ci_templates.md) 编译产出的 `build/templates/android_release.apk` 用于非 Gradle 导出或与定制源码一致的 `android_source.zip` 对齐关联，核验成品安装包内已接入加密资产流而非明文包。

### 5.2 真机调试与 FAQ

1. **Gradle 报错 `Unsupported class file major version`**：JDK 版本高于 17，切回 OpenJDK 17 并在终端检查 `javac -version`。
2. **`Android SDK Path is invalid`**：检查是否正确安装了 `platform-tools`、`build-tools;36.1.0` 与 `platforms;android-36`。
3. **插件 AAR 未生效或启动找不到 `GodotVideoPlayer`**：确认 Android 导出预设已勾选 `Use Gradle Build` 且在 `Plugins` 栏勾选 `GodotVideoPlayer`。
4. **真机安装与查看日志**：开启开发者模式与 USB 调试，运行如下命令确认设备与过滤引擎日志：

```bash
adb devices
adb logcat -s godot:V GodotVideoPlayer:V
```
