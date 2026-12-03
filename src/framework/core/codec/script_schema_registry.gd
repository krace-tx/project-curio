class_name ScriptSchemaRegistry
extends RefCounted

## 参数与资源序列化共享的脚本类注册表、属性描述符与容器类型模具解析器。[br]
##
## [b]模块定位与核心流程：[/b][br]
## 1. 为 [BaseParams] 与 [ResourceCodec] 统一维护全局类名到脚本路径的双向映射及基类安全校验缓存；[br]
## 2. 统一构建公开属性描述符与定型 [Array]、[Dictionary] 解码模具，消除多处反射解析重复逻辑；[br]
## 3. [b]依赖边界与内存安全[/b]：归属框架参数基建层，仅依赖引擎反射与 [ResourceLoader]，缓存仅存路径字符串而不强持有 [Script] 实例，杜绝退出阶段资源残留。


#region Constants & Static Caches

## 无静态类型约束槽位的共享只读空模具，避免反序列化循环重复分配字典。
const UNTYPED_MOLD: Dictionary = {"type": TYPE_NIL, "class_name": &"", "script": null}

## 全局类名到脚本资源路径的正向映射缓存，生命周期与进程一致，支持通过 clear_caches 清空。
static var _class_path_cache: Dictionary = {}
## 脚本资源路径到全局类名的反向映射缓存，用于最小信息熵多态标签推导。
static var _path_class_cache: Dictionary = {}
## 已通过基类继承链校验的合法脚本路径缓存，键由基类名与目标标识符拼接而成。
static var _verified_path_cache: Dictionary = {}
## 标记全局类映射表是否已完成首次惰性扫描。
static var _class_registry_ready: bool = false

#endregion


#region Public Resolution API

## 清空全局类映射与安全校验路径缓存，供热重载与单元测试隔离重置使用。
static func clear_caches() -> void:
	_class_path_cache.clear()
	_path_class_cache.clear()
	_verified_path_cache.clear()
	_class_registry_ready = false


## 将全局类名或受控脚本路径解析为通过基类安全校验的 [Script]，校验失败返回 null。
static func resolve_script(identifier: StringName, required_base_class: StringName) -> Script:
	if identifier.is_empty():
		return null
	var key: String = String(identifier)
	var cache_key: String = "%s|%s" % [String(required_base_class), key]
	if _verified_path_cache.has(cache_key):
		return ResourceLoader.load(_verified_path_cache[cache_key]) as Script

	_ensure_class_registry()
	var path: String = _resolve_candidate_path(identifier, key)
	if path.is_empty() or not ResourceLoader.exists(path):
		return null

	var loaded: Resource = ResourceLoader.load(path)
	if loaded is Script and is_safe_script(loaded as Script, required_base_class):
		_verified_path_cache[cache_key] = path
		return loaded as Script
	return null


## 优先返回容器内省持有的 [Script] 引用，为空时按类名与基类约束回退解析。
static func resolve_typed_script(typed_script: Script, typed_class: StringName, required_base_class: StringName) -> Script:
	if typed_script != null:
		return typed_script
	return resolve_script(typed_class, required_base_class)


## 静态校验目标脚本是否可实例化且继承自指定引擎基类，返回布尔校验结果。
static func is_safe_script(script: Script, required_base_class: StringName) -> bool:
	if script == null or not script.can_instantiate():
		return false
	var base_type: StringName = script.get_instance_base_type()
	return base_type == required_base_class or ClassDB.is_parent_class(base_type, required_base_class)


## 提取脚本对应的多态类型标签，优先返回全局类名，无全局类名时回退至脚本资源路径。
static func get_type_tag_for_script(script: Script) -> StringName:
	if script == null:
		return &""
	var global_name: StringName = script.get_global_name()
	if not global_name.is_empty():
		return global_name
	_ensure_class_registry()
	var path: String = script.resource_path
	if _path_class_cache.has(path):
		return _path_class_cache[path]
	return StringName(path)


## 判断输入字典中的多态类型标签是否与当前字段已有对象实例的脚本类型冲突。
static func has_conflicting_type_tag(dict: Dictionary, existing: Object, type_key: String) -> bool:
	if not dict.has(type_key):
		return false
	return is_tag_conflicting(StringName(str(dict[type_key])), existing)


## 判断给定的多态类型标签是否与已有对象实例的实际脚本类型冲突。
static func is_tag_conflicting(tag: StringName, existing: Object) -> bool:
	if tag.is_empty():
		return false
	var existing_script: Script = existing.get_script() as Script
	if existing_script == null:
		return true
	return tag != get_type_tag_for_script(existing_script) and String(tag) != existing_script.resource_path

#endregion


#region Property & Container Mold Builders

## 从单条引擎属性元数据提取字段名、基础类型、对象类名与定型数组元素描述符字典；[param prefer_hint] 为真时优先采用 hint_string 以适配导出 Resource 子类。
static func build_field_meta(name_str: String, prop: Dictionary, prefer_hint: bool = false) -> Dictionary:
	var prop_type: int = prop.get("type", TYPE_NIL)
	var prop_class: StringName = &""
	var elem_type: int = TYPE_NIL
	var elem_class: StringName = &""
	if prop_type == TYPE_OBJECT:
		var cls_str: String = str(prop.get("class_name", ""))
		var hint_str: String = str(prop.get("hint_string", ""))
		var primary: String = hint_str if prefer_hint else cls_str
		var secondary: String = cls_str if prefer_hint else hint_str
		prop_class = StringName(primary if not primary.is_empty() else secondary)
	elif prop_type == TYPE_ARRAY:
		var arr_hint: Dictionary = parse_array_element_hint(prop)
		elem_type = int(arr_hint["elem_type"])
		elem_class = arr_hint["elem_class"] as StringName
	return {"name": name_str, "type": prop_type, "class_name": prop_class, "elem_type": elem_type, "elem_class": elem_class}


## 从属性元数据提示字符串中解析强类型数组的元素基础类型与对象类名。
static func parse_array_element_hint(prop: Dictionary) -> Dictionary:
	var elem_type: int = TYPE_NIL
	var elem_class: StringName = &""
	var hint: int = prop.get("hint", PROPERTY_HINT_NONE)
	if hint == PROPERTY_HINT_ARRAY_TYPE or hint == PROPERTY_HINT_TYPE_STRING:
		var hint_str: String = str(prop.get("hint_string", ""))
		var colon_idx: int = hint_str.find(":")
		if colon_idx != -1:
			var prefix: String = hint_str.substr(0, colon_idx)
			var slash_idx: int = prefix.find("/")
			elem_type = int(prefix.substr(0, slash_idx if slash_idx != -1 else prefix.length()))
			if elem_type == TYPE_OBJECT:
				elem_class = StringName(hint_str.substr(colon_idx + 1))
	return {"elem_type": elem_type, "elem_class": elem_class}


## 从现有定型数组模板或字段属性元数据构建数组元素的解码类型模具字典。
static func build_array_elem_mold(tpl_arr: Array, is_typed_cur: bool, mold: Dictionary, required_base_class: StringName) -> Dictionary:
	if is_typed_cur:
		var elem_script: Script = tpl_arr.get_typed_script()
		var elem_cls: StringName = get_type_tag_for_script(elem_script) if elem_script != null else tpl_arr.get_typed_class_name()
		var cur_type: int = tpl_arr.get_typed_builtin()
		var cur_resolved: Script = resolve_typed_script(elem_script, elem_cls, required_base_class) if cur_type == TYPE_OBJECT else null
		return {"type": cur_type, "class_name": elem_cls, "script": cur_resolved}
	var elem_type: int = mold.get("elem_type", TYPE_NIL)
	var elem_class: StringName = mold.get("elem_class", &"")
	var resolved: Script = resolve_script(elem_class, required_base_class) if elem_type == TYPE_OBJECT else null
	return {"type": elem_type, "class_name": elem_class, "script": resolved}


## 在缺少现成定型数组实例时按元素类型模具构造强类型数组并填充已解码元素。
static func construct_typed_array(items: Array, elem_mold: Dictionary, default_base_class: StringName) -> Array:
	var elem_type: int = elem_mold.get("type", TYPE_NIL)
	if elem_type == TYPE_NIL:
		return items
	var base_cls: StringName = &""
	var script_arg: Script = null
	if elem_type == TYPE_OBJECT:
		script_arg = elem_mold.get("script") as Script
		var elem_cls: StringName = elem_mold.get("class_name", &"")
		base_cls = script_arg.get_instance_base_type() if script_arg != null else (default_base_class if elem_cls.is_empty() else elem_cls)
	var constructed: Array = Array([], elem_type, base_cls, script_arg)
	constructed.assign(items)
	return constructed


## 提取定型字典键侧或值侧的元素类型解码模具字典。
static func build_dict_side_mold(builtin_type: int, typed_script: Script, typed_class: StringName, required_base_class: StringName) -> Dictionary:
	var cls: StringName = get_type_tag_for_script(typed_script) if typed_script != null else typed_class
	var resolved: Script = resolve_typed_script(typed_script, cls, required_base_class) if builtin_type == TYPE_OBJECT else null
	return {"type": builtin_type, "class_name": cls, "script": resolved}

#endregion


#region Internal Registry Helpers

## 惰性扫描项目全局类列表并填充正反向路径映射表。
static func _ensure_class_registry() -> void:
	if _class_registry_ready:
		return
	_class_registry_ready = true
	for entry: Dictionary in ProjectSettings.get_global_class_list():
		var cls_name: StringName = StringName(entry.get("class", ""))
		var path: String = String(entry.get("path", ""))
		if not cls_name.is_empty() and not path.is_empty():
			_class_path_cache[cls_name] = path
			_path_class_cache[path] = cls_name


## 将全局类名或合规项目内脚本路径解析为候选资源路径字符串。
static func _resolve_candidate_path(identifier: StringName, key: String) -> String:
	if _class_path_cache.has(identifier):
		return _class_path_cache[identifier]
	if key.begins_with("res://") and not key.contains("..") and key.ends_with(".gd"):
		return key
	return ""

#endregion
