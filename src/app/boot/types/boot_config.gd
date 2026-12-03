class_name BootConfig
extends Resource

## 应用本体冷启动配置资源。
##
## 定位：保存跨部署环境共享的冷启装配参数，与运维档位配置 AppEnvConfig 正交解耦。
## 核心流程：由 BootPipeline 在冷启初期读取，决定原生扩展校验开关、公共着色器预热清单与首屏移交路径。
## 依赖边界：归属 src/app/boot/types，仅依赖 SceneTransitionType 与 ShaderWarmupConfig。

#region Exports
@export_group("Entry Routing")
## 冷启动完成后移交的首屏场景路径，留空时停留在模板就绪态。
@export_file("*.tscn") var entry_scene_path: String = ""

## 移交首屏时采用的场景过渡方式。
@export var entry_transition: SceneTransitionType.Type = SceneTransitionType.Type.CLEAN_PLATE

@export_group("Runtime Guards")
## 是否在冷启动内核装配完成后校验原生 C++ 扩展二进制摘要。
@export var verify_native_ext: bool = false

@export_group("Warmup")
## 启动期公共常驻着色器预热配置，留空时跳过预热步骤。
@export var boot_shader_config: ShaderWarmupConfig = null
#endregion
