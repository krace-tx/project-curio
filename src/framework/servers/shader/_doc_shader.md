# Shader · 作用域分片预热与 GPU PSO 生命周期管理

## 核心定位

全框架统一的着色器预热调度与 GPU 管线状态对象分帧编译子系统，门面为 [`BaseShaderSystem`](base_shader_system.gd)，业务层通过 `App.shader` 访问。
将着色器预热按**启动常驻 `boot`**、**业务模块 `module:<id>`** 与**单场景 `scene:<path>`** 三级作用域分片管理，实现启动期零 I/O 登记、进场按需并发加载与分帧烘烤、退场按跨作用域引用计数自动释放缓存租约。

```text
src/framework/servers/shader/
├── _doc_shader.md                      # 本文档
├── base_shader_system.gd               # 公开门面契约 BaseShaderSystem
├── types/
│   ├── shader_warmup_config.gd         # 纯路径与预算配置资源 ShaderWarmupConfig
│   ├── shader_warmup_report.gd         # 预热诊断报告契约 ShaderWarmupReport
│   └── shader_scope_snapshot.gd        # 作用域运行期状态快照 ShaderScopeSnapshot
└── internal/
    ├── shader_system.gd                # 核心调度实现 ShaderSystem
    ├── shader_scope_registry.gd        # 作用域注册表与引用计数 Pin 租约内核
    └── shader_warmer.gd                # 底层 SceneState 提取与微缩暗箱分帧烘烤驱动
```

---

## 一、 分模块作用域流转

1. **启动期零 I/O 注册**：模块启动阶段通过 `App.shader.register_scope` 或 `App.shader.register_paths` 登记 `BaseShaderSystem.module_scope_id(module_id)`，仅保存元数据，不触发磁盘读取与 GPU 编译。
2. **启动公共预热**：冷启动仅激活 `BaseShaderSystem.SCOPE_BOOT` 全局公共着色器作用域并常驻缓存。
3. **场景切场自动分配与回收**：场景通过 [`BaseScene._get_shader_scopes`](../scene/base_scene.gd) 声明归属的模块作用域，或通过 `_get_warmup_shaders` 声明单场景临时路径；[`ScenePipeline`](../scene/internal/scene_pipeline.gd) 在 `SHADER_WARMUP` 阶段自动激活并在场景退栈销毁时按引用计数释放租约。
4. **画质变更增量补烤**：调用 `App.shader.rewarm_active_scopes()` 仅对当前处于激活态的作用域重新烘烤，绝不触碰未进入模块。

---

## 二、 使用范式

```gdscript
# 1. 模块启动期零 I/O 注册模块级着色器清单
func register_shaders() -> void:
	var scope_id: StringName = BaseShaderSystem.module_scope_id(&"battle")
	App.shader.register_paths(scope_id, [
		"res://path/to/module_effect.gdshader",
	])

# 2. 场景声明归属的着色器作用域，由 ScenePipeline 自动激活与释放
func _get_shader_scopes(_params: BaseParams = null) -> Array[StringName]:
	return [BaseShaderSystem.module_scope_id(&"battle")]
```
