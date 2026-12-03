# Shield · CLI · 离线多态构建与加密封包工具

> 基于现代 C++20 构建的零外部依赖命令行工具，承担硬件熵密钥生成、混合布尔算术白盒 C++ 代码生成、`ShieldArchive` 分页加密封包与离线包头验签。

```text
addons/shield_exporter/native/shield-cli/
├── _doc_shield_cli.md                          # 本文档
├── CMakeLists.txt                              # CMake 跨平台构建清单
└── src/
    ├── main.cpp                                # 命令行参数路由、审计 audit、体检 doctor 与返回码控制
    ├── demo_inspector.cpp                      # 仅依赖白盒生成头的独立攻防演练与虚拟路径读取器
    ├── verify_defenses.cpp                     # 纯防御密码学向量、防篡改、跳板自检与抗枚举回归测试套件
    ├── doctor/
    │   └── doctor_runner.h                     # 五方一致性指纹计算、清单校验、预设体检与白名单飘移扫描
    ├── config/
    │   ├── key_store.h                         # 系统密码学随机源、密钥包读写与多态参数派生
    │   └── policy_config.h                     # 保护策略解析与豁免目录匹配
    ├── codegen/
    │   ├── whitebox_gen.h                      # 四维掩码 S 盒与分片公钥 C++ 头文件生成器
    │   ├── vm_isa_gen.h                        # 单次构建随机洗牌指令集生成器
    │   ├── gateway_gen.h                       # 数字调用网关槽位映射生成器
    │   ├── bridge_name_gen.h                   # 单次构建多态桥接单例与栈解码方法名头文件生成器
    │   └── tokenizer_gen.h                     # 字节码词法置换表生成器
    ├── frontend/
    │   ├── export_ignore.h                     # .exportignore 裁剪规则解析器
    │   ├── gdscript_lexer.h                    # 无损 GDScript 分词与重组器
    │   ├── godot_api_exempt.h                  # Godot 4 全量引擎原生符号哈希豁免表
    │   └── resource_rewriter.h                 # 场景与资源序列化绑定同步重写器
    ├── passes/
    │   ├── scan_pass.h                         # 类级符号扫描与动态反射豁免分析
    │   ├── poison_pass.h                       # 反大模型异域词库语义投毒
    │   ├── gateway_pass.h                      # 链式成员调用网关改写
    │   ├── vm_lower_pass.h                     # #@vm 核心函数降维加密编译
    │   └── pipeline_driver.h                   # 四趟内存变换调度器
    ├── symbolicate/
    │   └── map_vault.h                         # 加密符号映射表存取与崩溃堆栈还原
    ├── template/
    │   └── thinlto_linker.h                    # 跨语言编译期联编调度器
    └── archive/
        ├── path_index.h                        # 目录递归扫描、.remap 吸收与哈希碰撞检测
        ├── chunk_cipher.h                      # 16KB 分页物理去重与多核并行加密
        ├── merkle_tree.h                       # 二叉堆序完整哈希树构建与序列化
        ├── signer.h                            # 加密索引封装、包头 Ed25519 签名与文件写出
        ├── pack_slicer.h                       # 全工程单趟混淆垂直切片、内容寻址输出与 Ed25519 清单签发校验
        └── embedder.h                          # 单文件宿主二进制尾部自挂载封包器
```

---

## 一、 核心构建流水线

1. **硬件熵源密钥生成**：
   - macOS 与 BSD 调用 `arc4random_buf`，Linux 读取 `/dev/urandom`，Windows 调用 `BCryptGenRandom`，产出 `root_seed`、`ed25519_seed`、`ed25519_pubkey` 与 `build_seed` 四组 256 位材料存入离线 `.skey` 文件。
2. **多态白盒头文件同步产出**：
   - [`whitebox_gen.h`](src/codegen/whitebox_gen.h) 利用 `HMAC-SHA256` 派生 `4 x 256` 非线性查找表，叠加每轮随机加性掩码与异或掩码，配合混合布尔算术恒等式输出至引擎模块 [`shield_polymorphic.gen.h`](../godot-module/shield/generated/shield_polymorphic.gen.h)。
3. **目录净化与 `.remap` 重绑定**：
   - [`path_index.h`](src/archive/path_index.h) 自动过滤 `.DS_Store`、`.gdignore`、`.exportignore`、`.import` 与 `uid_cache.bin`；遇到 `.remap` 文件时提取其指向的 `.godot/imported/` 产物路径并直接注册到原虚拟路径哈希名下，不留存任何重定向明文文件。
4. **因果序全密文哈希树封包**：
   - [`signer.h`](src/archive/signer.h) 严格按「分页加密资产 ➔ 加密资产索引表 ➔ 构建覆盖索引与全页的 `Merkle` 根 ➔ `Ed25519` 签名包头」顺序写出归档，确保包内任一字节改动均同时触发签名或哈希树失效。

---

## 二、 子命令参数速查

| 子命令 | 必填参数 | 可选参数 | 功能说明 |
| :--- | :--- | :--- | :--- |
| `keygen` | `--out <keyfile>` | `--codegen <hdr_path>` | 生成全新离线密钥包，可选同步输出 C++ 多态白盒头文件 |
| `codegen` | `--key <keyfile> --out <hdr_path>` | `--policy <toml>` | 读取既有密钥包重新生成多态白盒、VM ISA、网关、词法置换与多态桥梁头文件 |
| `pack` | `--key <keyfile> --in <dir> --out <spck>` | `--seq <n> --ignore-file <path> --allow-scripts --allow-inline-code --codegen <hdr_path>` | 扫描输入目录构建签名加密包，`--seq 0` 生成底包，大于 `0` 生成热更补丁包 |
| `build` | `--key <keyfile> --in <dir> --out <spck> --gen-dir <dir>` | `--policy <toml> --lexicons <dir> --map-out <map> --ignore-file <path> --seq <n> --godot-src <dir>` | 一键刷新全套多态头文件、执行四趟反 AI 变换与多态桥梁内存替换并产出加密归档及 `shield.map` |
| `slice` | `--key <keyfile> --in <dir> --out-dir <dir>` | `--gen-dir <dir> --platform <p> --release-seq <n> --build-id <id> --min-force-update-build <id> --cdn-mirror <url> --policy <toml> --lexicons <dir> --map-out <map> --ignore-file <path> --no-base --no-obfuscate` | 单趟全局混淆并按五层模块清单切分 `base.spck` 与内容寻址 `packs/*.spck`，同时签发 `manifest.json` 与 `manifest.sig` |
| `sign-manifest` | `--key <keyfile> --in <manifest.json> --out <manifest.sig>` | 无 | 对已有 `manifest.json` 原始字节流签发 64 字节 Ed25519 签名 |
| `verify-manifest` | `--key <keyfile> --in <manifest.json> --sig <manifest.sig>` | `--packs-dir <dir>` | 校验清单 Ed25519 签名，并可选核验全部分包 SHA-256 与包头签名 |
| `verify` | `--key <keyfile> --in <spck>` | `--min-seq <n>` | 离线校验归档包混淆魔数、`build_id`、防回滚序列号与 `Ed25519` 签名 |
| `audit` | `--in <spck>` 或 `--binary <bin>` | `--key <keyfile>` | 审计归档与已编译二进制零明文锚点、核验香农熵并全量校验 `Merkle` 与加密索引完整性 |
| `doctor` | 无，默认当前目录 | `--project <dir> --key <keyfile> --policy <toml> --platform <p> --strict-templates --json --fingerprint-json` | 一次核验密钥、多态生成头、`shield_template.manifest.json`、导出预设与反射白名单并给出精确修复命令 |
| `symbolicate` | `--key <keyfile> --map <map> --in <log>` | `--out <restored_log>` | 解密 `shield.map` 并将线上混淆报错堆栈还原为真实源码路径与行号 |

---

## 三、 编译与使用范式

```bash
# 1. 编译命令行工具、独立演示器与防御验证套件
cmake -S addons/shield_exporter/native/shield-cli -B build/shield-cli && cmake --build build/shield-cli -j4

# 2. 生成离线主密钥并同步写入引擎多态头文件组
./build/shield-cli/shield-cli keygen \
  --out build/master.skey \
  --codegen addons/shield_exporter/native/godot-module/shield/generated

# 3. 打包游戏底包
./build/shield-cli/shield-cli pack \
  --key build/master.skey \
  --in src \
  --out build/base.spck \
  --seq 0

# 4. 打包仅允许更新美术与普通场景的第 1 号热更补丁包
./build/shield-cli/shield-cli pack \
  --key build/master.skey \
  --in build/hotfix_assets \
  --out build/patch_01.spck \
  --seq 1

# 5. 校验补丁包合法性与序列号下界
./build/shield-cli/shield-cli verify \
  --key build/master.skey \
  --in build/patch_01.spck \
  --min-seq 0

# 6. 运行静态特征与全量密码学审计及六组防御回归套件
./build/shield-cli/shield-cli audit \
  --key build/master.skey \
  --in build/base.spck \
  --binary build/shield-cli/shield-demo
./build/shield-cli/shield-verify build/shield-cli/shield-demo
```
