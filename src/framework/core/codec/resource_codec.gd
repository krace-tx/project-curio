class_name ResourceCodec
extends RefCounted

## 自定义 [Resource] 与 [Dictionary] 的递归编解码与内存深拷贝工具类。[br]
##
## [b]模块定位与核心流程：[/b][br]
## 1. [b]预编译属性模具缓存[/b]：每个 [Script] 或原生类全生命周期仅反射解析 1 次属性列表，后续 [method encode]、[method decode] 与 [method clone] 均按 O(1) 哈希查表执行；[br]
## 2. [b]容器类型模具推导[/b]：复用 [ScriptSchemaRegistry] 与 [VariantCodec] 向下传递强类型容器与标量几何解码模具，自动还原嵌套资源、定型数组、定型字典与基础值；[br]
## 3. [b]最小信息熵多态染色[/b]：运行期脚本与声明类型一致时输出纯净字典，仅在多态子类或弱类型容器槽位写入 [constant TYPE_KEY]；[br]
## 4. [b]依赖边界与内存防线[/b]：归属框架参数基建层，内置祖先实例栈环路拦截与 [constant MAX_DEPTH] 递归熔断，静态缓存仅存基础元数据而不强持有对象实例。


#region Constants & Static Caches

## 多态子类或弱类型容器内记录全局类名或受控路径的保留字典键。
const TYPE_KEY: String = "_type"
## 兼容旧版存档格式的脚本路径保留字典键。
const LEGACY_SCRIPT_PATH_KEY: String = "_script_path"
## 递归编解码与深拷贝允许的最大嵌套深度上限。
const MAX_DEPTH: int = 32
## 序列化时固定跳过的 Resource 内置元属性与多态保留键集合。
const _BUILTIN_SKIP_NAMES: Dictionary = {
	"resource_local_to_scene": true, "resource_name": true, "resource_path": true,
	"script": true, TYPE_KEY: true, LEGACY_SCRIPT_PATH_KEY: true,
}

## 预编译属性 Schema 缓存，键为脚本实例整数 ID 或原生类名，值为公开字段列表与索引字典。
static var _schema_cache: Dictionary = {}

#endregion


#region Public API

## 将 [param resource] 递归编码为 JSON 友好 [Dictionary]；[param extra_skip_names] 指定本次额外跳过的字段，[param force_root_type] 为真时在顶层强制写入类型标签。
static func encode(resource: Resource, extra_skip_names: Array[String] = [], force_root_type: bool = false) -> Dictionary:
	if resource == null:
		return {}
	var expected_script: Script = null if force_root_type else (resource.get_script() as Script)
	var ancestors: Array[int] = []
	return _encode_resource(resource, expected_script, extra_skip_names, ancestors, 0)


## 将 [param encoded] 字典递归还原为强类型 [Resource] 实例；[param target_type] 可传入目标脚本、类名或留空由内嵌类型标签推导。
static func decode(encoded: Dictionary, target_type: Variant = null) -> Resource:
	var target_script: Script = target_type as Script if target_type is Script else null
	var target_class: StringName = StringName(target_type) if (target_type is String or target_type is StringName) else &""
	var has_data: bool = encoded != null and not encoded.is_empty()
	var resource: Resource = _instantiate_target(target_script, target_class, encoded if has_data else {})
	resource = resource if resource != null else Resource.new()
	if has_data:
		_decode_into_resource(resource, encoded, 0)
	return resource


## 将 [param encoded] 字典递归填充到已存在的 [param target] 实例中，返回是否执行了填充。
static func decode_into(target: Resource, encoded: Dictionary) -> bool:
	if target == null or encoded == null or encoded.is_empty():
		return false
	_decode_into_resource(target, encoded, 0)
	return true


## 基于预编译 Schema 在内存中直接递归深拷贝 [Resource] 对象树，完整保留子类类型与容器强类型约束。
static func clone(resource: Resource) -> Resource:
	if resource == null:
		return null
	var ancestors: Array[int] = []
	return _clone_resource(resource, ancestors, 0)


## 清空内部属性 Schema 缓存与共享脚本注册表缓存，供热重载与单元测试隔离重置使用。
static func clear_caches() -> void:
	_schema_cache.clear()
	ScriptSchemaRegistry.clear_caches()

#endregion


#region Core Operator 1: Encode

## 将单个资源实例按预编译字段列表编码为字典，按需写入多态类型标签并拦截循环引用。
static func _encode_resource(resource: Resource, expected_script: Script, extra_skip_names: Array[String], ancestors: Array[int], depth: int) -> Dictionary:
	if resource == null or depth > MAX_DEPTH:
		return {}
	var inst_id: int = resource.get_instance_id()
	if inst_id in ancestors:
		push_warning("ResourceCodec.encode: Circular reference detected on id=%d, breaking cycle." % inst_id)
		return {}

	ancestors.push_back(inst_id)
	var encoded: Dictionary = {}
	var actual_script: Script = resource.get_script() as Script
	if actual_script != null and actual_script != expected_script:
		var type_tag: StringName = ScriptSchemaRegistry.get_type_tag_for_script(actual_script)
		if not type_tag.is_empty():
			encoded[TYPE_KEY] = String(type_tag)

	for field: Dictionary in _get_schema(resource)["fields"]:
		var prop_name: String = field["name"]
		if prop_name in extra_skip_names:
			continue
		var field_script: Script = ScriptSchemaRegistry.resolve_script(field["class_name"], &"Resource")
		encoded[prop_name] = _encode_value(resource.get(prop_name), field_script, extra_skip_names, ancestors, depth + 1)

	ancestors.pop_back()
	return encoded


## 按运行期值类型分发嵌套资源、参数对象、容器与基础原语的递归编码。
static func _encode_value(value: Variant, expected_script: Script, extra_skip_names: Array[String], ancestors: Array[int], depth: int) -> Variant:
	if value == null or depth > MAX_DEPTH:
		return null
	if value is Resource:
		return _encode_resource(value as Resource, expected_script, extra_skip_names, ancestors, depth)
	if value is BaseParams:
		return (value as BaseParams).to_dict(true)
	if value is Array:
		return _encode_array(value as Array, extra_skip_names, ancestors, depth)
	if value is Dictionary:
		return _encode_dict(value as Dictionary, extra_skip_names, ancestors, depth)
	return VariantCodec.encode_primitive(value)


## 递归编码数组元素并透传定型数组脚本，抑制同构元素上的冗余类型标签。
static func _encode_array(arr: Array, extra_skip_names: Array[String], ancestors: Array[int], depth: int) -> Array:
	var elem_script: Script = ScriptSchemaRegistry.resolve_typed_script(arr.get_typed_script(), arr.get_typed_class_name(), &"Resource")
	var out_arr: Array = []
	out_arr.resize(arr.size())
	for i: int in arr.size():
		out_arr[i] = _encode_value(arr[i], elem_script, extra_skip_names, ancestors, depth + 1)
	return out_arr


## 递归编码字典键值对并透传定型字典脚本，保持输出字典最小信息熵。
static func _encode_dict(dict: Dictionary, extra_skip_names: Array[String], ancestors: Array[int], depth: int) -> Dictionary:
	var k_script: Script = ScriptSchemaRegistry.resolve_typed_script(dict.get_typed_key_script(), dict.get_typed_key_class_name(), &"Resource")
	var v_script: Script = ScriptSchemaRegistry.resolve_typed_script(dict.get_typed_value_script(), dict.get_typed_value_class_name(), &"Resource")
	var out_dict: Dictionary = {}
	for k: Variant in dict:
		out_dict[_encode_value(k, k_script, extra_skip_names, ancestors, depth + 1)] = _encode_value(dict[k], v_script, extra_skip_names, ancestors, depth + 1)
	return out_dict

#endregion


#region Core Operator 2: Decode

## 遍历编码字典并将匹配预编译模具的公开字段递归解码写回目标资源实例。
static func _decode_into_resource(resource: Resource, encoded: Dictionary, depth: int) -> void:
	if resource == null or encoded.is_empty() or depth > MAX_DEPTH:
		return
	var field_map: Dictionary = _get_schema(resource)["map"]
	for raw_key: Variant in encoded:
		var prop_name: String = str(raw_key)
		if prop_name == TYPE_KEY or prop_name == LEGACY_SCRIPT_PATH_KEY or not field_map.has(prop_name):
			continue
		resource.set(prop_name, _decode_value(encoded[raw_key], resource.get(prop_name), field_map[prop_name], depth + 1))


## 按目标类型模具分发资源对象、数组、字典与基础原语的递归解码。
static func _decode_value(raw: Variant, current_template: Variant, mold: Dictionary, depth: int) -> Variant:
	if raw == null or depth > MAX_DEPTH:
		return null
	var expected_type: int = mold.get("type", TYPE_NIL)
	if expected_type == TYPE_OBJECT or (raw is Dictionary and not _extract_type_tag(raw as Dictionary).is_empty()):
		return _decode_object(raw, current_template, mold, depth)
	var effective_type: int = expected_type if expected_type != TYPE_NIL else typeof(raw)
	if effective_type == TYPE_ARRAY:
		return _decode_array(raw, current_template, mold, depth)
	if effective_type == TYPE_DICTIONARY:
		return _decode_dict(raw, current_template, depth)
	return VariantCodec.decode_primitive(raw, expected_type)


## 解码嵌套资源对象，优先就地填充未发生多态类型冲突的现有默认子资源实例。
static func _decode_object(raw: Variant, current_template: Variant, mold: Dictionary, depth: int) -> Variant:
	if raw is Resource:
		return raw
	if not (raw is Dictionary):
		return current_template
	var raw_dict: Dictionary = raw as Dictionary
	if current_template is Resource and not ScriptSchemaRegistry.is_tag_conflicting(_extract_type_tag(raw_dict), current_template as Object):
		_decode_into_resource(current_template as Resource, raw_dict, depth)
		return current_template
	var expected_script: Script = mold.get("script") as Script
	if expected_script == null and current_template is Object:
		expected_script = (current_template as Object).get_script() as Script
	var sub_res: Resource = _instantiate_target(expected_script, mold.get("class_name", &""), raw_dict)
	sub_res = sub_res if sub_res != null else Resource.new()
	_decode_into_resource(sub_res, raw_dict, depth)
	return sub_res


## 递归解码数组元素并按现有定型数组模板或元素模具还原强类型数组。
static func _decode_array(raw: Variant, current_template: Variant, mold: Dictionary, depth: int) -> Variant:
	if not (raw is Array):
		return current_template if current_template is Array else []
	var raw_arr: Array = raw as Array
	var is_typed_cur: bool = current_template is Array and (current_template as Array).is_typed()
	var elem_mold: Dictionary = ScriptSchemaRegistry.build_array_elem_mold(current_template as Array if is_typed_cur else [], is_typed_cur, mold, &"Resource")

	var decoded_items: Array = []
	decoded_items.resize(raw_arr.size())
	for i: int in raw_arr.size():
		decoded_items[i] = _decode_value(raw_arr[i], null, elem_mold, depth + 1)

	if is_typed_cur:
		var typed_out: Array = (current_template as Array).duplicate()
		typed_out.clear()
		typed_out.assign(decoded_items)
		return typed_out
	return ScriptSchemaRegistry.construct_typed_array(decoded_items, elem_mold, &"Resource")


## 递归解码字典键值条目并还原目标属性的定型字典类型约束。
static func _decode_dict(raw: Variant, current_template: Variant, depth: int) -> Variant:
	if not (raw is Dictionary):
		return current_template if current_template is Dictionary else {}
	var raw_dict: Dictionary = raw as Dictionary
	var is_typed_cur: bool = current_template is Dictionary and (current_template as Dictionary).is_typed()
	var k_mold: Dictionary = ScriptSchemaRegistry.UNTYPED_MOLD
	var v_mold: Dictionary = ScriptSchemaRegistry.UNTYPED_MOLD
	if is_typed_cur:
		var tpl: Dictionary = current_template as Dictionary
		k_mold = ScriptSchemaRegistry.build_dict_side_mold(tpl.get_typed_key_builtin(), tpl.get_typed_key_script(), tpl.get_typed_key_class_name(), &"Resource")
		v_mold = ScriptSchemaRegistry.build_dict_side_mold(tpl.get_typed_value_builtin(), tpl.get_typed_value_script(), tpl.get_typed_value_class_name(), &"Resource")

	var decoded_dict: Dictionary = {}
	for rk: Variant in raw_dict:
		decoded_dict[_decode_value(rk, null, k_mold, depth + 1)] = _decode_value(raw_dict[rk], null, v_mold, depth + 1)

	if not is_typed_cur:
		return decoded_dict
	var typed_dict: Dictionary = (current_template as Dictionary).duplicate()
	typed_dict.clear()
	typed_dict.assign(decoded_dict)
	return typed_dict

#endregion


#region Core Operator 3: Direct Memory Clone

## 在内存中递归深拷贝单个资源实例并拦截循环引用。
static func _clone_resource(src: Resource, ancestors: Array[int], depth: int) -> Resource:
	if src == null or depth > MAX_DEPTH:
		return null
	var inst_id: int = src.get_instance_id()
	if inst_id in ancestors:
		push_warning("ResourceCodec.clone: Circular reference detected on id=%d, breaking cycle." % inst_id)
		return null

	ancestors.push_back(inst_id)
	var dst: Resource = _instantiate_clone_shell(src)
	for field: Dictionary in _get_schema(src)["fields"]:
		dst.set(field["name"], _clone_value(src.get(field["name"]), ancestors, depth + 1))
	ancestors.pop_back()
	return dst


## 为源资源分配同类型空壳实例，优先使用绑定脚本构造并回退至引擎原生类。
static func _instantiate_clone_shell(src: Resource) -> Resource:
	var script: Script = src.get_script() as Script
	var by_script: Resource = script.new() as Resource if (script != null and script.can_instantiate()) else null
	if by_script != null:
		return by_script
	var by_class: Resource = _instantiate_by_identifier(StringName(src.get_class()))
	return by_class if by_class != null else Resource.new()


## 按值类型分发嵌套资源、参数实体与可变容器的递归深拷贝。
static func _clone_value(val: Variant, ancestors: Array[int], depth: int) -> Variant:
	if val == null or depth > MAX_DEPTH:
		return null
	if val is Resource:
		return _clone_resource(val as Resource, ancestors, depth)
	if val is BaseParams:
		return (val as BaseParams).clone()
	return _clone_container(val, ancestors, depth)


## 深拷贝数组、字典及紧缩数组缓冲区，避免跨实例共享底层数据块。
static func _clone_container(val: Variant, ancestors: Array[int], depth: int) -> Variant:
	if val is Array:
		var dst_arr: Array = (val as Array).duplicate()
		for i: int in dst_arr.size():
			dst_arr[i] = _clone_value(dst_arr[i], ancestors, depth + 1)
		return dst_arr
	if val is Dictionary:
		var src_dict: Dictionary = val as Dictionary
		var dst_dict: Dictionary = src_dict.duplicate()
		dst_dict.clear()
		for k: Variant in src_dict:
			dst_dict[_clone_value(k, ancestors, depth + 1)] = _clone_value(src_dict[k], ancestors, depth + 1)
		return dst_dict
	return val.duplicate() if typeof(val) >= TYPE_PACKED_BYTE_ARRAY else val

#endregion


#region Schema Cache & Safe Instantiation

## 获取或构建指定资源的预编译属性 Schema，全生命周期仅反射解析一次。
static func _get_schema(resource: Resource) -> Dictionary:
	var script: Script = resource.get_script() as Script
	var cache_key: Variant = script.get_instance_id() if script != null else resource.get_class()
	if _schema_cache.has(cache_key):
		return _schema_cache[cache_key]

	var fields: Array[Dictionary] = []
	var field_map: Dictionary = {}
	for prop: Dictionary in resource.get_property_list():
		var name_str: String = prop.get("name", "")
		if name_str.is_empty() or name_str.begins_with("_") or _BUILTIN_SKIP_NAMES.has(name_str):
			continue
		if (int(prop.get("usage", 0)) & (PROPERTY_USAGE_STORAGE | PROPERTY_USAGE_SCRIPT_VARIABLE)) == 0:
			continue
		var meta: Dictionary = ScriptSchemaRegistry.build_field_meta(name_str, prop, true)
		fields.append(meta)
		field_map[name_str] = meta

	var schema: Dictionary = {"fields": fields, "map": field_map}
	_schema_cache[cache_key] = schema
	return schema


## 按内嵌多态标签、显式目标脚本与目标类名优先级安全实例化目标资源。
static func _instantiate_target(target_script: Script, target_class: StringName, encoded: Dictionary) -> Resource:
	var by_tag: Resource = _instantiate_by_identifier(_extract_type_tag(encoded))
	if by_tag != null:
		return by_tag
	if target_script != null and ScriptSchemaRegistry.is_safe_script(target_script, &"Resource"):
		return target_script.new() as Resource
	return _instantiate_by_identifier(target_class)


## 按全局类名、受控脚本路径或引擎原生 Resource 子类名安全构造资源实例。
static func _instantiate_by_identifier(identifier: StringName) -> Resource:
	if identifier.is_empty():
		return null
	var resolved_script: Script = ScriptSchemaRegistry.resolve_script(identifier, &"Resource")
	if resolved_script != null:
		return resolved_script.new() as Resource
	var is_res_cls: bool = identifier == &"Resource" or ClassDB.is_parent_class(identifier, &"Resource")
	return ClassDB.instantiate(identifier) as Resource if (ClassDB.class_exists(identifier) and ClassDB.can_instantiate(identifier) and is_res_cls) else null


## 提取字典中当前或旧版多态类型标记键对应的标识符。
static func _extract_type_tag(dict: Dictionary) -> StringName:
	if dict.has(TYPE_KEY):
		return StringName(str(dict[TYPE_KEY]))
	return StringName(str(dict[LEGACY_SCRIPT_PATH_KEY])) if dict.has(LEGACY_SCRIPT_PATH_KEY) else &""

#endregion
