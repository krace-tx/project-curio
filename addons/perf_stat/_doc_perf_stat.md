# Addon · PerfStat

> 对标 Unreal Engine `stat` 命令族与屏幕调试打印系统的 Godot 4 轻量零开销性能监控与直观诊断插件。

```text
addons/perf_stat/
├── _doc_perf_stat.md                  # 本文档
├── plugin.cfg                         # 插件注册清单
├── plugin.gd                          # 自动挂载/卸载 PerfStat Autoload
├── perf_stat.gd                       # 零泄漏公共门面，Release 默认剔除内部核
├── perf_stat_provider.gd              # 对外开放的自定义指标组基类 PerfStatProvider
└── internal/                          # [!perf_overlay] 控制导出的内部实现区
	├── perf_stat_runtime.gd           # 状态协调、诊断驱动、动态 GPU 计时、快捷键与手势
	├── core/                          # RingBuffer、注册表、Scope 探针、诊断分析器、命令路由
	│   └── stat_diagnostic_analyzer.gd
	├── providers/                     # strip / fps / unit / unitgraph / rhi / pso / memory / physics / scopes
	│   └── strip_stat_provider.gd
	└── overlay/                       # 单节点 Control._draw 面板与底部统一交互抽屉
```

---

## 一、 核心能力

- **三层渐进式直观诊断**：结论前置，由 L1 顶部单行极简胶囊条、L2 带占比条与嵌入微图表的展开卡片、L3 底部统一交互抽屉组成，拒绝原始数字堆砌。
- **单节点零观察者绘制**：全部胶囊条、诊断卡片、嵌入折线图与 `unitgraph` 4 通道曲线统一在单一 `Control._draw` 中渲染，启用等宽字体防数值抖动，保持闲置停帧零开销。
- **自动归因与卡顿锁存**：`StatDiagnosticAnalyzer` 实时判定 `BOUND: GPU / GAME / DRAW / PHYS / VSYNC`，捕捉 `>= 33.33 ms` 或着色器编译尖峰并锁存 4 秒归因徽标，配合堆内存 10 秒斜率预警。
- **交互控制全面收口**：快捷键 `F3` 轮切四档渐进预设、`F4` 开关曲线、`F5` 或三指点击呼出底部统一抽屉，按注册表动态生成指标按钮并内建 `viewmode` 一键视图切换。
- **正式包零残留裁剪**：[`perf_stat.gd`](perf_stat.gd) 动态加载内部实现，结合 [`.exportignore`](../../.exportignore) 在未勾选 `perf_overlay` 特性标签的发布包中自动剥离 `internal/`。

---

## 二、 常用指令与接口速查

| 入口 | 示例 | 别名与快捷键 | 作用 |
| :--- | :--- | :--- | :--- |
| **L1 极简胶囊** | `PerfStat.exec("stat strip")` | `bar` / `compact` / `F3` | 开关顶部单行 FPS、Frame、GPU、DC、VRAM、瓶颈标签与卡顿锁存 |
| **统计面板** | `PerfStat.exec("stat fps")` | `F3` 渐进四档预设 | 开关 FPS、1% Low、帧耗时与内嵌迷你趋势折线图 |
| **分阶段预算** | `PerfStat.exec("stat unit")` / `stat unitgraph` | `graph` / `F4` | 开关 `AVG` / `PEAK` 分阶段耗时占比与四通道 PSO 打点曲线 |
| **渲染与着色器** | `PerfStat.exec("stat rhi")` / `stat pso` | `-` | 查看 DrawCall 占比条、显存结构条与 PSO 编译总量及周期增量 |
| **内存与物理** | `PerfStat.exec("stat memory")` / `stat physics` | `mem` / `phys` | 查看静态堆斜率预警、孤儿节点、物理刚体与音频延迟 |
| **代码作用域** | `PerfStat.exec("stat scopes")` | `scope` | 按 `AVG` / `PEAK` 双列查看前 8 个最耗时自定义作用域 |
| **批量与画布控制** | `stat all` / `stat none` / `perf.scale 1.25` | `perf.clear` / `help` | 批量启停全部组、缩放 HUD 范围为 `0.75 ~ 2.0` 倍、清空消息与锁存 |
| **渲染视图** | `PerfStat.exec("viewmode overdraw")` | 底部抽屉 `View` 行 | 运行时热切 `lit` / `wireframe` / `overdraw` / `unshaded` 等调试视图 |
| **屏幕打印** | `PerfStat.print_screen("msg", Color.CYAN, 2.0, &"slot")` | `-` | 支持传入 `slot_key` 原地覆盖更新数值，无 Key 按 TTL 滚动消隐 |
| **代码块计时** | `PerfStat.begin_scope(&"tick")` / `end_scope(&"tick")` | `-` | 微秒级测算自定义逻辑并同步暴露至 Godot 原生 Profiler 曲线 |

`F3` 四档渐进预设依次轮切为：全关闭 -> 仅 L1 `strip` 胶囊条 -> `strip + fps + unit` 核心诊断 -> `strip + fps + unit + unitgraph + rhi + pso + memory` 全量深度分析。

---

## 三、 指标参数与数据口径说明

### 通用统计口径与着色等级

- **刷新节流周期**：非曲线面板默认按 `DISPLAY_REFRESH_INTERVAL = 0.16` 秒约 6.25 Hz 刷新一次显示文本，启用 `unitgraph` 或存在倒计时屏幕消息时按帧同步快照重绘。
- **严重程度分级**：由 [`perf_stat_provider.gd`](perf_stat_provider.gd) 中 `PerfStatProvider.Severity` 统一判定。`OK = 0` 正常态数值采用低噪冷灰白、`WARN = 1` 亮琥珀色预警、`CRIT = 2` 亮红色越限告警，卡片左边缘同步显示最高严重度竖条。
- **滑窗统计算法**：`StatRingBuffer` 采用零 GC 预分配环形队列。`EMA` 为指数移动平均，用于吸收单帧偶发毛刺并作为正向或逆向阈值判定基准；`Peak` 取最近 `60` 帧窗口最大值；`1% Low` 取缓冲区耗时最高 `0.99` 分位折算帧率。

### 3.1 `PERF STRIP` 顶部 L1 极简状态胶囊与自动归因

组标识 `strip`，别名 `bar`、`compact`，依赖阶段采样与 `StatDiagnosticAnalyzer` 实时诊断，按每帧 `sample_tick` 去重共享采集结果。

| 显示字段 | 数据来源与判定逻辑 | 含义说明 | 状态提示规则 |
| :--- | :--- | :--- | :--- |
| 状态指示圆点 | 综合 `fps`、`frame`、`bound` 与 `alert` 最高严重度 | 一眼反馈当前是否健康 | 绿正常 / 琥珀预警 / 红告警 |
| `FPS / Frame / GPU` | 来自 `UnitStatProvider` 阶段 `EMA` 均值 | 展示平滑帧率、主循环总耗时与显卡耗时 | 分别按 60 帧与 30 帧预算阶梯着色 |
| `DC / VRAM` | `RENDER_TOTAL_DRAW_CALLS_IN_FRAME` 与总显存 MiB | 快速确认渲染批次数与显存驻留规模 | `DC` 于 `800 / 2000` 阶梯告警 |
| `BOUND` 诊断徽标 | `classify_bound` 对比 `Frame / Game / Phys / Draw / GPU` | 自动给出主瓶颈结论 `OK`、`BOUND: VSYNC`、`BOUND: GPU`、`BOUND: GAME`、`BOUND: DRAW`、`BOUND: PHYS` | 处于 14.5ms 内显示 `OK`；疑似锁帧显示 `BOUND: VSYNC`；其余按主阶段阈值着色 |
| `HITCH` 锁存徽标 | 单帧 `frame_ms >= 33.33` 或 `pso_delta > 0` 触发 | 锁定展示最近 4 秒内的卡顿归因，如 `PSO +N`、`GPU/GAME/DRAW/PHYS` 或 `STALL` | 仅在 4 秒锁存窗口内动态挂出 |
| `ALERT` 汇总徽标 | 按优先级检测 `Orphans > 0`、堆爬升或 `DC >= 2000` | 暴露游离节点泄漏 `LEAK N`、堆斜率预警 `MEM ↑` 与过高批次 | 无异常时自动隐藏 |

### 3.2 `STAT FPS` 帧率与稳定性指标

组标识 `fps`，缓冲区容量 `240` 帧，平滑系数 `ema_alpha = 0.12`。卡片底部内嵌 28px 迷你帧耗时 Sparkline 与 `16.67 ms` 参考线，当处于卡顿锁存窗口时标题栏亮起 `HITCH` 徽标。

| 显示字段 | 数据来源与计算公式 | 含义说明 | 单位 | WARN 阈值 | CRIT 阈值 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `FPS` | `1000.0 / ema_ms` | 基于每帧真实微秒间隔 `Time.get_ticks_usec` 平滑折算的当前帧率 | `FPS` | `<= 55.0` | `<= 30.0` |
| `1% Low` | `1000.0 / percentile_high(0.99)` | 最近 `240` 帧内最慢 `1%` 长尾帧折算帧率，衡量偶发掉帧与卡顿下限 | `FPS` | `<= 45.0` | `<= 24.0` |
| `Frame` | `ema_ms` | 主循环总帧耗时 EMA 平滑值并附行内预算进度条 | `ms` | `>= 16.67` | `>= 33.33` |
| `Peak` | `peak_window(60)` | 最近 `60` 帧滑动窗口内最大单帧耗时峰值并附行内预算进度条 | `ms` | `>= 20.0` | `>= 35.0` |

### 3.3 `STAT UNIT` 与 `UNIT GRAPH` 分阶段耗时与实时曲线

组标识 `unit` 与 `unitgraph`，缓冲区容量 `240` 帧，平滑系数 `ema_alpha = 0.14`，均声明 `requires_gpu_timing() == true`，激活后自动启用 `RenderingServer.viewport_set_measure_render_time`。

`STAT UNIT` 标题栏挂载 `BOUND` 结论徽标，顶置 `16.67 ms` 多段阶段预算条，正文使用独立 `AVG` 与 `PEAK` 双列表头并逐行铺设耗时占比条：

| 显示字段 | 数据来源与计算公式 | 含义说明 | 单位 | WARN 阈值 | CRIT 阈值 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `Frame` | `ctx["frame_ms"]` | 主循环完整单帧间隔耗时 | `ms` | `>= 16.67` | `>= 33.33` |
| `Game` | `Performance.TIME_PROCESS * 1000.0` | 引擎 `_process` 主线程逻辑、UI 与游戏脚本耗时 | `ms` | `>= 16.67` | `>= 33.33` |
| `Physics` | `Performance.TIME_PHYSICS_PROCESS * 1000.0` | 物理固定步进与碰撞检测解算耗时 | `ms` | `>= 16.67` | `>= 33.33` |
| `Draw` | `RenderingServer.viewport_get_measured_render_time_cpu` | 当前视口向渲染服务器整理并提交绘制命令的 CPU 渲染耗时 | `ms` | `>= 16.67` | `>= 33.33` |
| `GPU` | `RenderingServer.viewport_get_measured_render_time_gpu` | 当前视口显卡管线实际顶点处理、光栅化与着色的 GPU 耗时 | `ms` | `>= 16.67` | `>= 33.33` |

`UNIT GRAPH` 实时曲线规范：

- **自动防遮挡布局**：固定锚定右下角且抬升避让底部交互抽屉，右侧统计卡片流自动收缩列底界并左换列，绝不压盖曲线面板。
- **波形缓存与坐标**：绘制最近 `240` 帧历史序列；纵轴固定量程 `0.0 ~ 40.0 ms`，参考线对应 `16.67 ms` 绿色 `16.6` 与 `33.33 ms` 琥珀色 `33.3`。
- **通道配色与实时读数**：标题栏实时显示 `Frm` 红、`Game` 绿、`Draw` 蓝、`GPU` 琥珀的当前平滑值。
- **PSO 尖峰打点**：凡存在管线编译增量的帧，在对应横坐标自动绘制洋红色垂直打点线与顶标，一眼区分逻辑尖峰与着色器编译卡顿。

### 3.4 `STAT RHI` 渲染批次与显存占用

组标识 `rhi`，顶部附带 `Tex` 与 `Buf` 显存结构比例分段条，`Primitives` 大数按 `K` 或 `M` 压缩显示。

| 显示字段 | 引擎监视器常量 | 含义说明 | 单位 | WARN 阈值 | CRIT 阈值 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `Draw Calls` | `Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME` | 当帧提交至图形后端的总绘制调用批次数并附预算占比条 | `次` | `>= 800` | `>= 2000` |
| `Primitives` | `Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME` | 当帧提交光栅化的图元与三角面片总数并附预算占比条 | `个` | `>= 500000` | `>= 1500000` |
| `Objects` | `Performance.RENDER_TOTAL_OBJECTS_IN_FRAME` | 当帧参与渲染流程的可见实例对象总数 | `个` | `-` | `-` |
| `VRAM` | `Performance.RENDER_VIDEO_MEM_USED / 1048576.0` | 图形驱动与引擎当前占用的总显存大小 | `MiB` | `-` | `-` |
| `Textures` | `Performance.RENDER_TEXTURE_MEM_USED / 1048576.0` | 当前显存中纹理贴图资源占用 | `MiB` | `-` | `-` |
| `Buffers` | `Performance.RENDER_BUFFER_MEM_USED / 1048576.0` | 当前显存中顶点、索引与常量缓冲占用 | `MiB` | `-` | `-` |

### 3.5 `STAT PSO` 管线状态编译卡顿监控

组标识 `pso`，使用独立 `TOTAL` 与 `DELTA` 双列表头，首帧采样仅建基线避免假阳性增量。只要任意项在本刷新周期增量 `> 0`，整行标为 `WARN`。

| 显示字段 | 引擎监视器常量 | 含义说明 | 单位 | WARN 阈值 | CRIT 阈值 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `Canvas` | `Performance.PIPELINE_COMPILATIONS_CANVAS` | 2D CanvasItem 管线触发的着色器编译计数 | `次` | `DELTA > 0` | `-` |
| `Mesh` | `Performance.PIPELINE_COMPILATIONS_MESH` | 3D Mesh 网格渲染管线编译计数 | `次` | `DELTA > 0` | `-` |
| `Surface` | `Performance.PIPELINE_COMPILATIONS_SURFACE` | 材质表面着色器变体管线编译计数 | `次` | `DELTA > 0` | `-` |
| `Draw` | `Performance.PIPELINE_COMPILATIONS_DRAW` | 绘制提交期触发的渲染状态管线编译计数 | `次` | `DELTA > 0` | `-` |
| `Spec` | `Performance.PIPELINE_COMPILATIONS_SPECIALIZATION` | SPIR-V 特化常量管线编译计数 | `次` | `DELTA > 0` | `-` |

### 3.6 `STAT MEMORY` 内存与对象泄漏排查

组标识 `memory`，别名 `mem`。卡片标题栏优先展示 `LEAK N` 孤儿节点红标，若无孤儿节点但在累积超过 `6.0` 秒的采样窗口内检测到斜率 `>= 4.0 MiB/min` 且至少 `60%` 间隔单调不降，则挂出 `+X.X MiB/m` 堆增长预警徽标。

| 显示字段 | 引擎监视器常量 | 含义说明 | 单位 | WARN 阈值 | CRIT 阈值 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `Static` | `Performance.MEMORY_STATIC / 1048576.0` | 引擎与脚本当前分配的静态堆内存大小 | `MiB` | `-` | `-` |
| `Peak` | `Performance.MEMORY_STATIC_MAX / 1048576.0` | 本次运行期内静态堆内存到达的历史峰值 | `MiB` | `-` | `-` |
| `Objects` | `Performance.OBJECT_COUNT` | 当前引擎内存活的 `Object` 对象总数 | `个` | `-` | `-` |
| `Resources` | `Performance.OBJECT_RESOURCE_COUNT` | 当前常驻内存的 `Resource` 资源实例数 | `个` | `-` | `-` |
| `Nodes` | `Performance.OBJECT_NODE_COUNT` | 当前存在的 `Node` 节点实例总数 | `个` | `-` | `-` |
| `Orphans` | `Performance.OBJECT_ORPHAN_NODE_COUNT` | 脱离场景树但未释放的游离孤儿节点数 | `个` | `-` | `> 0` |

### 3.7 `STAT PHYSICS` 物理求解与音频延迟

组标识 `physics`，别名 `phys`，关键活跃对象与音频延迟附带行内进度条。

| 显示字段 | 引擎监视器常量 | 含义说明 | 单位 | WARN 阈值 | CRIT 阈值 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `3D Bodies` | `Performance.PHYSICS_3D_ACTIVE_OBJECTS` | 3D 物理世界中当前激活非休眠对象数量 | `个` | `>= 250` | `>= 800` |
| `3D Pairs` | `Performance.PHYSICS_3D_COLLISION_PAIRS` | 3D 广义碰撞阶段生成的潜在碰撞对总数 | `对` | `-` | `-` |
| `3D Islands` | `Performance.PHYSICS_3D_ISLAND_COUNT` | 3D 约束求解划分的独立连通岛个数 | `个` | `-` | `-` |
| `2D Bodies` | `Performance.PHYSICS_2D_ACTIVE_OBJECTS` | 2D 物理世界中当前激活非休眠对象数量 | `个` | `>= 250` | `>= 800` |
| `2D Pairs` | `Performance.PHYSICS_2D_COLLISION_PAIRS` | 2D 广义碰撞阶段生成的潜在碰撞对总数 | `对` | `-` | `-` |
| `Audio Lat` | `Performance.AUDIO_OUTPUT_LATENCY * 1000.0` | 音频服务器混音输出缓冲延迟 | `ms` | `>= 40.0` | `>= 80.0` |

### 3.8 `STAT SCOPES` 自定义代码作用域耗时

组标识 `scopes`，别名 `scope`，单作用域环形缓存容量 `120` 次，`ema_alpha = 0.15`。卡片采用独立 `AVG` 与 `PEAK` 双列表头并逐行附带占 16.67ms 预算横向条，同时自动注册 `PerfStat/<scope_id>` 引擎 Profiler 时间监视器。

| 显示字段 | 数据来源 | 含义说明 | 单位 | WARN 阈值 | CRIT 阈值 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `<scope_id> x<calls>` | `StatScopeProfiler` + `StatRingBuffer` | 按 `EMA` 降序展示最多前 `8` 个热点作用域的 `AVG` 与 `PEAK` 耗时及调用次数 | `ms` | `>= 2.0` | `>= 8.0` |
| `Active` | 无活跃作用域占位行 | 尚未有任何自定义作用域记录时固定显示 `None` | `-` | `-` | `-` |

---

## 四、 `viewmode` 渲染调试视图参数说明

可通过底部交互抽屉 `View` 行一键点击切换，或执行控制台 `viewmode <模式名>` 与脚本 `PerfStat.set_viewmode`，底层即时修改当前根视口的 `Viewport.debug_draw` 属性。

| 参数名 | 快捷按钮 | Godot 枚举映射 | 调试用途 |
| :--- | :--- | :--- | :--- |
| `lit` | `Lit` | `Viewport.DEBUG_DRAW_DISABLED` | 恢复正常完整光照、阴影与后处理渲染 |
| `wireframe` | `Wire` | `Viewport.DEBUG_DRAW_WIREFRAME` | 显示网格线框，排查模型布线密度与 LOD 切换时机 |
| `overdraw` | `Over` | `Viewport.DEBUG_DRAW_OVERDRAW` | 显示像素过度绘制热度，定位半透明叠层与片元填充瓶颈 |
| `unshaded` | `Unsh` | `Viewport.DEBUG_DRAW_UNSHADED` | 关闭光照与阴影计算，单独验证基础贴图与几何体耗时 |
| `lighting` | `Lite` | `Viewport.DEBUG_DRAW_LIGHTING` | 仅渲染光照贡献结果，排查实时光源范围与重叠衰减 |
| `normal` | `Norm` | `Viewport.DEBUG_DRAW_NORMAL_BUFFER` | 可视化法线缓冲区，核查法线贴图与模型平滑组异常 |
| `shadow` | `-` | `Viewport.DEBUG_DRAW_SHADOW_ATLAS` | 查看实时阴影图集分配区域与分辨率利用率 |
| `occluders` | `-` | `Viewport.DEBUG_DRAW_OCCLUDERS` | 显示遮挡剔除几何体覆盖状态 |

---

## 五、 自定义指标组扩展

继承 [`perf_stat_provider.gd`](perf_stat_provider.gd) 定义的全局基类 `PerfStatProvider`，调用 `PerfStat.register_provider` 即可自动生成底部快捷按钮并接入 HUD 卡片、双列表头、行内进度条与标题徽标渲染。

```gdscript
extends PerfStatProvider

var _last_count: int = 0
var _peak_count: int = 0


func get_group_id() -> StringName:
	return &"gameplay"


func get_title() -> String:
	return "STAT GAMEPLAY"


func get_short_label() -> String:
	return "Game"


func get_column_headers() -> PackedStringArray:
	return PackedStringArray(["CUR", "PEAK"])


func get_card_badge(_ctx: Dictionary) -> Dictionary:
	if _last_count >= 150:
		return {"text": "HIGH", "severity": Severity.WARN}
	return {}


func sample(_ctx: Dictionary) -> void:
	_last_count = get_tree_node_estimate()
	_peak_count = maxi(_peak_count, _last_count)


func build_rows(_ctx: Dictionary) -> Array[Dictionary]:
	var sev: int = PerfStatProvider.budget_severity(float(_last_count), 100.0, 200.0)
	return [
		PerfStatProvider.row_pair("Actors", str(_last_count), str(_peak_count), sev, float(_last_count) / 200.0),
	]


func reset() -> void:
	_last_count = 0
	_peak_count = 0


func get_tree_node_estimate() -> int:
	return 42
```

注册方式如下，注册后立即出现在底部快捷开关栏并支持 `PerfStat.exec("stat gameplay")`。

```gdscript
PerfStat.register_provider(GameplayStatProvider.new())
```
