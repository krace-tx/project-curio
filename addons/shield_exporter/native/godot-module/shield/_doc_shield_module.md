# Shield · Engine Module · C++ 原生解密与沙盒模块

> 零第三方库依赖的自包含 Godot 4.7 引擎内置安全模块。
> 可直接软链或拷贝至引擎源码 `modules/shield/` 目录参与 SCons 静态编译，亦可脱离引擎头文件由现代 C++20 独立编译对拍测试。

```text
addons/shield_exporter/native/godot-module/shield/
├── _doc_shield_module.md                       # 本文档
├── config.py                                   # SCons 模块启用检测配置
├── SCsub                                       # SCons 编译描述、宏注入与非 MSVC 平台符号隐藏
├── register_types.h                            # 模块生命周期与挂载入口声明
├── register_types.cpp                          # PackedData 独占源安装与多态桥接单例动态绑定
├── crypto/
│   ├── obf_str.h                               # 编译期 XOR 字面量打散与栈缓冲瞬时还原原语
│   ├── sha2.h                                  # SHA-256、SHA-512、HMAC、HKDF 与防优化内存清零
│   ├── siphash_salted.h                        # 虚拟路径规范化与 128 位带盐 SipHash-2-4
│   ├── chacha20_poly1305.h                     # RFC 8439 认证加密与无分支密钥流污染解密
│   ├── ed25519_verify.h                        # RFC 8032 签名校验与偏差摘要提取
│   └── whitebox_kdf.h                          # 白盒网络求值、索引密钥与单页密钥派生
├── runtime/
│   ├── shield_anti_debug.h                     # 调试器检测、插桩库环境变量扫描与无分支污染掩码合成
│   ├── shield_integrity_guard.h                # x86_64/ARM64 内联跳板识别与函数代码页基线守卫
│   ├── shield_gateway.h                        # 引擎 API 数字槽位签名辅助结构
│   └── shield_vm.h                             # 状态链耦合的 16 寄存器加密字节码虚拟机
├── vfs/
│   ├── shield_format.h                         # 容器头部、资产记录与域分离哈希树定义
│   ├── shield_patch_guard.h                    # 构建号校验、序列号防回滚与内联脚本扫描器
│   ├── shield_file_access.h                    # 单页缓存解密流、实时 Merkle 校验、跳板自检与 Godot 适配
│   └── shield_pack_source.h                    # 多包路由注册表、连续未命中抗路径枚举与 PackSource 适配
└── generated/
    ├── shield_polymorphic.gen.h                # 混合布尔算术掩码表与分片公钥生成头
    └── shield_bridge_names.gen.h               # 单次构建多态桥接类名与栈解码方法名生成头
```

---

## 一、 核心设计机制

1. **全头文件内联消除外部符号锚点**：
   - [`crypto/`](crypto/) 下全部密码学算法均采用纯头文件内联实现，不链接 `mbedtls` 或 `OpenSSL`，开启编译器 LTO 后直接打散融入调用点机器码，斩断通过函数交叉引用定位密钥的逆向路径。
2. **双模式条件编译架构**：
   - 核心容器类 `ShieldArchiveContainer`、`ShieldStreamHandle`、`ShieldVfsRegistry` 仅依赖标准库基础类型，支持秒级独立单元测试。
   - 当定义 `GODOT_MODULE` 且存在引擎头文件时，自动激活继承自引擎原生 `FileAccess` 与 `PackSource` 的 `ShieldFileAccess` 和 `ShieldPackSource` 包装类。
3. **常驻内存最小化与强制清零**：
   - `ShieldStreamHandle` 无论底层资产体积多大，仅在栈或对象内维持单个 `16384` 字节明文页缓冲；跨页跳转或句柄析构时立即调用 `crypto::secure_zero` 执行带编译器内存栅栏的清零操作。
4. **字面量隐藏、多态桥梁与完整性格栅**：
   - [`obf_str.h`](crypto/obf_str.h) 在编译期以异或密钥流加密协议标签及内嵌路径字面量，`SCsub` 对非 `MSVC` 构建启用 `-fvisibility=hidden` 收敛非必需符号导出。
   - [`register_types.cpp`](register_types.cpp) 通过间接宏展开 `SHIELD_BRIDGE_CLASS_IDENT` 绑定每次构建唯一的多态桥接类与栈解码方法名，消除 `ShieldBridge` 与 `vm_exec_int` 静态字符串靶点。
   - `ShieldArchiveContainer` 在挂载阶段与每 `32` 次读页周期调用 [`shield_integrity_guard.h`](runtime/shield_integrity_guard.h) 与 [`shield_anti_debug.h`](runtime/shield_anti_debug.h) 核验代码页基线及插桩痕迹；`ShieldPackSource` 在发布态启用 `set_runtime_integrity_enabled`，且 `ShieldVfsRegistry` 于连续未命中超阈值后自动锁入 `enumeration_flagged` 会话污染掩码。

---

## 二、 核心接口速查

| 类或函数 | 所属头文件 | 核心职责 |
| :--- | :--- | :--- |
| `crypto::secure_zero(p_ptr, p_len)` | [`crypto/sha2.h`](crypto/sha2.h) | 通过 `volatile` 指针与汇编内存栅栏擦除敏感缓冲区 |
| `crypto::ObfStr` 与 `SHIELD_OBF_STR` | [`crypto/obf_str.h`](crypto/obf_str.h) | 编译期异或混淆常量串并于栈内按字节还原后清零 |
| `crypto::hash_virtual_path(p_path, p_k0, p_k1)` | [`crypto/siphash_salted.h`](crypto/siphash_salted.h) | 规范化 `res://` 路径并计算带盐 64 位散列值 |
| `crypto::aead_chacha20_poly1305_decrypt_branchless(...)` | [`crypto/chacha20_poly1305.h`](crypto/chacha20_poly1305.h) | 恒定时间校验 `Poly1305` 标签并在失配时无分支污染解密流 |
| `crypto::ed25519_verify_digest(...)` | [`crypto/ed25519_verify.h`](crypto/ed25519_verify.h) | 校验 `RFC 8032` 规范标量与椭圆曲线签名并输出 32 字节偏差摘要 |
| `runtime::detect_inline_hook_prologue(...)` | [`runtime/shield_integrity_guard.h`](runtime/shield_integrity_guard.h) | 识别 `x86_64` 与 `ARM64` 入口跳板指令并核验函数字节基线 |
| `runtime::ShieldAntiDebug::compute_integrity_poison_mask(...)` | [`runtime/shield_anti_debug.h`](runtime/shield_anti_debug.h) | 联合调试、插桩与代码完整性异常标志无分支生成 32 字节污染掩码 |
| `vfs::ShieldPatchGuard::validate_header_policy(...)` | [`vfs/shield_patch_guard.h`](vfs/shield_patch_guard.h) | 校验混淆魔数、目标 `build_id`、单调序列号及包头非对称签名 |
| `vfs::ShieldVfsRegistry::mount_archive(...)` | [`vfs/shield_pack_source.h`](vfs/shield_pack_source.h) | 验证并挂载底包或热更包，按权限掩码合并路由并统计连续枚举未命中 |
| `vfs::ShieldVfsRegistry::open_virtual_path(...)` | [`vfs/shield_pack_source.h`](vfs/shield_pack_source.h) | 按 `res://` 路径打开解密流句柄并在触发抗枚举阈值后注入会话污染掩码 |
| `shield::install_exclusive_pack_source()` | [`register_types.h`](register_types.h) | 在引擎 `main.cpp` 初始化 `PackedData` 阶段注入加密归档源 |

---

## 三、 引擎接入与独立调用范式

```cpp
// 1. Godot 引擎源码 main/main.cpp 早期挂载点接入
packed_data = memnew(PackedData);
#ifdef MODULE_SHIELD_ENABLED
shield::install_exclusive_pack_source();
#endif

// 2. 独立 C++ 环境挂载底包与热更包并随机读取资产
shield::vfs::ShieldVfsRegistry vfs;
if (vfs.mount_archive("base.spck", true) == shield::vfs::ShieldMountStatus::OK) {
    vfs.mount_archive("user_patch_01.spck", false);
    if (auto stream = vfs.open_virtual_path("res://main.tscn")) {
        stream->seek(0);
        std::vector<uint8_t> plain(stream->get_length());
        stream->read_bytes(plain.data(), plain.size());
    }
}
```
