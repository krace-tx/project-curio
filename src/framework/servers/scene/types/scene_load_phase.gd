class_name SceneLoadPhase
extends RefCounted

## 场景加载管线（Stage 3）内部的四段式真实进度阶段定义。
enum Phase {
	SCENE_LOAD = 0,    ## 阶段 1：目标主场景 PackedScene 及其静态内联依赖后台线程加载
	ASSET_PRELOAD = 1, ## 阶段 2：场景声明的动态池化资产 (_get_preload_assets) 批量并发预载
	SHADER_WARMUP = 2, ## 阶段 3：场景声明的着色器与材质 (_get_warmup_shaders) 分帧 GPU PSO 预编译
	SCENE_ENTER = 3,   ## 阶段 4：新场景隐身挂载入树并执行 _on_enter 业务初始化装配
	READY = 4,         ## 阶段 5：首帧排版与管线全部就绪，准备揭幕
}

const SCENE_LOAD: int = Phase.SCENE_LOAD
const ASSET_PRELOAD: int = Phase.ASSET_PRELOAD
const SHADER_WARMUP: int = Phase.SHADER_WARMUP
const SCENE_ENTER: int = Phase.SCENE_ENTER
const READY: int = Phase.READY


## 将阶段枚举转换为稳定的语义化 [StringName] 标识（供日志诊断或 UI 本地化映射使用）。
static func to_key(phase: int) -> StringName:
	match phase:
		Phase.SCENE_LOAD:
			return &"scene_load"
		Phase.ASSET_PRELOAD:
			return &"asset_preload"
		Phase.SHADER_WARMUP:
			return &"shader_warmup"
		Phase.SCENE_ENTER:
			return &"scene_enter"
		Phase.READY:
			return &"ready"
		_:
			return &"unknown"
