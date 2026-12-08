class_name ShaderWarmupReport
extends BaseParams

## 着色器与 GPU 渲染管线状态对象预热诊断报告。[br]
## 汇总单次预热的资源输入量、静态提取变体数、实际 GPU 烘烤数、缓存命中跳过数及分帧耗时，供启动流与场景切换做性能审计。[br]
## 继承自 [BaseParams]，支持直接序列化写入遥测与日志。


#region 统计指标属性

## 本次预热输入的原始资源总数，涵盖着色器、材质、场景与网格。
var total_inputs: int = 0

## 经 [SceneState] 静态穿透解析出的有效材质与图元载体组合总数。
var extracted_count: int = 0

## 本次实际送入微缩暗箱舞台并经 [code]RenderingServer.frame_post_draw[/code] 完成 GPU 真绘制编译的管线数。
var newly_baked: int = 0

## 命中当前视口画质签名缓存并直接跳过的管线数。
var skipped_cached: int = 0

## 自适应分帧步进器实际消耗的渲染帧数，每次等待帧绘制完成计 1 帧。
var frames_used: int = 0

## 预热全流程从静态解析到暗箱销毁的总耗时，单位毫秒。
var total_cost_ms: int = 0

## 分帧烘烤中途是否被 [CancellationToken] 或宿主退树安全中断。
var was_cancelled: bool = false

## 是否因 Headless 无头模式或 Dummy 空渲染器环境而自动短路跳过。
var was_headless_skipped: bool = false

#endregion


#region 公开方法

## 生成单行可读诊断摘要文本，供审计日志直接输出。
func get_summary_text() -> String:
	if was_headless_skipped:
		return "ShaderWarmup skipped (headless/dummy renderer)."
	if was_cancelled:
		return "ShaderWarmup cancelled (baked=%d, skipped=%d, frames=%d, cost=%dms)." % [
			newly_baked, skipped_cached, frames_used, total_cost_ms
		]
	return "ShaderWarmup completed: inputs=%d, extracted=%d, baked=%d, skipped=%d, frames=%d, cost=%dms." % [
		total_inputs, extracted_count, newly_baked, skipped_cached, frames_used, total_cost_ms
	]

#endregion
