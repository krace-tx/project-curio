# Shield · Native Scripts · 自动化构建与运维编排层

> 面向命令行、`Env Sync` 面板与 GitHub Actions 的跨平台 Python 自动化工具层。
> 全部核心逻辑由 Python `3.10+` 标准库实现，Unix `.sh` 仅作 5 行转发壳，完整兼容 Windows、macOS 与 Linux。

```text
addons/shield_exporter/native/scripts/
├── _doc_scripts.md                     # 本文档，脚本层架构与内部库模块契约
├── build_custom_templates.py           # 定制模板构建主入口，供本地、Env Sync 与 CI 统一调用
├── shield_doctor.py                    # 源码时间戳感知重编并透传五方一致性体检入口
├── install_to_project.py               # 跨平台新工程一键接入脚本，纯标准库替代 rsync
├── run_security_demo.py                # 跨平台全工程盲测、#@vm 演练与堆栈还原验收脚本
├── repack_android_archive.py           # Android APK / AAB 加密底包注入、明文剥离与重签入口
├── build_custom_templates.sh           # Unix 薄转发壳 ➔ build_custom_templates.py
├── install_to_project.sh               # Unix 薄转发壳 ➔ install_to_project.py
├── run_security_demo.sh                # Unix 薄转发壳 ➔ run_security_demo.py
└── lib/                                # PEP 420 命名空间内部公共支撑目录
    ├── paths.py                        # ShieldPaths 路径契约与跨平台 PATH 环境构造
    ├── process.py                      # 子进程调用封装、safe_rmtree 与带覆零销毁的 temporary_key_file
    ├── cli_toolchain.py                # C++ 源码 mtime 检测、CMake 编译、codegen 与安全门禁调度
    ├── godot_source.py                 # Godot 官方源码 clone/tag 对齐、补丁预检与模块同步
    ├── archive_packager.py             # 保留权限的 ZIP 封装器与 macos.zip / ios.zip 生成
    ├── android_toolchain.py            # Android SDK / Build-Tools 探测、zipalign 与 apksigner / jarsigner 重签
    ├── manifest.py                     # 产物哈希采集与 shield_template.manifest.json 增量写盘
    └── platforms/                      # 策略模式按平台拆解六端 SCons 构建逻辑
        ├── registry.py                 # BUILDERS 注册表与 dispatch_build_platform 分发入口
        ├── common.py                   # PlatformBuildContext、PlatformBuildResult 与通配拷贝
        ├── desktop.py                  # macOS、Windows 与 LinuxBSD 构建与 Vulkan SDK 探测
        ├── mobile.py                   # Android 与 iOS 构建及 SDK/JDK 探测
        └── web.py                      # WebAssembly 模板构建策略
```

---

## 一、 五大 CLI 入口与适用场景

| 入口脚本 | 适用场景 | 核心执行流 |
| :--- | :--- | :--- |
| [`build_custom_templates.py`](build_custom_templates.py) | 建项、轮换密钥、改安全核或 CI 编六端模板 | 解析密钥 ➔ CMake 编译 CLI ➔ `codegen` ➔ 对齐 Godot 源码并打微补丁 ➔ `dispatch_build_platform` ➔ 写清单与运行 `verify` / `audit` |
| [`shield_doctor.py`](shield_doctor.py) | 换机对齐、改配置或发版前检查 | 通过 `ensure_cli_up_to_date` 检测 C++ 源码时间并按需重编 ➔ 透传参数运行 `shield-cli doctor` |
| [`install_to_project.py`](install_to_project.py) | 向新 Godot 4 工程分发本插件 | 拷贝目录并过滤 `generated/*.gen.h` ➔ 补齐 `native/.gdignore`、`.exportignore` 与 `.gitignore` |
| [`run_security_demo.py`](run_security_demo.py) | 发版前盲测与全防线效果验收 | 全工程 `build` ➔ 静态扫描零 `GDPC` / 零路径暴露 ➔ 业务脚本投毒对比 ➔ `#@vm` 与热更演练 ➔ `finally` 自动恢复 `generated/` |
| [`repack_android_archive.py`](repack_android_archive.py) | Android `.apk` / `.aab` 导出密封替换 | 白名单剥离散装明文资产 ➔ 无压缩写入 `assets.sparsepck` ➔ `zipalign` 页对齐 ➔ `apksigner` / `jarsigner` 重签 ➔ 零明文复检 |

---

## 二、 内部支撑包 `lib/` 分层契约

```mermaid
flowchart TD
    E1["build_custom_templates.py"] --> PL["lib/platforms/ 六端策略分发"]
    E1 --> LIB["lib/ 公共设施层"]
    E2["shield_doctor.py"] --> LIB
    E4["run_security_demo.py"] --> LIB
    E3["install_to_project.py"] --> P1["lib/paths.py"]

    PL --> P1
    PL --> P4["lib/archive_packager.py"]
    LIB --> P1
    LIB --> P2["lib/process.py"]
    LIB --> P3["lib/cli_toolchain.py"]
    LIB --> P5["lib/godot_source.py"]
    LIB --> P6["lib/manifest.py"]
```

- **单一路径契约**：[`paths.py`](lib/paths.py) 的 `ShieldPaths.discover` 从脚本所在目录向上自动定位仓库根路径，消除多处硬编码相对层级。
- **跨平台临时密钥安全**：[`process.py`](lib/process.py) 的 `temporary_key_file` 上下文管理器兼容 Windows 与 Unix 文件权限模型，在读取 `SHIELD_KEY_B64` 生成临时密钥后于退场阶段执行全零覆写并删除。
- **去重后的工具链管线**：[`cli_toolchain.py`](lib/cli_toolchain.py) 统一收口 `build_custom_templates.py`、`shield_doctor.py` 与 `run_security_demo.py` 的 CMake 重编与 C++ mtime 扫描逻辑。
- **开闭原则扩展新平台**：新增导出平台只需在 [`platforms/registry.py`](lib/platforms/registry.py) 新增策略函数并注册至 `BUILDERS` 字典，无需改动主流程编排。

---

## 三、 Windows 与 Unix 统一调用速查

```bash
# Windows PowerShell / CMD 或 macOS / Linux 均可直接以 python3 / python 执行：
python3 addons/shield_exporter/native/scripts/shield_doctor.py
python3 addons/shield_exporter/native/scripts/build_custom_templates.py --clone --branch 4.7.1-stable --platform windows --arch x86_64
python3 addons/shield_exporter/native/scripts/install_to_project.py /path/to/target_project
python3 addons/shield_exporter/native/scripts/run_security_demo.py
```
