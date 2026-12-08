@tool
class_name AddressableRefInspector
extends EditorInspectorPlugin

## Addressables 右侧原生 Inspector 扩展插件，接管分组与资源属性面板及 AddressableRef 下拉选框。
##
## 定位：将 Addressables 选中的分组、条目与直接打开的 AddressableGroup 资源渲染在右侧原生 Inspector Dock 中。
## 核心流程：_can_handle 识别代理、分组资源与弱引用 -> _parse_begin 注入原生属性面板 -> 拦截隐藏底层原始字段。
## 依赖边界：归属 addons/addressables/editor，仅在编辑器右侧 Inspector 中激活。

#region Signals
## 直接在文件系统中选中编辑 AddressableGroup 资源并保存后发射，通知主工作区同步刷新。
signal external_group_mutated
#endregion


#region Inner Property Editor
## AddressableRef 逻辑寻址键下拉选择器控件。
class _KeyPropertyEditor extends EditorProperty:
	var _selector: OptionButton = OptionButton.new()
	var _keys: PackedStringArray = PackedStringArray()
	var _updating: bool = false

	func _init() -> void:
		_selector.clip_text = true
		_selector.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		add_child(_selector)
		add_focusable(_selector)
		_rebuild_items()
		_selector.item_selected.connect(_on_item_selected)

	func _rebuild_items() -> void:
		_selector.clear()
		_keys.clear()
		_selector.add_item(AddressableEditorI18n.t(&"opt.unbound"))
		_keys.append("")
		var cat: AddressableCatalog = AddressableCatalog.new()
		cat.load_from_file(AddressableEnums.RUNTIME_CATALOG_PATH)
		for k: String in cat.get_all_keys():
			_selector.add_item(k)
			_keys.append(k)

	func _update_property() -> void:
		var obj: AddressableRef = get_edited_object() as AddressableRef
		if obj == null:
			return
		_updating = true
		_rebuild_items()
		var cur: String = String(obj.address_key)
		var idx: int = _keys.find(cur)
		if idx < 0 and not cur.is_empty():
			_selector.add_item(cur)
			_keys.append(cur)
			idx = _keys.size() - 1
		_selector.selected = maxi(0, idx)
		_updating = false

	func _on_item_selected(index: int) -> void:
		if _updating or index < 0 or index >= _keys.size():
			return
		var chosen: String = _keys[index]
		var obj: AddressableRef = get_edited_object() as AddressableRef
		if obj != null:
			var cat: AddressableCatalog = AddressableCatalog.new()
			cat.load_from_file(AddressableEnums.RUNTIME_CATALOG_PATH)
			var entry: Dictionary = cat.get_entry(chosen)
			obj.fallback_uid = str(entry.get("uid", ""))
		emit_changed(get_edited_property(), StringName(chosen))
#endregion


#region Inspector Hooks
func _can_handle(object: Object) -> bool:
	return (
		object is AddressableInspectorProxy
		or object is AddressableGroup
		or object is AddressableRef
	)


func _parse_begin(object: Object) -> void:
	if object is AddressableInspectorProxy:
		var drawer: AddressableDetailDrawer = AddressableDetailDrawer.new()
		(object as AddressableInspectorProxy).bind_drawer(drawer)
		add_custom_control(drawer)
	elif object is AddressableGroup:
		var grp: AddressableGroup = object as AddressableGroup
		var drawer: AddressableDetailDrawer = AddressableDetailDrawer.new()
		var groups: Array[AddressableGroup] = AddressableCatalogCompiler.load_all_groups()
		drawer.ready.connect(func() -> void: drawer.show_group(0, grp, groups), CONNECT_ONE_SHOT)
		drawer.group_settings_edited.connect(
			func(_idx: int, ship_base: bool, allow_code: bool, restart_req: bool, def_labels: String, deps: PackedStringArray) -> void:
				grp.ship_in_base = ship_base
				grp.stage = AddressableEnums.BuildStage.BOOT if ship_base else AddressableEnums.BuildStage.ON_DEMAND
				grp.content_policy = (
					AddressableEnums.ContentPolicy.ALLOW_SCRIPTS
					if allow_code
					else AddressableEnums.ContentPolicy.ASSETS_ONLY
				)
				grp.restart_required = restart_req
				grp.default_labels = _split_csv(def_labels)
				grp.dependencies = deps
				AddressableCatalogCompiler.save_group(grp)
				AddressableCatalogCompiler.compile_all()
				external_group_mutated.emit()
		)
		add_custom_control(drawer)


func _parse_property(
	object: Object,
	_type: Variant.Type,
	name: String,
	_hint_type: PropertyHint,
	_hint_string: String,
	_usage_flags: int,
	_wide: bool
) -> bool:
	if object is AddressableInspectorProxy or object is AddressableGroup:
		return true
	if object is AddressableRef and name == "address_key":
		add_property_editor(name, _KeyPropertyEditor.new())
		return true
	return false


static func _split_csv(raw: String) -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	for part: String in raw.split(",", false):
		var clean: String = part.strip_edges()
		if not clean.is_empty() and not out.has(clean):
			out.append(clean)
	return out
#endregion
