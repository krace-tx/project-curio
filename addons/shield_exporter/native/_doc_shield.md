# Shield · Godot 防反编译与加密保护系统总纲

> 面向 Godot 4.7 的多态白盒加密、单向哈希虚拟文件系统、热更新防回滚沙盒与反大模型逆向保护套件。
> 通过离线多态构建器 [`shield-cli`](shield-cli/_doc_shield_cli.md) 与自包含引擎模块 [`godot-module/shield`](godot-module/shield/_doc_shield_module.md) 双端协同，彻底淘汰官方 `GDPC` 明文索引包与连续静态密钥数组，在不侵入 `src/` 业务代码的前提下封死密钥扫描器、`gdre_tools` 解包器、中间人恶意热更注入及大模型辅助反编译。

```text
addons/shield_exporter/native/
├── _doc_shield.md                              # 系统总纲、二进制协议与密钥派生规范
├── profiles/                                   # 分级保护策略与反 AI 异域伪装词库目录
├── shield-cli/                                 # 离线多态代码生成、加密封包与验签命令行工具
│   └── _doc_shield_cli.md                      # 离线构建器架构与子命令参考
├── godot-module/shield/                        # 自包含 Godot C++ 运行时解密、验签与虚拟机模块
│   └── _doc_shield_module.md                   # 引擎内置模块接口与安全机制参考
└── engine-patches/                             # 极简 Godot 4.7 引擎源码挂载补丁目录
    └── _doc_engine_patches.md                  # 三段隔离微补丁原理、接入点与升级规范
└── scripts/                                    # 跨平台模板构建、五方体检与攻防演练脚本层
    └── _doc_scripts.md                         # 自动化脚本层架构、入口命令与内部库契约
```

---

## 一、 核心防御机制

1. **多态白盒密钥与零静态密钥残留**：
   - 根种子 `root_seed` 与签名私钥 `ed25519_seed` 严格隔离于离线构建环境，绝不写入客户端任何产物。
   - 每次构建基于独立 `build_seed` 生成混合布尔算术掩码包裹的四维非线性 S 盒查找表与分片验证公钥，输出至 [`shield_polymorphic.gen.h`](godot-module/shield/generated/shield_polymorphic.gen.h)，消除可执行文件只读段中的连续密钥与连续公钥特征。
2. **无明文目录与 `.remap` 静态收编**：
   - 废除官方 `GDPC` 头部与明文路径表，虚拟路径经规范化后使用 128 位带盐 `SipHash-2-4` 单向散列为 64 位整数槽位。
   - 打包期直接解析 `.remap` 重定向目标并绑定至原虚拟路径哈希，物理丢弃 `.remap`、`.import` 与 `uid_cache.bin`，切断逆向工具关联 `.ctex` 与原始美术路径的线索。
3. **分页认证加密与实时 `Merkle` 防竞态篡改**：
   - 单个资产按 16KB 切分为独立数据页，每页基于 `HKDF-SHA256` 派生独立密钥与 Nonce 执行 `ChaCha20-Poly1305` 认证加密，尾页按真实明文长度紧凑存储。
   - 加密索引表与全部密文页共同构成域分离二叉 `Merkle Tree`，根哈希由离线私钥执行 `Ed25519` 签名锁死；运行期从可写 `user://` 读取任意补丁页时均实时重算哈希分支，封死先验签后替换磁盘文件的 `TOCTOU` 竞态漏洞。
4. **无分支暗桩耦合与析构即焚**：
   - 签名、哈希树与 `Poly1305` 标签校验偏差均通过恒定时间算术掩码直接混入后续密钥派生流，不暴露显式报错跳转分支，阻断二进制 NOP 补丁绕过。
   - 文件流句柄仅维护单一 16KB 活动明文页，翻页与析构时通过 `volatile` 写入加编译器内存栅栏强制清零。
5. **底包与热更同构沙盒**：
   - 底包与热更补丁统一采用 `ShieldArchive` 容器协议，热更包强制校验目标 `build_id` 一致性与严格单调递增序列号以阻断降级回滚攻击。
   - 未显式授权的热更包在虚拟文件系统路由层硬性禁止覆盖底包受保护脚本，并自动扫描拦截夹带匿名内联脚本与命令执行的恶意 `.tscn` 或 `.tres` 资源。
6. **编译期字面量擦除、多态桥梁与运行期完整性自检**：
   - 协议标识、VM 域标签、反调试环境键及虚路径前缀统一经 [`obf_str.h`](godot-module/shield/crypto/obf_str.h) 的 `SHIELD_OBF_STR` 模板于编译期异或打散，仅在栈缓冲实时还原并随后立即 `secure_zero` 清零，消除可执行文件只读段静态字符串锚点。
   - 每次构建从 `build_seed` 派生唯一桥接单例名与五组桥接方法名写入 [`shield_bridge_names.gen.h`](godot-module/shield/generated/shield_bridge_names.gen.h)，并仅在打包内存态改写脚本调用点，引擎侧同步开启 `-fvisibility=hidden` 隐藏非导出符号，斩断静态反射与符号表定位。
   - 运行期入口通过 [`shield_integrity_guard.h`](godot-module/shield/runtime/shield_integrity_guard.h) 探测 `x86_64` 与 `ARM64` 内联跳板并核验核心函数字节基线，配合 [`shield_anti_debug.h`](godot-module/shield/runtime/shield_anti_debug.h) 预加载插桩库检查与 `ShieldVfsRegistry` 连续未命中抗路径枚举锁，任一异常均通过 `compute_integrity_poison_mask` 无分支损毁密钥流；发版流水线内置 `shield-cli audit` 与 `shield-verify` 六组纯防御门禁套件持续回归验证。

---

## 二、 `ShieldArchive` 二进制容器协议

### 2.1 容器物理段布局

| 顺序 | 段名称 | 起始偏移 | 字节长度 | 内容说明 |
| :--- | :--- | :--- | :--- | :--- |
| 1 | `Header` | `0` | `160` | 前 `96` 字节为受签元数据与 `merkle_root`，后 `64` 字节为 `Ed25519` 签名 |
| 2 | `EncryptedIndex` | `index_offset` | `asset_count * 48 + 16` | `ChaCha20-Poly1305` 整表加密的 `ShieldAssetRecord` 数组及认证标签，对应 `Merkle` 第 `0` 号叶子 |
| 3 | `MerkleTree` | `merkle_offset` | `(2 * leaf_cap - 1) * 32` | 按二叉堆序扁平存储的完整 `SHA-256` 节点数组，下标 `1` 对应根哈希 |
| 4 | `CipherPages` | `pages_offset` | 变长紧凑拼接 | 各资产的 16KB 密文块加 16 字节 `Poly1305` 标签，依次对应 `Merkle` 第 `1..N` 号叶子 |

### 2.2 160 字节包头字段定义

| 字节偏移 | 类型 | 字段名 | 约束与用途 |
| :--- | :--- | :--- | :--- |
| `0..7` | `uint64_t` | `obfuscated_magic` | `(build_id ^ magic_mask) * 0x9E3779B97F4A7C15`，每次构建动态变化 |
| `8..11` | `uint32_t` | `format_version` | 协议版本号，当前固定为 `1` |
| `12..15` | `uint32_t` | `permission_flags` | 归档权限位掩码，区分底包、纯美术补丁与授权代码补丁 |
| `16..23` | `uint64_t` | `target_build_id` | 强绑定宿主导出模板唯一构建标识 |
| `24..31` | `uint64_t` | `patch_sequence` | 底包固定为 `0`，热更补丁必须严格大于本地历史最大序列号 |
| `32..35` | `uint32_t` | `asset_count` | 归档内虚拟路径条目总数 |
| `36..39` | `uint32_t` | `total_page_count` | 全部资产切分出的密文页总数 |
| `40..47` | `uint64_t` | `index_offset` | 加密索引表起始字节偏移 |
| `48..55` | `uint64_t` | `merkle_offset` | 扁平哈希树起始字节偏移 |
| `56..63` | `uint64_t` | `pages_offset` | 密文页数据池起始字节偏移 |
| `64..95` | `uint8_t[32]` | `merkle_root` | 覆盖加密索引表与全部密文页的根哈希 |
| `96..159` | `uint8_t[64]` | `ed25519_sig` | 离线私钥对包头前 `96` 字节生成的数字签名 |

### 2.3 48 字节资产索引记录定义

| 字节偏移 | 类型 | 字段名 | 约束与用途 |
| :--- | :--- | :--- | :--- |
| `0..7` | `uint64_t` | `path_hash` | 规范化 `res://` 路径的带盐 `SipHash-2-4` 摘要 |
| `8..15` | `uint64_t` | `data_offset` | 相对于 `pages_offset` 的起始密文偏移 |
| `16..23` | `uint64_t` | `plain_size` | 原始文件明文字节总长 |
| `24..27` | `uint32_t` | `first_page_index` | 首个密文页在归档内的全局页序号 |
| `28..31` | `uint32_t` | `asset_flags` | 标记受保护脚本代码与文本序列化资源 |
| `32..47` | `uint8_t[16]` | `asset_salt` | 系统密码学熵源生成的单文件独立随机盐 |

---

## 三、 四级密钥派生与暗桩耦合流

```mermaid
flowchart LR
    A[离线 root_seed + build_seed] --> B[四维掩码 S 盒白盒代码生成]
    B --> C[运行时 evaluate_embedded_whitebox]
    D[包头 Ed25519 验签偏差] --> E[无分支异或暗桩累加器]
    F[实时 Merkle 页分支偏差] --> E
    C --> G[HKDF-SHA256 密钥派生]
    E --> G
    H[path_hash + asset_salt + page_index] --> G
    G --> I[ChaCha20-Poly1305 单页无分支解密]
```

---

## 四、 全六端跨平台支持矩阵

| 目标平台 | 支持架构 | 底层流读取通道 | 反调试暗桩机制 | 发行封包形态 |
| :--- | :--- | :--- | :--- | :--- |
| `Windows` | `x86_64`、`arm64` | `CreateFileW` 宽字符路径与 `OVERLAPPED` 无锁读取 | `IsDebuggerPresent` 加 `CheckRemoteDebuggerPresent` | 外置 `.spck` 或 `embed` 单文件 `.exe` 内嵌尾标 |
| `macOS` | `Universal`、`arm64`、`x86_64` | POSIX `pread` 或引擎 `FileAccess` | `sysctl` 内核 `P_TRACED` 标志位检测 | 自动注入 `.app/Contents/Resources/` |
| `Linux` | `x86_64`、`arm64` | POSIX `O_CLOEXEC` 加无锁并发 `pread` | `/proc/self/status` 内 `TracerPid` 扫描 | 外置 `.spck` 或单文件可执行程序内嵌尾标 |
| `Android` | `arm64-v8a`、`x86_64` | `GodotBackendRawReader` 桥接 `AAssetManager` | `/proc/self/status` 内 `TracerPid` 扫描 | `APK` 或 `AAB` 内部资产流及 `user://` 热更包 |
| `iOS` | `arm64` 真机与模拟器 `.xcframework` | `GodotBackendRawReader` 桥接应用沙盒包 | `TargetConditionals` 隔离公有 SDK 兼容防护 | 覆写 Xcode 工程捆绑包并支持沙盒热更挂载 |
| `Web` | `wasm32` | `GodotBackendRawReader` 桥接 `MEMFS` 内存流 | `__EMSCRIPTEN__` 零系统调用安全降级 | 自动替换同目录 `.pck` 供网页加载器无缝挂载 |

---

## 五、 演进阶段矩阵

| 阶段 | 模块范围 | 状态 |
| :--- | :--- | :--- |
| 阶段一 | 内联密码学原语、多态白盒生成、`ShieldArchive` 分页加密容器、热更防回滚与寄生脚本沙盒 | 已完成并通过实测门禁 |
| 阶段二 | GDScript 语法重写、异域词库语义投毒、引擎 API 数字网关、多态寄存器虚拟机与堆栈还原器 | 已完成并通过实测门禁 |
| 阶段三 | Godot 编辑器导出插件 `addons/shield_exporter`、`.exportignore` 联动与引擎源码微补丁集 | 已完成并通过实测门禁 |
| 阶段四 | 编译期字面量异或擦除、单次构建多态桥梁、入口跳板与基线自检、抗路径枚举、`audit` 审计与 `shield-verify` 防御验真套件 | 已完成并通过实测门禁 |
