# Addon · GodotCppExt 使用与开发手册

> 基于官方 `godot-cpp` 4.7 的通用 C++20 GDExtension 运行时与多端构建底座。自动聚合工程各模块 `native/` 目录下的原生 `GDCLASS` 实现，支持编辑器免重启热重载、引擎原生线程池零分配并行计算、发版自动剥离测试代码以及全平台二进制指纹锁定。底层 C ABI 桥接、双堆内存、线程池与 CPU 缓存调度机制详见 [`_doc_godot_cpp_bridge.md`](_doc_godot_cpp_bridge.md)。

```text
addons/godot_cpp_ext/
├── _doc_godot_cpp_ext.md              # 本文档：架构契约、双端标准模板、分场景指南与排错手册
├── _doc_godot_cpp_bridge.md           # 桥接底层原理：C ABI、双堆内存、线程池与 CPU 缓存调度
├── plugin.cfg                         # 编辑器插件注册清单
├── godot_cpp_ext.gdextension          # 六端动态库路径映射清单，启用 reloadable = true
├── CMakeLists.txt                     # 自动聚合 native/*.cpp、注入编译优化与跨平台目标属性
├── editor/                            # 仅编辑器态辅助层，导出打包时物理剥离
│   ├── clangd_lsp_client.gd           # 常驻 clangd LSP 管道客户端，提供精准定义、引用与调用层次查询
│   ├── cpp_syntax_highlighter.gd      # 原生 C++ 语法高亮器，读取编辑器主题调色板并支持多行块注释
│   ├── plugin.gd                      # 注册高亮器、Syntax Trace 底部面板、Cmd+Click 跳转与异步编译菜单
│   ├── syntax_trace_dock.gd           # 底部跨语言调用链检索与分类跳转面板
│   └── trace_index.gd                 # GDScript 与 C++ 跨语言符号与上下游调用边静态索引器
├── cpp/                               # 极简 C++20 公共底座，导出打包时物理剥离
│   ├── core/                          # 零引擎依赖纯 C++20 核心原语，编入 curio_native_core 静态库
│   │   ├── ext_core.h                 # EntityId 整数句柄、有限浮点数清洗与核心库 ABI 常量
│   │   └── ext_core.cpp               # 核心库常驻符号锚点
│   ├── tests/                         # 零依赖纯 C++20 独立单元测试驱动，编入 curio_native_tests
│   │   ├── ext_test.h                 # CURIO_TEST 自注册宏与无异常数值断言宏
│   │   └── test_main.cpp              # 独立命令行单测主入口与核心自检用例
│   ├── register_types.cpp             # 动态库唯一导出符号入口与 SCENE 阶段统一类注册
│   ├── ext_registry.h                 # 提供 GODOT_EXT_CLASS 零侵入静态自注册宏
│   └── ext_parallel.h                 # 提供 parallel_for、CacheAligned 与 sanitize_finite
├── toolchain/                         # 编译工具链隔离目录，带 .gdignore 屏蔽编辑器扫描
│   ├── godot-cpp/                     # 官方 godot-cpp 4.7 源码树
│   ├── build.py                       # 多平台 CMake 编排与纯 C++ 独立单测命令行入口
│   ├── build_env.py                   # 工作区与跨平台 SDK/NDK 动态探测、原子落位及摘要归并
│   ├── doc_emitter.py                 # 渲染 Godot Help XML 并压缩生成内嵌文档 C++ 注册源文件
│   └── doc_parser.py                  # 解析 C++ GDCLASS 注释、签名与绑定契约产出结构化模型
└── bin/                               # 唯一随正式包发布的原生二进制产物目录
    ├── manifest.sha256                # 各平台产物 SHA-256 指纹清单
    ├── macos/                         # macOS Universal 动态库
    ├── android/                       # Android arm64-v8a 与 x86_64 动态库，16KB 页对齐
    ├── ios/                           # iOS arm64 Framework 动态框架包
    ├── windows/                       # Windows x86_64 动态库
    └── linux/                         # Linux x86_64 动态库
```

---

## 一、 核心工作流与扫描拓扑

```mermaid
flowchart LR
    EXT["各模块 native/*.cpp"] --> CMAKE["CMakeLists.txt 自动聚合"]
    CORE["cpp/ 公共注册与并行头"] --> CMAKE
    CMAKE --> BUILD["toolchain/build.py 编译剥离与签名"]
    BUILD --> BIN["bin/ 多端动态库 + manifest.sha256"]
    BIN --> GDE["godot_cpp_ext.gdextension 热重载挂载"]
    GDE --> GDS["GDScript 宿主按场景模式调度"]
```

### 1.1 动态三目标分流与源码发现规范

[`CMakeLists.txt`](CMakeLists.txt) 自动向上探测 `project.godot` 定位工程根，并以 `GLOB_RECURSE` 任意深度扫描 `src/` 下所有 `/native/` 目录，彻底消除目录层级深度硬编码隐患：

| 子目录约定 | 归属 CMake Target | 引擎头文件隔离策略 | `--release` 行为 |
| :--- | :--- | :--- | :--- |
| **`src/**/native/kernel/*.cpp`** | `curio_native_core` 静态库 | **物理断绝 `godot-cpp` 头文件与库链接**，承载纯 C++ 战斗、属性、寻路核心 | 自动排除 `src/test/` 子树 |
| **`src/**/native/*.cpp`** | `godot_cpp_ext` 动态库 | 直接作为动态库编译单元保留 `GODOT_EXT_CLASS`，私有链接 `curio_native_core` 与 `godot::cpp` | 自动排除 `src/test/` 子树 |
| **`src/**/native/tests/*.cpp`** | `curio_native_tests` 可执行程序 | 仅在 `build.py --target test` 下启用，跳过 `godot-cpp` 秒级运行纯 C++ 断言 | 始终不进入发布动态库 |

> [!IMPORTANT]
> `native/` 目录属于纯 C++ 编译单元专区，仅允许存放 `.cpp / .h / .hpp`，严禁混放 `.gd / .tscn / .tres` 资源文件。所有需注册到引擎的 `GODOT_EXT_CLASS` 必须写在直属 `native/*.cpp` 编译单元中，禁止放入未被链接的孤立静态库归档。

---

## 二、 公共底座 API 速查

| 端侧 | 头文件 / 工具类 | 符号签名 | 核心职责与使用要点 |
| :--- | :--- | :--- | :--- |
| **C++** | [`ext_registry.h`](cpp/ext_registry.h) | `GODOT_EXT_CLASS(ClassName)` | 置于 `.cpp` 文件末尾顶层作用域，在动态库 `SCENE` 阶段自动向 `ClassDB` 注册该类 |
| **C++** | [`ext_parallel.h`](cpp/ext_parallel.h) | `ext::parallel_for(total, min_grain, fn)` | 将 `[0, total)` 连续切片交由引擎 `WorkerThreadPool` 原生组任务并行执行；低于 `min_grain` 时单线程内联运行，零 `Callable` 堆分配 |
| **C++** | [`ext_parallel.h`](cpp/ext_parallel.h) | `ext::CacheAligned<T>` | 按硬件缓存行对齐封装局部统计槽位，Apple Silicon 对齐 128 字节，其余架构对齐 64 字节，消除多核写累加器伪共享 |
| **C++** | [`ext_parallel.h`](cpp/ext_parallel.h) | `ext::sanitize_finite(val, fallback)` | 过滤 `NaN` 与 `Inf` 非有限浮点数，防止异常物理量污染引擎变换矩阵与渲染包围盒 |
| **C++** | [`ext_parallel.h`](cpp/ext_parallel.h) | `ext::hardware_worker_count()` | 返回钳制在 `[1, 16]` 区间内的宿主逻辑核心数，配合 16 槽位栈数组完成无锁归约 |
| **GDScript** | [`register_types.cpp`](cpp/register_types.cpp) | `GodotCppExt.is_loaded() -> bool` | 常驻静态探针，发版剔除全部测试类后仍可用于启动期验证原生动态库已成功挂载 |
| **GDScript** | `NativeExtGuard` | `NativeExtGuard.has_class(name) -> bool` | 安全探测指定原生扩展类是否已注册，供双后端切换或可选测试算子回退判断 |
| **GDScript** | `NativeExtGuard` | `NativeExtGuard.verify_binary_integrity() -> Result` | 冷启动前置核验编辑器态 [`manifest.sha256`](bin/manifest.sha256) 与实际动态库摘要是否一致 |

---

## 三、 双端标准基础模板

原生扩展开发固定由 **C++ 实现模板** 与 **GDScript 调度模板** 成对组成：C++ 侧专注有界连续内存与批量吞吐，GDScript 侧负责生命周期托管、每帧单次跨界提交与退场内存释放。

### 3.1 模板一：C++ 原生实现模板

落位于对应模块的 `native/example_solver.cpp`，文件名采用全小写 `snake_case.cpp` 并与主类名 `1:1` 对应：

```cpp
// <一句话概述原生类职责>。
// 定位：为 <上游模块或脚本路径> 提供强类型 godot-cpp 原生实现。
// 核心流程：setup 有界分配连续缓冲 -> step 清洗增量并原地推进 -> get_values 连续块拷贝导出。
// 依赖边界：归属 <模块>/ext，仅单向依赖 godot-cpp 与公共底座头；禁用异常，随 RefCounted 引用计数自动回收。
#include "ext_parallel.h"
#include "ext_registry.h"
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <algorithm>
#include <cstdint>
#include <cstring>
#include <vector>

class ExampleSolver : public godot::RefCounted {
	GDCLASS(ExampleSolver, godot::RefCounted)

protected:
	// 向 Godot ClassDB 静态注册公开方法与参数名契约。
	static void _bind_methods() {
		using namespace godot;
		ClassDB::bind_method(D_METHOD("setup", "count"), &ExampleSolver::setup);
		ClassDB::bind_method(D_METHOD("step", "delta"), &ExampleSolver::step);
		ClassDB::bind_method(D_METHOD("get_values"), &ExampleSolver::get_values);
	}

public:
	// 单实例允许分配的元素上限，阻断异常入参引发不可控内存分配。
	static constexpr int32_t MAX_COUNT = 100000;

	// 按钳制后的合法容量初始化连续状态缓冲，负值或超限入参自动截断。
	void setup(int32_t p_count) {
		const auto safe_count = static_cast<size_t>(std::clamp<int32_t>(p_count, 0, MAX_COUNT));
		values_.assign(safe_count, 0.0f);
	}

	// 按清洗后的正有限帧间隔原地推进状态，非有限值或非正增量直接跳过且零堆分配。
	void step(float p_delta) noexcept {
		const float dt = ext::sanitize_finite(p_delta);
		if (dt <= 0.0f) {
			return;
		}
		for (float &v : values_) {
			v += dt;
		}
	}

	// 将内部连续缓冲一次性块拷贝为紧缩数组返回，空缓冲直接返回空实例。
	[[nodiscard]] godot::PackedFloat32Array get_values() const {
		godot::PackedFloat32Array out;
		if (values_.empty()) {
			return out;
		}
		out.resize(static_cast<int64_t>(values_.size()));
		std::memcpy(out.ptrw(), values_.data(), values_.size() * sizeof(float));
		return out;
	}

private:
	// 连续单精度状态缓冲，生命周期随当前 RefCounted 实例归零析构自动释放。
	std::vector<float> values_;
};

GODOT_EXT_CLASS(ExampleSolver)
```

### 3.2 模板二：GDScript 宿主调度模板

落位于同模块的 `stage/systems/example_sim_driver.gd` 或 `ui/flows/example_sim_driver.gd`，严禁在 GDScript 循环内逐元素跨界调用 C++ 方法：

```gdscript
class_name ExampleSimDriver
extends RefCounted

## 原生求解器宿主生命周期与单帧批量调度器。[br]
##
## 定位：在模块系统层托管 ExampleSolver 实例，收敛初始化、帧步长钳制、批量结果拉取与退场释放。[br]
## 核心流程：setup 创建并预分配原生缓冲 -> step_frame 单次跨界推进并拉取紧缩数组 -> dispose 显式断链回收原生内存。[br]
## 依赖边界：仅单向依赖本模块原生类 ExampleSolver 与 NativeExtGuard，零场景树节点强耦合。

## 允许传入原生层的单帧最大物理步长上限，单位秒。
const MAX_STEP_DELTA: float = 0.05

## 托管的底层 C++ 求解器强引用实例，退场调用 dispose 置空后立即触发原生缓冲析构。
var _solver: ExampleSolver = null


## 按目标容量初始化底层原生求解器，返回是否成功就绪。
func setup(capacity: int) -> bool:
	if not NativeExtGuard.has_class(&"ExampleSolver"):
		return false
	if _solver == null:
		_solver = ExampleSolver.new()
	_solver.setup(maxi(capacity, 0))
	return true


## 执行单帧跨界批量推进并返回最新状态紧缩数组，未就绪时返回空紧缩数组。
func step_frame(delta: float) -> PackedFloat32Array:
	if _solver == null or delta <= 0.0:
		return PackedFloat32Array()
	_solver.step(minf(delta, MAX_STEP_DELTA))
	return _solver.get_values()


## 显式释放底层 C++ 求解器引用，供舞台或页面退场钩子立即回收大块原生内存。
func dispose() -> void:
	_solver = null
```

### 3.3 双模板核心门禁约定

- **跨界频次最小化**：GDScript 与 C++ 之间每帧只允许发生 `1 ~ 2` 次粗粒度调用，输入输出一律走 `Packed*Array` 连续内存或 `RID` 句柄，严禁在千次循环内高频调单元素 C++ 接口。
- **三层注释与命名对齐**：C++ 文件名 `snake_case.cpp` 与 `GDCLASS` 类名 `1:1` 对应，形参加 `p_`、成员加尾 `_`，禁顶层 `using namespace godot;`；两端均补齐文件头、常量成员与方法注释，零括号赘述。
- **有界内存与显式退场**：C++ 侧 `setup` 必须经 `MAX_COUNT` 钳制容量，GDScript 宿主在场景 `_on_exit()` 或 `_exit_tree()` 中必须调用 `dispose()` 将 `_solver` 置 `null`，即时回收数兆连续 `std::vector` 缓冲。

---

## 四、 五大典型业务场景选型与用法指南

根据业务是否存在跨帧状态、渲染提交方式及是否挂入场景树，按以下五种模式对号选型：

| 场景模式 | 适用业务特征 | C++ 继承与绑定方式 | GDScript 调度落点与跨界数据通道 |
| :--- | :--- | :--- | :--- |
| **场景 1：无状态批处理纯算子** | 圆/多边形批量求交、视野遮挡测试、离线网格与配表转换 | `RefCounted` + `bind_static_method` | 在 `domain/rules/` 或 `queries/` 内直接静态调用，传只读 `Packed*Array` |
| **场景 2：有状态多核仿真 + 数组拉取** | 流场寻路、战争迷雾、弹簧布料、动态 `ArrayMesh` 重建 | `RefCounted` + `parallel_for` + `CacheAligned` | `stage/systems/` 或 `ui/flows/` 托管实例，每帧 `step` 后拉取 `Packed*Array` |
| **场景 3：万级实体零拷贝直刷 GPU** | 弹幕海、物理碎石/球群、大规模植被剔除 | `RefCounted` + `RenderingServer::multimesh_set_buffer` | 舞台在 `_ready` 取 `MultiMesh.get_rid()`，每帧传 `RID` 交由 C++ 直写显存缓冲 |
| **场景 4：自定义高频场景节点** | 高频自转锚点、程序化骨骼/相机驱动器、空间触发节点 | `Node` / `Node3D` + `ADD_PROPERTY` + `ADD_SIGNAL` | 直接挂入 `.tscn` 节点树；下行改属性调方法，上行 `connect` 信号，首行拦截编辑器态 |
| **场景 5：双后端对照与测试隔离** | 算法正确性对拍、性能基准压测、仅开发期调试算子 | `RefCounted`，源码置于 `src/test/<suite>/native/` | 用 `NativeExtGuard.has_class` 守卫，正式包 `--release` 自动剔除或回退脚本后端 |

---

### 场景 1 用法：无状态批处理纯算子

无跨帧成员状态时无需实例化，C++ 侧通过 `.ptr()` 零拷贝只读遍历，GDScript 侧在纯规则或查询层一行静态调用。

**C++ 实现** `native/spatial_hit_ops.cpp`：

```cpp
// 批量二维圆域点集筛选静态工具类。
// 定位：为业务模块提供零拷贝圆形范围命中索引提取纯函数。
// 核心流程：校验半径与空输入 -> 裸指针遍历计算距离平方 -> 输出命中下标紧缩数组。
// 依赖边界：归属模块 ext，仅依赖 godot-cpp 与 ext_registry.h。
#include "ext_registry.h"
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <cstdint>

class SpatialHitOps : public godot::RefCounted {
	GDCLASS(SpatialHitOps, godot::RefCounted)

protected:
	// 绑定静态圆域筛选纯函数。
	static void _bind_methods() {
		using namespace godot;
		ClassDB::bind_static_method(
			"SpatialHitOps",
			D_METHOD("collect_in_circle", "points", "center", "radius"),
			&SpatialHitOps::collect_in_circle
		);
	}

public:
	// 返回落在指定圆域内的点集下标列表，非正半径或空点集直接返回空数组。
	[[nodiscard]] static godot::PackedInt32Array collect_in_circle(
		const godot::PackedVector2Array &p_points,
		godot::Vector2 p_center,
		float p_radius
	) {
		godot::PackedInt32Array matched;
		if (p_radius <= 0.0f || p_points.is_empty()) {
			return matched;
		}
		const godot::Vector2 *pts = p_points.ptr();
		const float r2 = p_radius * p_radius;
		for (int64_t i = 0, n = p_points.size(); i < n; ++i) {
			if (pts[i].distance_squared_to(p_center) <= r2) {
				matched.push_back(static_cast<int32_t>(i));
			}
		}
		return matched;
	}
};

GODOT_EXT_CLASS(SpatialHitOps)
```

**GDScript 调度**：

```gdscript
# 在无头规则或查询类中直接静态调用，无需创建或托管实例生命周期
static func query_nearby_units(unit_positions: PackedVector2Array, blast_center: Vector2, blast_radius: float) -> PackedInt32Array:
	return SpatialHitOps.collect_in_circle(unit_positions, blast_center, blast_radius)
```

---

### 场景 2 用法：有状态多核仿真与紧缩数组拉取

当同屏实体达数千至数万且需喂给 2D 画布、迷雾贴图或动态网格时，C++ 侧用 `ext::parallel_for` 分片推进并用 16 槽位 `ext::CacheAligned` 无锁汇总计数，GDScript 系统层按生命周期 `setup -> step -> dispose` 调度。

**C++ 实现** `native/swarm_solver.cpp`：

```cpp
// 万级二维粒子牵引推进与捕获计数并行求解器。
// 定位：为实时玩法舞台提供多核无锁仿真后端。
// 核心流程：清洗帧间隔与目标点 -> parallel_for 分片积分与捕获判定 -> 归约返回本帧捕获总数。
// 依赖边界：归属模块 ext，依赖 godot-cpp、ext_parallel.h 与 ext_registry.h。
#include "ext_parallel.h"
#include "ext_registry.h"
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/vector2.hpp>
#include <algorithm>
#include <array>
#include <cstdint>
#include <cstring>
#include <vector>

class SwarmSolver : public godot::RefCounted {
	GDCLASS(SwarmSolver, godot::RefCounted)

protected:
	// 注册容量初始化、多核帧推进与坐标批量导出接口。
	static void _bind_methods() {
		using namespace godot;
		ClassDB::bind_method(D_METHOD("setup", "count"), &SwarmSolver::setup);
		ClassDB::bind_method(D_METHOD("step", "delta", "target", "radius"), &SwarmSolver::step);
		ClassDB::bind_method(D_METHOD("get_positions"), &SwarmSolver::get_positions);
	}

public:
	// 单实例最大粒子容量上限。
	static constexpr int32_t MAX_AGENTS = 200000;
	// 触发线程池分片的最小任务粒度门槛。
	static constexpr int32_t MIN_GRAIN = 512;

	// 按钳制后的容量预分配粒子坐标缓冲。
	void setup(int32_t p_count) {
		pos_.assign(static_cast<size_t>(std::clamp<int32_t>(p_count, 0, MAX_AGENTS)), godot::Vector2());
	}

	// 多核并行推进粒子向目标移动，无锁归约返回本帧进入捕获半径的粒子总数。
	int32_t step(float p_delta, godot::Vector2 p_target, float p_radius) {
		const float dt = std::clamp(ext::sanitize_finite(p_delta, 0.016f), 0.0f, 0.05f);
		if (dt <= 0.0f || pos_.empty()) {
			return 0;
		}
		const godot::Vector2 goal(ext::sanitize_finite(p_target.x), ext::sanitize_finite(p_target.y));
		const float r2 = std::max(0.0f, p_radius) * std::max(0.0f, p_radius);

		std::array<ext::CacheAligned<int32_t>, 16> slots{};
		ext::parallel_for(static_cast<int32_t>(pos_.size()), MIN_GRAIN, [&](int32_t p_b, int32_t p_e, int32_t p_w) {
			int32_t captured = 0;
			for (int32_t i = p_b; i < p_e; ++i) {
				auto &p = pos_[static_cast<size_t>(i)];
				p = p.move_toward(goal, 24.0f * dt);
				captured += static_cast<int32_t>(p.distance_squared_to(goal) <= r2);
			}
			slots[static_cast<size_t>(p_w & 15)].value += captured;
		});

		int32_t total = 0;
		for (const auto &s : slots) {
			total += s.value;
		}
		return total;
	}

	// 一次性内存块拷贝导出全部粒子当前坐标。
	[[nodiscard]] godot::PackedVector2Array get_positions() const {
		godot::PackedVector2Array out;
		if (pos_.empty()) {
			return out;
		}
		out.resize(static_cast<int64_t>(pos_.size()));
		std::memcpy(out.ptrw(), pos_.data(), pos_.size() * sizeof(godot::Vector2));
		return out;
	}

private:
	// 连续粒子二维坐标数组。
	std::vector<godot::Vector2> pos_;
};

GODOT_EXT_CLASS(SwarmSolver)
```

**GDScript 舞台系统调度**：

```gdscript
var _solver: SwarmSolver = null

func _on_enter(_params: BaseParams = null) -> void:
	_solver = SwarmSolver.new()
	_solver.setup(10000)

func _physics_process(delta: float) -> void:
	if _solver == null:
		return
	var captured: int = _solver.step(delta, _player_pos, 1.5)
	_arena_painter.submit_points(_solver.get_positions(), captured)

func _on_exit() -> void:
	_solver = null
```

---

### 场景 3 用法：万级实体零拷贝直刷 `RenderingServer`

当计算结果仅用于驱动 `MultiMeshInstance3D` 或 `MultiMeshInstance2D` 渲染而无需在 GDScript 侧读取单个坐标时，**不要把坐标数组拷回 GDScript**；直接在 C++ 内部拼装连续变换颜色浮点缓冲并调用 `RenderingServer::multimesh_set_buffer`，实现零脚本层数据中转。

**C++ 实现核心片段** `native/instanced_prop_solver.cpp`：

```cpp
// 三维粒子位置并行拼装并直刷 RenderingServer MultiMesh 缓冲求解器。
// 定位：为高密度三维实例化舞台提供零脚本拷贝的 GPU 缓冲直写后端。
// 核心流程：setup 预分配 16 浮点步幅渲染缓冲 -> flush_multimesh 并行写入 3x4 变换与 RGBA 颜色并提交 RID。
// 依赖边界：归属模块 ext，依赖 godot-cpp RenderingServer、ext_parallel.h 与 ext_registry.h。
#include "ext_parallel.h"
#include "ext_registry.h"
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/classes/rendering_server.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/rid.hpp>
#include <godot_cpp/variant/vector3.hpp>
#include <algorithm>
#include <cstdint>
#include <vector>

class InstancedPropSolver : public godot::RefCounted {
	GDCLASS(InstancedPropSolver, godot::RefCounted)

protected:
	// 注册缓冲预分配与 MultiMesh RID 直刷接口。
	static void _bind_methods() {
		using namespace godot;
		ClassDB::bind_method(D_METHOD("setup", "max_count"), &InstancedPropSolver::setup);
		ClassDB::bind_method(D_METHOD("flush_multimesh", "multimesh_rid"), &InstancedPropSolver::flush_multimesh);
	}

public:
	// 单个三维彩色实例固定步幅：12 位 Transform3D 行主序矩阵加 4 位 RGBA 颜色。
	static constexpr int32_t INSTANCE_STRIDE = 16;
	// 单实例允许分配的最大渲染容量。
	static constexpr int32_t MAX_INSTANCES = 50000;

	// 预分配位置数组与底层提交专用的连续浮点渲染缓冲。
	void setup(int32_t p_max_count) {
		const int32_t cap = std::clamp<int32_t>(p_max_count, 0, MAX_INSTANCES);
		pos_.assign(static_cast<size_t>(cap), godot::Vector3());
		render_buf_.resize(static_cast<int64_t>(cap) * INSTANCE_STRIDE);
	}

	// 并行填充实例矩阵与颜色并一次性提交给目标 MultiMesh RID。
	void flush_multimesh(godot::RID p_multimesh_rid) {
		auto *rs = godot::RenderingServer::get_singleton();
		if (rs == nullptr || !p_multimesh_rid.is_valid()) {
			return;
		}
		const auto active = static_cast<int32_t>(pos_.size());
		if (active <= 0) {
			rs->multimesh_set_visible_instances(p_multimesh_rid, 0);
			return;
		}
		float *dst = render_buf_.ptrw();
		ext::parallel_for(active, 256, [&](int32_t p_b, int32_t p_e, int32_t) {
			for (int32_t i = p_b; i < p_e; ++i) {
				const godot::Vector3 p = pos_[static_cast<size_t>(i)];
				float *out = dst + static_cast<size_t>(i) * INSTANCE_STRIDE;
				out[0] = 1.0f; out[1] = 0.0f; out[2] = 0.0f; out[3] = p.x;
				out[4] = 0.0f; out[5] = 1.0f; out[6] = 0.0f; out[7] = p.y;
				out[8] = 0.0f; out[9] = 0.0f; out[10] = 1.0f; out[11] = p.z;
				out[12] = 1.0f; out[13] = 1.0f; out[14] = 1.0f; out[15] = 1.0f;
			}
		});
		rs->multimesh_set_buffer(p_multimesh_rid, render_buf_);
		rs->multimesh_set_visible_instances(p_multimesh_rid, active);
	}

private:
	// 实例三维世界坐标数组。
	std::vector<godot::Vector3> pos_;
	// 复用提交给 RenderingServer 的连续交错浮点缓冲。
	godot::PackedFloat32Array render_buf_;
};

GODOT_EXT_CLASS(InstancedPropSolver)
```

**GDScript `RID` 直通调度**：

```gdscript
@onready var _mm_inst: MultiMeshInstance3D = %PropMultiMesh
var _solver := InstancedPropSolver.new()

func _ready() -> void:
	# MultiMesh 须开启 use_colors 并提前将 instance_count 设为相同最大容量
	_mm_inst.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	_mm_inst.multimesh.use_colors = true
	_mm_inst.multimesh.instance_count = 10000
	_solver.setup(10000)

func _process(_delta: float) -> void:
	_solver.flush_multimesh(_mm_inst.multimesh.get_rid())
```

---

### 场景 4 用法：自定义高频场景节点

当逻辑紧绑定单个 `Node3D / Node2D` 的每帧空间变换且需在编辑器 Inspector 暴露参数时，直接继承引擎节点类。**`_process` / `_physics_process` 首行必须判断 `is_editor_hint()` 提前返回**，阻止编辑器打开 `.tscn` 时静默修改场景数据：

```cpp
// 固定角速度绕轴自转并周期发射圈数信号的原生三维节点。
// 定位：为实时舞台提供零脚本开销的高频变换驱动节点组件。
// 核心流程：拦截编辑器预览态 -> 累加角位移旋转节点 -> 满整周发射 revolution_completed 信号。
// 依赖边界：归属模块 ext，仅依赖官方 godot-cpp 与公共底座头。
#include "ext_parallel.h"
#include "ext_registry.h"
#include <godot_cpp/classes/engine.hpp>
#include <godot_cpp/classes/node3d.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/property_info.hpp>
#include <cstdint>

class OrbitAnchor3D : public godot::Node3D {
	GDCLASS(OrbitAnchor3D, godot::Node3D)

protected:
	// 绑定 Inspector 属性读写器与整周完成信号。
	static void _bind_methods() {
		using namespace godot;
		ClassDB::bind_method(D_METHOD("set_angular_speed", "speed"), &OrbitAnchor3D::set_angular_speed);
		ClassDB::bind_method(D_METHOD("get_angular_speed"), &OrbitAnchor3D::get_angular_speed);

		ADD_PROPERTY(
			PropertyInfo(Variant::FLOAT, "angular_speed", PROPERTY_HINT_RANGE, "0.0,20.0,0.05"),
			"set_angular_speed",
			"get_angular_speed"
		);
		ADD_SIGNAL(MethodInfo("revolution_completed", PropertyInfo(Variant::INT, "lap_count")));
	}

public:
	// 整周弧度常量。
	static constexpr float TAU_RAD = 6.2831853f;

	// 设置清洗后的绕 Y 轴角速度，单位弧度每秒。
	void set_angular_speed(float p_speed) {
		angular_speed_ = ext::sanitize_finite(p_speed, 1.0f);
	}

	// 读取当前角速度配置值。
	[[nodiscard]] float get_angular_speed() const {
		return angular_speed_;
	}

	// 运行态每帧推进自转并在满整周时向上游发射信号。
	void _process(double p_delta) override {
		if (godot::Engine::get_singleton()->is_editor_hint()) {
			return;
		}
		const float step = angular_speed_ * static_cast<float>(p_delta);
		rotate_y(step);
		accumulated_rad_ += step;
		if (accumulated_rad_ >= TAU_RAD) {
			accumulated_rad_ -= TAU_RAD;
			++laps_;
			emit_signal("revolution_completed", laps_);
		}
	}

private:
	// 绕轴角速度，单位弧度每秒。
	float angular_speed_ = 1.5f;
	// 当前圈内已累计旋转弧度。
	float accumulated_rad_ = 0.0f;
	// 已完成的整周旋转累计次数。
	int32_t laps_ = 0;
};

GODOT_EXT_CLASS(OrbitAnchor3D)
```

**GDScript 装配壳信号监听**：

```gdscript
@onready var _orbit: OrbitAnchor3D = %OrbitAnchor

func _ready() -> void:
	_orbit.angular_speed = 3.0
	_orbit.revolution_completed.connect(_on_orbit_lap_completed)

func _on_orbit_lap_completed(lap_count: int) -> void:
	_hud.render_lap(lap_count)
```

---

### 场景 5 用法：双后端对照与发版测试剥离

位于 `src/test/<suite>/native/*.cpp` 的测试算子在 `--release` 正式发版构建时会被自动剥离，因此任何引用可选算子或支持 C++ / GDScript 双后端热切换的调度脚本，应统一通过 `NativeExtGuard` 做前置能力核验与优雅降级：

```gdscript
# 1. 应用冷启动前置核验：检查 GodotCppExt 常驻探针已挂载，并在编辑器态核对 manifest.sha256
var guard_res: Result = NativeExtGuard.verify_binary_integrity()
if guard_res.is_err():
	push_error(guard_res.error)

# 2. 双后端调度：探测指定原生类已编译挂载时走 C++ 通道，否则无缝回退纯 GDScript 实现
func _step_simulation(delta: float) -> void:
	if _prefer_native and NativeExtGuard.has_class(&"BallBoxSolver"):
		_cpp_solver.step_physics(delta)
		return
	_gd_fallback_sim.step_physics(delta)
```

---

## 五、 构建、热重载与多端发版命令手册

### 5.1 编辑器内高亮、链路追踪、热重载与编译数据库

1. 打开 Godot `Project -> Project Settings -> Plugins` 启用 `GodotCppExt`，文件系统面板会自动显示 `.c / .cc / .cpp / .cxx / .h / .hh / .hpp / .hxx / .inl / .cmake` 文件。
2. 双击打开任意 C/C++ 源文件或头文件时自动挂载 `C++` 原生语法高亮器与 `Cmd+Click` 定义跳转，也可通过 `Edit -> Syntax Highlighter -> C++` 手动切换；配色自动跟随 `text_editor/theme/highlighting/*` 主题配置。
3. 底部 `Syntax Trace` 面板与 `Project -> Tools -> Trace Symbol Chain` 支持 GDScript 与 C++ 跨语言调用链追踪：秒级列出 `定义 / 上游调用 / 下游调用 / 引用`，当工程存在 `build/compile_commands.json` 且宿主具备 `clangd` 时自动叠加热 LSP 精准结果，双击条目直达源码行。
4. 修改任意 `native/*.cpp` 后，点击顶部菜单 `Project -> Tools -> Build C++ Extensions`，[`editor/plugin.gd`](editor/plugin.gd) 在后台工作线程调用 [`toolchain/build.py`](toolchain/build.py) 执行增量编译并同步导出 `build/compile_commands.json` 供内置追踪与外部 IDE 使用，同时由 [`doc_emitter.py`](toolchain/doc_emitter.py) 与 [`doc_parser.py`](toolchain/doc_parser.py) 自动将 `//` 类注释与方法注释内嵌进开发态动态库供编辑器 Help 文档展示，`--release` 发版自动剥离。

### 5.2 命令行多端构建速查

```bash
# 0. 跳过 godot-cpp 毫秒级编译并运行全仓纯 C++ 核心库独立单元测试
python3 addons/godot_cpp_ext/toolchain/build.py --target test

# 1. 日常本地快速编译当前宿主架构开发库，保留测试类与热重载支持
python3 addons/godot_cpp_ext/toolchain/build.py

# 2. 编译 macOS arm64 + x86_64 通用开发动态库并完成 strip 与 ad-hoc 签名
python3 addons/godot_cpp_ext/toolchain/build.py --universal

# 3. 单独交叉编译 Android 双架构动态库，需已配置 ANDROID_NDK_ROOT 或 ANDROID_HOME
python3 addons/godot_cpp_ext/toolchain/build.py --target android --release

# 4. 单独交叉编译 iOS arm64 Framework，需在 macOS 宿主安装 Xcode iphoneos SDK
python3 addons/godot_cpp_ext/toolchain/build.py --target ios --release

# 5. 发版前一键全平台正式构建，强制剔除全部 src/test/**/native/ 测试源码并刷新指纹清单
python3 addons/godot_cpp_ext/toolchain/build.py --target all --release

# 6. 校验 bin/ 目录实际二进制与 manifest.sha256 指纹完全一致
(cd addons/godot_cpp_ext/bin && shasum -a 256 -c manifest.sha256)
```

---

## 六、 编译铁律与常见故障速查

### 6.1 C++ 编码五大硬约束

1. **禁用 C++ 异常**：全平台开启 `-fno-exceptions` / `/EHs-c-` 与 `GODOTCPP_DISABLE_EXCEPTIONS=ON`，严禁编写 `try`、`catch` 或 `throw`，错误请通过返回值或 `ERR_FAIL_COND_V` 宏处理。
2. **跨端浮点确定性**：已开启 `-ffp-contract=off` 与 `-fno-math-errno` 禁止编译器擅自融合乘加指令，编写确定性仿真时请统一使用 `float` 与 `<cmath>` 单精度函数。
3. **`parallel_for` 线程安全边界**：在 `ext::parallel_for` 回调内**严禁**操作 `SceneTree`、增删 `Node`、调用 `emit_signal` 或并发扩容同一个 `std::vector` / `Packed*Array`；工作线程仅允许按索引读写预先 `resize` 好的独立数组元素或各自的 `CacheAligned` 槽位。
4. **隐藏符号与防链接裁切**：全库默认 `-fvisibility=hidden`，每个扩展类必须直接在 `native/*.cpp` 顶层调用 `GODOT_EXT_CLASS(ClassName)`。
5. **编辑器帧钩子防护**：凡继承自 `Node` 家族并重写 `_ready`、`_process`、`_physics_process` 的原生类，若无需在编辑器视口内运行，首行必须判断 `Engine::get_singleton()->is_editor_hint()` 提前返回。

### 6.2 常见故障排查表

| 现象或报错信息 | 根因定位 | 解决方案 |
| :--- | :--- | :--- |
| GDScript 报 `Identifier "Xxx" not declared in the current scope` | 新增 `.cpp` 后尚未编译、未写 `GODOT_EXT_CLASS(Xxx)`，或源文件放到了扫描通配符之外的目录层级 | 确认文件位于模块 `native/*.cpp` 并以 `GODOT_EXT_CLASS(Xxx)` 结尾，重新运行 `build.py --universal` 后切回编辑器触发重载 |
| 编译报 `cannot use 'throw' with exceptions disabled` | 源码或引入的三方头使用了 C++ 异常语法 | 改用错误码、布尔返回值或 `ERR_FAIL_*` 宏替代异常控制流 |
| `parallel_for` 运行偶发崩溃或统计结果偏小 | 多个工作线程并发 `push_back` 同一容器，或共写同一整型变量产生数据竞争 | 提前主线程 `resize` 输出缓冲，统计计数改写 `std::array<ext::CacheAligned<T>, 16>` 按 `p_worker & 15` 归约 |
| Android 编译提示 `Android NDK not found; skipping Android build.` | 环境变量未配置且默认 SDK 目录下未安装 NDK | 设置 `ANDROID_NDK_ROOT` 或通过项目 `Env Sync` 工具面板对齐 Android SDK / NDK |
| macOS 加载动态库报代码签名校验失败 | 手动覆盖拷贝了 `.dylib` 但未重新执行 ad-hoc 签名 | 重新运行 `python3 addons/godot_cpp_ext/toolchain/build.py --universal` 自动完成 `strip -x` 与 `codesign --force --sign -` |
| 正式导出包报测试类找不到 | `--release` 模式按设计物理剔除了 `src/test/**/native/` | 生产代码严禁依赖 `src/test/` 下的测试扩展类；公共业务原生类应落位于对应 `framework / modules` 的 `native/` 目录 |
