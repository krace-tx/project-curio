class_name ShaderWarmupConfig
extends Resource

## 着色器分片预热清单配置资源，用于声明作用域待预热资源路径、单帧预算与缓存钉住策略。[br]
## 既可保存为 [code].tres[/code] 供编辑器检视器配置，也可在模块启动期通过 [code]from_paths[/code] 代码构造。


#region 默认预算常量

## 默认单帧 GPU 烘烤耗时预算上限，单位毫秒。
const DEFAULT_FRAME_BUDGET_MS: float = 6.0

#endregion


#region 检视器配置属性

@export_group("Warmup Manifest")
## 显式待预热的着色器、材质、网格或场景资源路径列表。
@export var shader_paths: PackedStringArray = []

@export_group("Performance & Cache Policy")
## 单帧最大 GPU 烘烤耗时预算，单位毫秒，超限后让出至下一渲染帧继续。
@export_range(1.0, 16.0, 0.5) var frame_budget_ms: float = DEFAULT_FRAME_BUDGET_MS

## 作用域激活期间是否将已加载着色器相关资源钉住在资产缓存中，防止切场反复重建。
@export var pin_in_asset_cache: bool = true

#endregion


#region 公开辅助方法

## 清洗空白、去重并过滤磁盘上不存在的路径，返回可直接送入预热管线的有效路径列表。
func get_valid_paths() -> Array[String]:
	var valid: Array[String] = []
	var seen: Dictionary = {}
	for raw_path: String in shader_paths:
		var cleaned: String = raw_path.strip_edges()
		if cleaned.is_empty() or seen.has(cleaned) or not ResourceLoader.exists(cleaned):
			continue
		seen[cleaned] = true
		valid.append(cleaned)
	return valid


## 由代码路径列表构造轻量预热清单，并将耗时预算钳制在 1.0 至 16.0 毫秒区间。
static func from_paths(
	paths: Array[String],
	budget_ms: float = DEFAULT_FRAME_BUDGET_MS,
	pin_assets: bool = true
) -> ShaderWarmupConfig:
	var cfg := ShaderWarmupConfig.new()
	cfg.shader_paths = PackedStringArray(paths)
	cfg.frame_budget_ms = clampf(budget_ms, 1.0, 16.0)
	cfg.pin_in_asset_cache = pin_assets
	return cfg

#endregion
