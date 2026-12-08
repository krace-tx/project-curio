@tool
class_name AddressableEditorI18n
extends RefCounted

## 跟随 Godot 编辑器界面语言的双语词条服务。
##
## 定位：为 addons/addressables 编辑器工作区、右键菜单与属性检视器提供中英双语文案映射。
## 核心流程：优先读取用户手动切换覆盖项 -> 自动探测编辑器当前语言 -> 按键值格式化输出自然术语。
## 依赖边界：归属 addons/addressables/editor，纯无状态编辑器本地化字典工具类。

#region Constants & State
## 英文语言代码。
const LOCALE_EN: StringName = &"en"
## 简体中文语言代码。
const LOCALE_ZH_CN: StringName = &"zh_CN"
## Godot 4.7 编辑器语言配置键。
const SETTING_EDITOR_LANG_47: String = "interface/editor/localization/editor_language"
## 旧版编辑器语言配置键。
const SETTING_EDITOR_LANG_LEGACY: String = "interface/editor/editor_language"
## 插件内语言手动覆盖配置键。
const SETTING_LANG_OVERRIDE: String = "addressables/editor/language_override"

static var _session_override: StringName = &""

## 标准英文术语表。
const TABLE_EN: Dictionary = {
	&"btn.new_group": "New Group",
	&"btn.auto_group": "Auto Group",
	&"btn.analyze": "Analyze",
	&"btn.analyze_cnt": "Analyze · %d",
	&"btn.build": "Build",
	&"btn.extract_shared": "Extract Shared",
	&"btn.copy_code": "Copy",
	&"btn.locate": "Locate",
	&"btn.lang_switch": "中文",
	&"ph.filter": "Filter Addresses, Paths, Labels",
	&"col.address": "Group / Address",
	&"col.policy": "Policy",
	&"col.path": "Path",
	&"col.labels": "Labels",
	&"col.size": "Size",
	&"col.severity": "Level",
	&"col.rule": "Type",
	&"col.detail": "Details",
	&"tag.local": "Local",
	&"tag.remote": "Remote",
	&"tag.assets": "Assets",
	&"tag.scripts": "Scripts",
	&"tag.deps_fmt": "Deps: %s",
	&"fmt.file_count": "%d files · %s",
	&"fmt.summary": "%d Groups · %d Files · %s",
	&"status.build_running": "Building...",
	&"status.build_ok": "Built %d packs · %d ms",
	&"status.build_err": "Build Failed: %s",
	&"status.auto_ok": "Auto-grouped %d groups",
	&"menu.toggle_fold": "Expand / Collapse",
	&"menu.add_dir": "Add Folder",
	&"menu.add_file": "Add Files",
	&"menu.delete_group": "Delete Group",
	&"menu.copy_key": "Copy Address",
	&"menu.copy_code": "Copy Snippet",
	&"menu.locate": "Show in FileSystem",
	&"menu.remove_entry": "Remove",
	&"menu.fs_submenu": "Add to Addressables",
	&"sec.inspector": "Properties",
	&"sec.empty": "Select a group or asset",
	&"sec.group_fmt": "Group · %s",
	&"sec.folder_entry": "Folder Rule",
	&"sec.asset_entry": "Asset Entry",
	&"sec.resolved_file": "Folder File",
	&"sec.analyze": "Dependency Check",
	&"lbl.group_name": "Group Name",
	&"lbl.group_mode": "Group Mode",
	&"lbl.pack_mode": "Location",
	&"lbl.content": "Content",
	&"lbl.hot_update": "Hot Update",
	&"lbl.default_labels": "Labels",
	&"lbl.dependencies": "Dependencies",
	&"lbl.no_deps": "No remote groups available",
	&"lbl.address": "Address",
	&"lbl.extensions": "Extensions",
	&"lbl.labels": "Labels",
	&"lbl.path": "Path",
	&"lbl.uid": "UID",
	&"lbl.snippet": "Load Snippet",
	&"lbl.scan_root": "Scan Root",
	&"lbl.include_test": "Include Test",
	&"lbl.reset_groups": "Reset Old",
	&"opt.auto": "Auto",
	&"opt.local": "Local",
	&"opt.remote": "Remote",
	&"opt.assets": "Assets",
	&"opt.scripts": "Scripts",
	&"opt.mode_arch": "Architecture",
	&"opt.mode_top": "Top Folders",
	&"opt.mode_sub": "Sub Folders",
	&"opt.mode_single": "Single Group",
	&"opt.hot_reload": "Immediate",
	&"opt.restart": "On Restart",
	&"opt.unbound": "None",
	&"dlg.new_group_title": "New Group",
	&"dlg.auto_group_title": "Auto Group",
	&"dlg.build_title": "Build Result",
	&"dlg.ok": "Create",
	&"dlg.run": "Run",
	&"dlg.close": "Close",
	&"dlg.open_dir": "Open Folder",
	&"dlg.cancel": "Cancel",
	&"lbl.output_dir": "Output",
	&"col.artifact": "Artifact",
	&"sev.ok": "OK",
	&"sev.err": "Error",
	&"sev.warn": "Warning",
	&"msg.clean_rule": "Clean",
	&"msg.clean_detail": "No cross-pack dependency conflicts or duplicate assets found.",
}

## 标准简体中文术语表。
const TABLE_ZH_CN: Dictionary = {
	&"btn.new_group": "新建分组",
	&"btn.auto_group": "自动分包",
	&"btn.analyze": "检查依赖",
	&"btn.analyze_cnt": "检查依赖 · %d",
	&"btn.build": "构建分包",
	&"btn.extract_shared": "提取共享",
	&"btn.copy_code": "复制代码",
	&"btn.locate": "定位文件",
	&"btn.lang_switch": "EN",
	&"ph.filter": "过滤地址、路径、标签",
	&"col.address": "分组 / 地址",
	&"col.policy": "策略",
	&"col.path": "路径",
	&"col.labels": "标签",
	&"col.size": "大小",
	&"col.severity": "级别",
	&"col.rule": "类型",
	&"col.detail": "说明",
	&"tag.local": "本地",
	&"tag.remote": "远端",
	&"tag.assets": "资源",
	&"tag.scripts": "脚本",
	&"tag.deps_fmt": "依赖: %s",
	&"fmt.file_count": "%d 文件 · %s",
	&"fmt.summary": "%d 个分组 · %d 个文件 · %s",
	&"status.build_running": "构建中...",
	&"status.build_ok": "已构建 %d 包 · %d ms",
	&"status.build_err": "构建失败: %s",
	&"status.auto_ok": "已生成 %d 个分组",
	&"menu.toggle_fold": "展开 / 折叠",
	&"menu.add_dir": "添加目录",
	&"menu.add_file": "添加文件",
	&"menu.delete_group": "删除分组",
	&"menu.copy_key": "复制地址",
	&"menu.copy_code": "复制代码",
	&"menu.locate": "定位文件",
	&"menu.remove_entry": "移除条目",
	&"menu.fs_submenu": "加入分组",
	&"sec.inspector": "属性",
	&"sec.empty": "选择分组或资源",
	&"sec.group_fmt": "分组 · %s",
	&"sec.folder_entry": "目录条目",
	&"sec.asset_entry": "资源条目",
	&"sec.resolved_file": "目录子文件",
	&"sec.analyze": "依赖检查",
	&"lbl.group_name": "分组名称",
	&"lbl.group_mode": "分组模式",
	&"lbl.pack_mode": "分发位置",
	&"lbl.content": "内容类型",
	&"lbl.hot_update": "更新生效",
	&"lbl.default_labels": "默认标签",
	&"lbl.dependencies": "依赖分组",
	&"lbl.no_deps": "暂无其他远端分组",
	&"lbl.address": "寻址地址",
	&"lbl.extensions": "过滤后缀",
	&"lbl.labels": "标签",
	&"lbl.path": "文件路径",
	&"lbl.uid": "UID",
	&"lbl.snippet": "加载代码",
	&"lbl.scan_root": "扫描目录",
	&"lbl.include_test": "包含测试",
	&"lbl.reset_groups": "清理旧组",
	&"opt.auto": "自动",
	&"opt.local": "本地",
	&"opt.remote": "远端",
	&"opt.assets": "资源",
	&"opt.scripts": "脚本",
	&"opt.mode_arch": "架构规则",
	&"opt.mode_top": "一级目录",
	&"opt.mode_sub": "二级目录",
	&"opt.mode_single": "单组合并",
	&"opt.hot_reload": "直接生效",
	&"opt.restart": "重启生效",
	&"opt.unbound": "未绑定",
	&"dlg.new_group_title": "新建分组",
	&"dlg.auto_group_title": "自动分包",
	&"dlg.build_title": "构建结果",
	&"dlg.ok": "创建",
	&"dlg.run": "执行",
	&"dlg.close": "关闭",
	&"dlg.open_dir": "打开目录",
	&"dlg.cancel": "取消",
	&"lbl.output_dir": "输出目录",
	&"col.artifact": "产物",
	&"sev.ok": "正常",
	&"sev.err": "错误",
	&"sev.warn": "警告",
	&"msg.clean_rule": "无冲突",
	&"msg.clean_detail": "未发现跨包硬引用或重复依赖",
}
#endregion


#region Public API
## 探测并返回当前生效的编辑器语言代码。
static func detect_locale() -> StringName:
	if _session_override != &"":
		return _normalize(String(_session_override))
	if Engine.is_editor_hint() and EditorInterface.get_editor_settings() != null:
		var es: EditorSettings = EditorInterface.get_editor_settings()
		if es.has_setting(SETTING_LANG_OVERRIDE):
			var saved: String = str(es.get_setting(SETTING_LANG_OVERRIDE)).strip_edges()
			if not saved.is_empty():
				return _normalize(saved)
	var raw: String = ""
	if Engine.is_editor_hint():
		if EditorInterface.has_method("get_editor_language"):
			raw = str(EditorInterface.call("get_editor_language"))
		if raw.is_empty() and EditorInterface.get_editor_settings() != null:
			var es: EditorSettings = EditorInterface.get_editor_settings()
			if es.has_setting(SETTING_EDITOR_LANG_47):
				raw = str(es.get_setting(SETTING_EDITOR_LANG_47))
			elif es.has_setting(SETTING_EDITOR_LANG_LEGACY):
				raw = str(es.get_setting(SETTING_EDITOR_LANG_LEGACY))
	if raw.is_empty():
		raw = TranslationServer.get_tool_locale()
	if raw.is_empty():
		raw = OS.get_locale()
	return _normalize(raw)


## 在中英双语之间一键切换并持久化至编辑器设置。
static func toggle_locale() -> StringName:
	var next_loc: StringName = LOCALE_ZH_CN if detect_locale() == LOCALE_EN else LOCALE_EN
	_session_override = next_loc
	if Engine.is_editor_hint() and EditorInterface.get_editor_settings() != null:
		EditorInterface.get_editor_settings().set_setting(SETTING_LANG_OVERRIDE, String(next_loc))
	return next_loc


## 按当前生效语言读取词条并执行可选占位参数替换。
static func t(key: StringName, args: Array = []) -> String:
	var table: Dictionary = TABLE_ZH_CN if detect_locale() == LOCALE_ZH_CN else TABLE_EN
	var tmpl: String = str(table.get(key, TABLE_EN.get(key, String(key))))
	return tmpl if args.is_empty() else (tmpl % args)
#endregion


#region Private Helpers
static func _normalize(raw: String) -> StringName:
	var low: String = raw.strip_edges().to_lower().replace("-", "_")
	if low.begins_with("zh"):
		return LOCALE_ZH_CN
	return LOCALE_EN
#endregion
