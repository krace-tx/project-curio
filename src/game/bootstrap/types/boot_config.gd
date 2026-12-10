class_name BootConfig
extends Resource

## 应用本体冷启动配置资源。
##
## 定位：保存跨部署环境共享的冷启装配参数与模块装配清单引用，与运维档位配置 AppEnvConfig 正交解耦。
## 核心流程：由 BootPipeline 在冷启初期读取，决定模块清单校验、原生扩展校验开关、公共着色器预热与首屏移交路径。
## 依赖边界：归属 src/game/bootstrap/types，仅依赖 BaseAppManifest、SceneTransitionType、ShaderWarmupConfig 与 Result。

#region Constants
## 启用强制清单校验但未绑定有效 app_manifest 时的熔断错误码。
const ERR_MISSING_MANIFEST: String = "Boot.MissingManifest"
#endregion

#region Exports
@export_group("Assembly Manifest")
## 顶层模块装配清单资源，由 game/composition 派生具体清单资产并在检视器中显式注入。
@export var app_manifest: BaseAppManifest = null

## 是否强制要求绑定 app_manifest，开启后漏配清单将在冷启阶段直接报错阻断空壳运行。
@export var require_manifest: bool = true

@export_group("Entry Routing")
## 冷启动完成后移交的首屏场景路径，留空时回退读取 app_manifest.entry_scene_path。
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


#region Validation & Resolution
## 校验模块装配清单配置合法性，强制要求清单但漏配时返回失败结果。
func validate_manifest() -> Result:
	if require_manifest and app_manifest == null:
		return Result.err_code(
			ERR_MISSING_MANIFEST,
			"BootConfig.app_manifest is null while require_manifest is enabled."
		)
	return Result.ok()


## 解析配置层声明的首屏路径，优先采用 BootConfig 显式路径，为空时读取 app_manifest 声明路径。
func resolve_configured_entry_path() -> String:
	var direct_path: String = entry_scene_path.strip_edges()
	if not direct_path.is_empty():
		return direct_path
	return app_manifest.resolve_entry_scene_path() if app_manifest != null else ""
#endregion
