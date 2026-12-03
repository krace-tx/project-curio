@tool
class_name SteamVdfRenderer
extends RefCounted

## 零拷贝动态渲染 AppBuild 与 DepotBuild VDF 配置文件

const TEMPLATES_REL_DIR: String = "addons/steam_publisher/steampipe/templates"
const GENERATED_REL_DIR: String = "addons/steam_publisher/steampipe/generated"
const OUTPUT_REL_DIR: String = "build/steam_output"


static func render_vdf_pair(
	project_root: String,
	config: SteamPublishConfig,
	req: SteamPublishRequest
) -> String:
	var profile: SteamEditionProfile = config.active_profile()
	var app_id: String = str(profile.app_id)

	var tpl_dir: String = project_root.path_join(TEMPLATES_REL_DIR)
	var gen_dir: String = project_root.path_join(GENERATED_REL_DIR)
	var out_dir: String = project_root.path_join(OUTPUT_REL_DIR)
	var layout: SteamPresetInspector.ArtifactLayout = SteamPresetInspector.resolve_artifact_layout(
		project_root,
		req.platform_key,
		config,
		req.preset_name
	)
	var resolved_plat: String = layout.platform_key if not layout.platform_key.is_empty() else req.platform_key
	var depot_id: String = str(profile.get_depot_id(resolved_plat))
	var content_dir: String = layout.content_dir

	DirAccess.make_dir_recursive_absolute(gen_dir)
	DirAccess.make_dir_recursive_absolute(out_dir)

	var depot_tpl_path: String = tpl_dir.path_join("depot_build_template.vdf")
	var app_tpl_path: String = tpl_dir.path_join("app_build_template.vdf")
	if not FileAccess.file_exists(depot_tpl_path) or not FileAccess.file_exists(app_tpl_path):
		return ""

	var depot_vdf_path: String = gen_dir.path_join("depot_build_%s.vdf" % depot_id)
	var app_vdf_path: String = gen_dir.path_join("app_build_%s_%s.vdf" % [app_id, resolved_plat])

	var depot_content: String = FileAccess.get_file_as_string(depot_tpl_path).replace("{{DEPOT_ID}}", depot_id)
	if not _write_utf8_no_bom(depot_vdf_path, depot_content):
		return ""

	var branch: String = req.target_branch.strip_edges()
	if branch.is_empty():
		branch = config.default_branch.strip_edges()

	var clean_desc: String = req.build_description.strip_edges().replace("\"", "'")
	var preview_flag: String = "1" if req.preview_only else "0"

	var app_content: String = FileAccess.get_file_as_string(app_tpl_path)
	app_content = app_content.replace("{{APP_ID}}", app_id)
	app_content = app_content.replace("{{BUILD_DESC}}", clean_desc)
	app_content = app_content.replace("{{PREVIEW_FLAG}}", preview_flag)
	app_content = app_content.replace("{{TARGET_BRANCH}}", branch)
	app_content = app_content.replace("{{CONTENT_ROOT}}", _normalize_vdf_path(content_dir))
	app_content = app_content.replace("{{OUTPUT_ROOT}}", _normalize_vdf_path(out_dir))
	app_content = app_content.replace("{{DEPOT_ID}}", depot_id)
	app_content = app_content.replace("{{DEPOT_VDF_PATH}}", _normalize_vdf_path(depot_vdf_path))

	if not _write_utf8_no_bom(app_vdf_path, app_content):
		return ""
	return app_vdf_path


static func _normalize_vdf_path(raw_path: String) -> String:
	return raw_path.replace("\\", "/")


static func _write_utf8_no_bom(path: String, text: String) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_buffer(text.to_utf8_buffer())
	f.close()
	return true
