# GodotCppExt · 底层原理与白盒全景指南

> 本文用循序渐进的视角讲清 [`addons/godot_cpp_ext/`](_doc_godot_cpp_ext.md) 从 C++ 源码编译成动态库、被 Godot 装载进进程、通过 `ClassDB` 与 `GDScriptVM` 对话，到多核 CPU 与内存协同的全部底层机制。日常开发模板与构建命令参见 [`_doc_godot_cpp_ext.md`](_doc_godot_cpp_ext.md)。

---

## 一、 先记住 5 条核心结论

| 常见困惑 | 底层真相 |
| :--- | :--- |
| **C++ 是编译成 GDScript 字节码吗** | 不是字节码，而是物理 CPU 直接执行的原生机器码；`.gd` 字节码只保存函数指针去跳它 |
| **`.gd` 和 C++ 在两个进程里运行吗** | 同属唯一一个 `Godot` 操作系统进程，共享同一张虚拟内存页表与主线程调用栈 |
| **`.o` 和 `.dylib` 能单独双击运行吗** | 不能；`.o` 地址未决且无入口，`.dylib` 依赖 Godot 运行时传入 C ABI 函数表 |
| **`ClassDB` 是由 C++ 自己创建出来的吗** | 不是；`ClassDB` 是 Godot 引擎自带的总户口本，C++ 扩展只是在启动时把自己登记进去 |
| **为什么同样算 1 万个对象 C++ 快几十倍** | 核心不是单次调用更快，而是把 1 万次循环整体搬出了虚拟机，交给 CPU 硬件流水线与多核并行 |

---

## 二、 从 C++ 源码到玩家设备的完整链路

### 2.1 一张图看懂五个构建与交付阶段

```mermaid
flowchart LR
    SRC["native/*.cpp 源码"] -->|"1 预处理"| PRE[".ii 宏展开与头拼接"]
    PRE -->|"2 编译"| CMP[".s 模板跳板与指令优化"]
    CMP -->|"3 汇编"| OBJ[".o 机器码与重定位占位"]
    OBJ -->|"4 链接 build/"| DYLIB[".dylib/.so/.dll"]
    DYLIB -->|"strip + codesign"| BIN["addons/godot_cpp_ext/bin"]
    BIN -->|"godot_cpp_ext.gdextension"| DEV["开发态: 编辑器热重载与直调"]
    BIN -->|".exportignore 剥离源码"| EXP["导出态: 原生库落位宿主目录"]
```

### 2.2 编译五阶段与本工程实测特征

以本工程测试算子与通用产物 [libgodot_cpp_ext.macos.universal.dylib](bin/macos/libgodot_cpp_ext.macos.universal.dylib) 为例，各阶段白盒特征如下：

| 阶段 | 输入与输出 | 核心动作与本工程实测特征 |
| :--- | :--- | :--- |
| **1. 预处理** | `.cpp` ➔ `.ii` | 拼接 `godot-cpp` 与 STL 头文件，`254` 行扩展为 `114,575` 行；[`ext_registry.h`](cpp/ext_registry.h) 中的 `GODOT_EXT_CLASS` 展开成静态构造器 `_godot_ext_reg_*` |
| **2. 编译** | `.ii` ➔ `.s` | `-O3` 压平逻辑为 `11,314` 行 ARM64 汇编；按方法签名在编译期具象化 `MethodBindTR` / `MethodBindTRC` 跳板；`-ffp-contract=off` 使 `FMA` 指令为 `0`，`-fno-exceptions` 使异常展开表为 `0` |
| **3. 汇编** | `.s` ➔ `.o` | 输出 `167 KB` 目标文件 `bullet_collision_solver.cpp.o`，含 `3,321` 条未决重定位记录；跨文件函数如 `ext::register_class_factory` 标为 `U` 未定义；`-fvisibility=hidden` 标出 `private external` |
| **4. 链接** | `*.o + libgodot-cpp.a` ➔ `.dylib` | 回填跨文件地址并打包 `x86_64 + arm64` 双架构共 `613 KB`；对外导出符号收敛为唯一 1 条 `_godot_cpp_ext_library_init`；[build.py](toolchain/build.py) 完成 `strip -x`、`adhoc` 签名与 [manifest.sha256](bin/manifest.sha256) 校验 |
| **5. 装载** | `.dylib` ➔ 进程地址空间 | 操作系统 `dyld` 映射内存页后先执行 `__init_offsets` 内的 `221` 个初始化器把类注册回调函数收集进 `ext::registrars()`，随后等待引擎交接入口 |

> [!IMPORTANT]
> 严禁把包含 `GODOT_EXT_CLASS` 的源码单独编成静态归档 `.a` 再链接进主库：链接器对静态库采用按需拉取策略，未被显式引用的 `.o` 会连同其静态构造器一起被裁掉；只有直接作为共享库编译单元参与链接，初始化表才会完整保留。

### 2.3 目录分工、发版打包与热重载

- **`build/godot_cpp_ext/` 中间构建区**：存放各平台的 `.o` 缓存与编译数据库 `compile_commands.json`，发版时完全剥离。
- **`addons/godot_cpp_ext/bin/` 唯一交付目录**：按平台存放最终动态库，由 [godot_cpp_ext.gdextension](godot_cpp_ext.gdextension) 注册进引擎。
- **导出包落位规则**：原生动态库必须由操作系统动态链接器读取，因此**不会打进 `.spck`**，而是按目标平台放进导出宿主目录，同时源码、`cpp/`、`editor/` 与 `toolchain/` 均被屏蔽：

| 目标平台 | 导出包内的原生库落位 |
| :--- | :--- |
| **macOS** | `.app/Contents/Frameworks/libgodot_cpp_ext.macos.universal.dylib` |
| **Windows** | 与主 `.exe` 同级目录的 `libgodot_cpp_ext.windows.x86_64.dll` |
| **Android** | APK / AAB 内的 `lib/arm64-v8a/*.so` 与 `lib/x86_64/*.so` |
| **iOS** | `.app/Frameworks/libgodot_cpp_ext.ios.framework` |

- **编辑器热重载原理**：因开启 `reloadable = true`，后台重编覆盖 `bin/` 后，编辑器自动保存扩展对象属性 ➔ 卸载旧库 ➔ 重载新库并重跑 `SCENE` 阶段登记 ➔ 原地刷新内核 `GDExtensionMethodBind` 函数指针表，GDScript 下一帧无需重启即可跑最新机器码。

---

## 三、 `ClassDB`、`GDScriptVM` 与 C++ 的对话机制

### 3.1 `ClassDB` 登记：纯 C ABI 握手，零 C++ ABI 耦合

```mermaid
sequenceDiagram
    participant OS as OS 动态链接器
    participant REG as native/*.cpp 静态注册器
    participant ENTRY as register_types.cpp
    participant ENG as Godot Engine ClassDB

    OS->>REG: 1. 映射 .dylib/.so/.dll，运行初始化段构造 ClassRegistrar
    REG->>ENTRY: 调用 register_class_factory 存入函数内局部静态 vector
    ENG->>ENTRY: 2. dlsym 调用唯一入口 godot_cpp_ext_library_init
    ENTRY->>ENG: 拉取引擎纯 C 函数指针表，挂接 SCENE 生命周期钩子
    ENG->>ENTRY: 3. 进入 SCENE 阶段执行初始化回调
    ENTRY->>ENG: 注册 GodotCppExt 与全部业务类及其 MethodBind
```

1. [`register_types.cpp`](cpp/register_types.cpp) 用函数内局部静态容器 `registrars()` 承载回调表，借由 C++11 线程安全局部静态初始化保证彻底规避跨文件静态初始化次序未定义问题。
2. `godot::ClassDB` 只是插件侧代理壳，它通过 `classdb_register_extension_class_method` 把方法名、静态标记、参数元数据与 C 入口 `bind_call` / `bind_ptrcall` 转发写入引擎内核的主 `ClassDB`。
3. **`bind_method` 与 `bind_static_method` 差异**：普通成员函数指针自带类类型信息；静态函数指针会退化为无所属类的普通函数指针 `bool (*)()`，因此 `bind_static_method` 必须显式传入首个类名参数 `"GodotCppExt"`，并置位 `STATIC` 标志让 GDScript 免实例化直调。

### 3.2 `GDScriptVM` 如何运行，以及它怎样跳进 C++

`GDScriptVM` 是纯 C++ 编写的**基于 `Variant` 槽位的字节码解释器**，没有 JIT 即时编译：

1. **编译产物**：函数被编成操作码整数数组 `_code_ptr`、常量表 `_constants_ptr` 与方法指针缓存表 `_methods_ptr`。
2. **零堆分配栈帧**：每次调用通过 `alloca` 直接在当前 C++ 线程栈上划出一排 24 字节 `Variant` 槽位；遇到 `await` 时再把栈帧、行号和指令指针 `ip` 整块拷到堆上的 `GDScriptFunctionState` 挂起。
3. **Computed Goto 指令派发**：执行完一条指令直接按跳转表跳往下一条操作码标签，减少 `switch` 循环回跳开销。
4. **用户态零内核切换跳转**：因为引擎代码页与动态库代码页同属一个进程地址空间，调用 C++ **不走系统调用也不切换进程**，物理 CPU 仅执行以下用户态指令接力：

```mermaid
flowchart TB
    V1["1. GDScriptVM 读 _code_ptr[ip] -> 跳转 OPCODE_CALL_METHOD_BIND_VALIDATED"] --> V2["2. 直接取出固化指针 _methods_ptr[idx] 即 GDExtensionMethodBind*"]
    V2 --> V3["3. 引擎栈上 alloca 指针数组，抽出 Variant 原生裸地址与 _extension_instance"]
    V3 --> V4["4. CPU 执行 blr 跨代码页跳入 .dylib 的 __text 段: MethodBind::bind_ptrcall"]
    V4 --> V5["5. 解包参数装入硬件寄存器，执行目标 C++ 原生机器码并原地写回返回值"]
```

### 3.3 `ptrcall` 与 `varcall` 双通道分野

| 调用通道 | 触发条件 | 底层数据流 | 单次过桥开销 |
| :--- | :--- | :--- | :--- |
| **`ptrcall` 裸指针直通** | 变量、形参与返回值均带明确静态类型 | 编译器把 `MethodBind *` 固化进 `_methods_ptr`，运行时直接传栈上字段裸地址与原生返回值指针 | 数纳秒，零 `Variant` 装箱与查表 |
| **`varcall` 动态反射** | 变量未标类型退化为 `Variant` 或用 `.call()` | 运行时按 `StringName` 查方法表，把每个实参封入 24 字节 `Variant` 并逐一校验拆箱 | 显著更高，伴随类型分支与原子计数 |

### 3.4 为什么“把循环留在 `.gd` 里逐个调 C++”反而更慢

只要 `for` 循环留在 `.gd` 文件里，循环控制、变量槽读写与每次调用分发依然全在 `GDScriptVM` 里逐条解释：

| 写法模式 | VM 解释轮数 | 跨边界次数 | CPU 执行特征 | 结论 |
| :--- | :--- | :--- | :--- | :--- |
| **`.gd` 循环 1 万次调 C++ 小函数** | 1 万轮 | 1 万次 | 既交了 1 万次过桥费，又没省下 VM 循环解释税 | **最差**，可能比纯 GDScript 更慢 |
| **`.gd` 循环 1 万次纯脚本计算** | 1 万轮 | 0 次 | 每步拆成数十条 VM 指令，数字被 24B `Variant` 包裹，难进寄存器与向量化 | 适合低频逻辑 |
| **`.gd` 只调 1 次 `step_frame`，循环在 C++** | **1 次** | **1 次** | 进入 `__text` 后标量常驻物理寄存器，编译器做循环展开 + SIMD + 多核并行 | **最优**，提速 `20 ~ 100` 倍 |

---

## 四、 内存布局、数据搬运与进程线程边界

### 4.1 同进程双堆模型与安全性边界

1. **双壳互绑所有权**：GDScript 创建 `RefCounted` 扩展类时，引擎堆分配 `Object` 外壳负责引用计数与信号，插件堆 `new` 出 C++ 实例承载连续数组，双方互存指针；一旦引用归零，引擎在同一调用栈同步触发 C++ 析构归还内存，零 GC 停顿。严禁在 C++ 内反向保存上游宿主强引用形成死环。
2. **故障边界差异**：GDScript 空引用会被 VM 拦成可恢复报错；而 C++ 与引擎同处一室共享地址空间，空指针解引用、数组越界或裸 `Node *` 悬垂会直接触发操作系统 `SIGSEGV` 令整个进程闪退，因此 [`CMakeLists.txt`](CMakeLists.txt) 强制关异常且模板入口必须对容量做 `clamp` 钳制。

### 4.2 SoA 连续内存与三级跨语言数据带宽

高频算子严禁创建上万个碎片化小对象，应将热字段按列拆成紧密相邻的 `std::vector` 如 `bullet_collision_solver.cpp` 范式，让每条缓存行只装当前计算必需的热字段，再按需选取对应传输带宽：

| 传输级别 | 典型接口写法 | 底层行为 | 适用场景 |
| :--- | :--- | :--- | :--- |
| **只读零拷贝输入** | `const PackedVector2Array &p_in` + `p_in.ptr()` | 跨界仅传 `CowData` 头部，直接暴露底层连续物理地址给 C++ 遍历 | **0 次拷贝**，适用点集、障碍网格输入 |
| **整块线性拉取** | `out.resize(N)` + `std::memcpy(out.ptrw(), src, bytes)` | 单次分配连续页并调用宽寄存器块拷贝；返回时仅移动 `CowData` 引用 | **1 次拷贝**，万级坐标耗时低于 `5` 微秒 |
| **显存队列直刷** | `RenderingServer::multimesh_set_buffer(rid, buf_)` | C++ 复用缓冲并行写好 16 浮点矩阵与颜色后直接提交渲染服务 | **脚本层 0 往返**，适用万级刚体与植被 |

### 4.3 同进程并发机制：`ext::parallel_for` 与硬件缓存行对齐

```mermaid
sequenceDiagram
    participant MAIN as 主线程
    participant POOL as Godot WorkerThreadPool
    participant WK as 工作线程 1..K-1

    MAIN->>MAIN: 任务小于 min_grain 或仅需 1 核时原地内联跑完
    MAIN->>MAIN: 栈上构造 24B 无状态上下文 SliceCtx
    MAIN->>POOL: add_native_group_task 投递静态入口 SliceCtx::run
    par 主线程与工作线程协同窃取分片
        MAIN->>MAIN: 等待屏障同时亲自消费分片，不空等睡死
        POOL->>WK: 并行执行各自互斥下标区间 [begin, end)
    end
    POOL-->>MAIN: 全部分片完成后解除屏障，栈上 SliceCtx 自动回收
```

1. **复用引擎线程池且零堆分配**：[`ext_parallel.h`](cpp/ext_parallel.h) 不自建易抢核抖动的 `std::thread`，而是用栈上 `SliceCtx` + 静态 C 入口 `&SliceCtx::run` 接入引擎全局 `WorkerThreadPool`，彻底免去 `Callable` 堆分配。
2. **线程安全红线与双缓冲**：工作线程只允许并发读共享只读切片并写各自独占下标区间 `[begin, end)`，严禁 `push_back`、写邻居下标或触碰 `SceneTree` / `Node` / `emit_signal`；邻域交互算法统一采用只读 `pos_` 与独占写 `next_pos_` 双缓冲，帧末在主线程 `O(1)` `swap`。
3. **缓存行隔离与确定性**：`ext::CacheAligned<T>` 在 Apple Silicon 上按 `128B`、常规 x86_64/ARM 按 `64B` 对齐局部统计槽位，阻断多核并发写同一缓存行引起的 MESI 失效乒乓；配合 `-O3 -fno-exceptions -fno-math-errno -ffp-contract=off` 与入口 `ext::sanitize_finite`，兼顾自动 SIMD 向量化与全平台 IEEE-754 一致性。

---

## 五、 五步白盒验证命令速查

在项目根目录直接运行以下指令即可逐层透视 C++ 扩展的真实构建与运行状态：

```bash
# 1. 预处理与宏展开：导出 .ii 并定位 GODOT_EXT_CLASS 展开结果
python3 -c "import json,shlex,subprocess; d=json.load(open('build/compile_commands.json')); e=[x for x in d if 'bullet_collision_solver.cpp' in x['file']][0]; t=[x for x in shlex.split(e['command']) if x!='-c']; i=t.index('-o'); del t[i:i+2]; subprocess.run([t[0],'-arch','arm64','-E',*t[1:],'-o','/tmp/wb.ii'],cwd=e['directory'],check=True)"
grep -n "_godot_ext_reg_ComputeBulletSolver" /tmp/wb.ii

# 2. 编译阶段：检查模板跳板符号、FMA 为 0 与零异常表
OBJ=$(find build/godot_cpp_ext/macos_dev -name "bullet_collision_solver.cpp.o" | head -n 1)
nm -m "$OBJ" | c++filt | grep -E "MethodBindTR|step_frame" | head -n 10

# 3. 链接产物与唯一导出符号校验
file addons/godot_cpp_ext/bin/macos/libgodot_cpp_ext.macos.universal.dylib
nm -gU addons/godot_cpp_ext/bin/macos/libgodot_cpp_ext.macos.universal.dylib
(cd addons/godot_cpp_ext/bin && shasum -a 256 -c manifest.sha256)

# 4. 装载期监控：实时查看 dyld 映射与初始化器执行数量
DYLD_PRINT_LIBRARIES=1 DYLD_PRINT_INITIALIZERS=1 /Applications/Godot.app/Contents/MacOS/Godot --headless --quit --path . 2>&1 | grep -c "running initializer .*libgodot_cpp_ext"
```
