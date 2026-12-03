class_name BaseParams
extends RefCounted

## 通用参数契约与领域数据实体基类。[br]
##
## [b]模块定位与核心数据流：[/b][br]
## 1. [b]预编译属性模具缓存[/b]：每个派生类在进程生命周期内仅调用一次 [method Object.get_property_list] 构建公开字段描述符，后续 [method to_dict]、[method from_dict] 与 [method clone] 均按脚本实例 ID 执行常数时间查表，同时使 Shield 构建器自动识别并保护全部子类公开属性名免受混淆重命名；[br]
## 2. [b]全栈递归类型推导[/b]：结合属性静态类型与容器原生类型内省向下传递 [Script] 模具，自动完成嵌套 [BaseParams]、脚本化 [Resource]、定型数组与定型字典的双向转换，无脚本原生引擎资源则按内存引用原样透传；[br]
## 3. [b]最小信息熵多态标记[/b]：静态声明类型与运行期脚本一致时输出纯净字典，仅在多态子类或弱类型容器槽位按需写入 [constant TYPE_KEY]；[br]
## 4. [b]依赖边界与环路防线[/b]：归属框架参数基建层，仅依赖同域 [VariantCodec]、[ScriptSchemaRegistry] 与 [ResourceCodec]，零业务与资产耦合；内置祖先实例栈环路拦截与 [constant MAX_DEPTH] 递归熔断，静态缓存仅存基础值元数据而不持有对象强引用。


#region Constants & Static Caches

## 多态子类或弱类型容器内记录全局类名或受控脚本路径的保留字典键。
const TYPE_KEY: String = "_type"
## 递归编解码与深拷贝允许的最大嵌套深度上限，超过后立即截断返回安全空值。
const MAX_DEPTH: int = 32

## 预编译属性模具缓存表，键为脚本实例整数 ID，值为公开字段列表与字段名索引字典。
static var _schema_cache: Dictionary = {}

#endregion


#region Lifecycle & Public API

## 支持在构造时直接传入初始字典并自动完成强类型字段填充。
func _init(dict: Dictionary = {}) -> void:
	if not dict.is_empty():
		from_dict(dict)


## 从输入字典递归还原并填充当前实例公开属性，返回自身实例以支持链式调用。
func from_dict(data: Dictionary) -> BaseParams:
	if not data.is_empty():
		_decode_into_params(self, data, 0)
	return self


## 将当前实例全部公开脚本变量递归导出为字典；[param json_friendly] 为真时将向量、颜色等引擎值类型一并展开为基础 JSON 类型。
func to_dict(json_friendly: bool = false) -> Dictionary:
	var ancestors: Array[int] = []
	return _encode_params(self, get_script() as Script, json_friendly, ancestors, 0)


## 基于预编译属性模具在内存中直接递归深拷贝整棵参数对象树，返回独立的新实例。
func clone() -> BaseParams:
	var ancestors: Array[int] = []
	return _clone_params(self, ancestors, 0)


## 清空当前预编译属性模具与底层全局脚本解析缓存，供热重载与测试隔离调用。
static func clear_caches() -> void:
	_schema_cache.clear()
	ScriptSchemaRegistry.clear_caches()

#endregion


#region Core Operator 1: Serialize

## 将单个参数实例按预编译字段列表编码为字典，按需写入多态类型标签并拦截循环引用。
static func _encode_params(params: BaseParams, expected_script: Script, json_friendly: bool, ancestors: Array[int], depth: int) -> Dictionary:
	if params == null or depth > MAX_DEPTH:
		return {}
	var inst_id: int = params.get_instance_id()
	if inst_id in ancestors:
		push_warning("BaseParams.to_dict: Circular reference detected on id=%d, breaking cycle." % inst_id)
		return {}

	ancestors.push_back(inst_id)
	var result: Dictionary = {}
	var actual_script: Script = params.get_script() as Script
	if actual_script != expected_script:
		var tag: StringName = ScriptSchemaRegistry.get_type_tag_for_script(actual_script)
		if not tag.is_empty():
			result[TYPE_KEY] = String(tag)

	var fields: Array = _get_schema(params)["fields"]
	for field: Dictionary in fields:
		var prop_name: String = field["name"]
		var field_script: Script = ScriptSchemaRegistry.resolve_script(field["class_name"], &"RefCounted")
		result[prop_name] = _serialize_value(params.get(prop_name), field_script, json_friendly, ancestors, depth + 1)

	ancestors.pop_back()
	return result


## 按运行期值类型分发子实体、资源、容器与基础值类型的递归序列化。
static func _serialize_value(val: Variant, expected_script: Script, json_friendly: bool, ancestors: Array[int], depth: int) -> Variant:
	if val == null or depth > MAX_DEPTH:
		return null
	if val is BaseParams:
		return _encode_params(val as BaseParams, expected_script, json_friendly, ancestors, depth)
	if val is Resource:
		# 无脚本原生引擎资源直接透传内存引用，避免破坏纹理或音频流句柄
		return ResourceCodec.encode(val as Resource) if val.get_script() != null else val
	if val is Array:
		return _serialize_array(val as Array, json_friendly, ancestors, depth)
	if val is Dictionary:
		return _serialize_dict(val as Dictionary, json_friendly, ancestors, depth)
	return VariantCodec.encode_primitive(val) if json_friendly else val


## 递归序列化数组元素，传递定型数组元素脚本以抑制同构元素上的冗余类型标签。
static func _serialize_array(arr: Array, json_friendly: bool, ancestors: Array[int], depth: int) -> Array:
	var elem_script: Script = ScriptSchemaRegistry.resolve_typed_script(arr.get_typed_script(), arr.get_typed_class_name(), &"RefCounted")
	var out: Array = []
	out.resize(arr.size())
	for i: int in arr.size():
		out[i] = _serialize_value(arr[i], elem_script, json_friendly, ancestors, depth + 1)
	return out


## 递归序列化字典键值对，传递定型字典键值脚本以保持输出字典最小信息熵。
static func _serialize_dict(dict: Dictionary, json_friendly: bool, ancestors: Array[int], depth: int) -> Dictionary:
	var k_script: Script = ScriptSchemaRegistry.resolve_typed_script(dict.get_typed_key_script(), dict.get_typed_key_class_name(), &"RefCounted")
	var v_script: Script = ScriptSchemaRegistry.resolve_typed_script(dict.get_typed_value_script(), dict.get_typed_value_class_name(), &"RefCounted")
	var out: Dictionary = {}
	for k: Variant in dict:
		var sk: Variant = _serialize_value(k, k_script, json_friendly, ancestors, depth + 1)
		out[sk] = _serialize_value(dict[k], v_script, json_friendly, ancestors, depth + 1)
	return out

#endregion


#region Core Operator 2: Deserialize

## 遍历输入字典并将匹配预编译模具的公开字段递归解码写回目标参数实例。
static func _decode_into_params(target: BaseParams, data: Dictionary, depth: int) -> void:
	if target == null or data.is_empty() or depth > MAX_DEPTH:
		return
	var field_map: Dictionary = _get_schema(target)["map"]
	for raw_key: Variant in data:
		var prop_name: String = str(raw_key)
		if prop_name == TYPE_KEY or not field_map.has(prop_name):
			continue
		var field: Dictionary = field_map[prop_name]
		var decoded: Variant = _deserialize_value(target.get(prop_name), data[raw_key], field, depth + 1)
		target.set(prop_name, decoded)


## 按属性模具与当前默认值分发对象、数组、字典及基础标量结构体的解码。
static func _deserialize_value(current_val: Variant, incoming_val: Variant, mold: Dictionary, depth: int) -> Variant:
	if incoming_val == null or depth > MAX_DEPTH:
		return null
	var expected_type: int = mold.get("type", TYPE_NIL)
	if _is_object_target(expected_type, current_val, incoming_val):
		return _decode_object(current_val, incoming_val, mold, depth)
	if expected_type == TYPE_ARRAY or current_val is Array:
		return _decode_array(current_val, incoming_val, mold, depth)
	if expected_type == TYPE_DICTIONARY or current_val is Dictionary:
		return _decode_dict(current_val, incoming_val, depth)
	var builtin_type: int = expected_type if expected_type != TYPE_NIL else typeof(current_val)
	return VariantCodec.decode_primitive(incoming_val, builtin_type)


## 判定目标槽位是否应走嵌套对象或多态实体解码分支。
static func _is_object_target(expected_type: int, current_val: Variant, incoming_val: Variant) -> bool:
	if expected_type == TYPE_OBJECT or current_val is BaseParams or current_val is Resource:
		return true
	return incoming_val is Dictionary and (incoming_val as Dictionary).has(TYPE_KEY)


## 解码嵌套参数实体、脚本化资源或直通原生对象实例，优先复用非冲突默认子实例就地填充。
static func _decode_object(current_val: Variant, incoming_val: Variant, mold: Dictionary, depth: int) -> Variant:
	if incoming_val is BaseParams or incoming_val is Resource:
		return incoming_val
	var fallback: Variant = current_val if int(mold.get("type", TYPE_NIL)) == TYPE_OBJECT else incoming_val
	if not (incoming_val is Dictionary):
		return fallback

	var in_dict: Dictionary = incoming_val as Dictionary
	if current_val is BaseParams and not ScriptSchemaRegistry.has_conflicting_type_tag(in_dict, current_val as Object, TYPE_KEY):
		_decode_into_params(current_val as BaseParams, in_dict, depth)
		return current_val
	if current_val is Resource and current_val.get_script() != null and not ScriptSchemaRegistry.has_conflicting_type_tag(in_dict, current_val as Object, TYPE_KEY):
		ResourceCodec.decode_into(current_val as Resource, in_dict)
		return current_val

	var target_script: Script = _resolve_target_script(current_val, mold, in_dict)
	return _instantiate_decoded_object(target_script, in_dict, depth, fallback)


## 按解析得到的目标脚本安全实例化并填充 Resource 或 BaseParams 派生对象。
static func _instantiate_decoded_object(target_script: Script, in_dict: Dictionary, depth: int, fallback: Variant) -> Variant:
	if target_script == null or not target_script.can_instantiate():
		return fallback
	if ScriptSchemaRegistry.is_safe_script(target_script, &"Resource"):
		return ResourceCodec.decode(in_dict, target_script)
	if _is_params_script(target_script):
		var inst: BaseParams = target_script.new() as BaseParams
		if inst != null:
			_decode_into_params(inst, in_dict, depth)
			return inst
	return fallback


## 递归反序列化数组元素并还原目标属性的定型数组约束。
static func _decode_array(current_val: Variant, incoming_val: Variant, mold: Dictionary, depth: int) -> Variant:
	if not (incoming_val is Array):
		return current_val if current_val is Array else []
	var in_arr: Array = incoming_val as Array
	var is_typed_cur: bool = current_val is Array and (current_val as Array).is_typed()
	var elem_mold: Dictionary = ScriptSchemaRegistry.build_array_elem_mold(current_val as Array if is_typed_cur else [], is_typed_cur, mold, &"RefCounted")

	var decoded_items: Array = []
	decoded_items.resize(in_arr.size())
	for i: int in in_arr.size():
		decoded_items[i] = _deserialize_value(null, in_arr[i], elem_mold, depth + 1)

	if is_typed_cur:
		var typed_arr: Array = (current_val as Array).duplicate()
		typed_arr.clear()
		typed_arr.assign(decoded_items)
		return typed_arr
	return ScriptSchemaRegistry.construct_typed_array(decoded_items, elem_mold, &"RefCounted")


## 递归反序列化字典键值条目并还原目标属性的定型字典约束。
static func _decode_dict(current_val: Variant, incoming_val: Variant, depth: int) -> Variant:
	if not (incoming_val is Dictionary):
		return current_val if current_val is Dictionary else {}
	var in_dict: Dictionary = incoming_val as Dictionary
	var is_typed_cur: bool = current_val is Dictionary and (current_val as Dictionary).is_typed()
	var k_mold: Dictionary = ScriptSchemaRegistry.UNTYPED_MOLD
	var v_mold: Dictionary = ScriptSchemaRegistry.UNTYPED_MOLD
	if is_typed_cur:
		var tpl: Dictionary = current_val as Dictionary
		k_mold = ScriptSchemaRegistry.build_dict_side_mold(tpl.get_typed_key_builtin(), tpl.get_typed_key_script(), tpl.get_typed_key_class_name(), &"RefCounted")
		v_mold = ScriptSchemaRegistry.build_dict_side_mold(tpl.get_typed_value_builtin(), tpl.get_typed_value_script(), tpl.get_typed_value_class_name(), &"RefCounted")

	var decoded: Dictionary = {}
	for rk: Variant in in_dict:
		var k: Variant = _deserialize_value(null, rk, k_mold, depth + 1)
		decoded[k] = _deserialize_value(null, in_dict[rk], v_mold, depth + 1)

	if not is_typed_cur:
		return decoded
	var typed_dict: Dictionary = (current_val as Dictionary).duplicate()
	typed_dict.clear()
	typed_dict.assign(decoded)
	return typed_dict

#endregion


#region Core Operator 3: Direct Memory Clone

## 在内存中递归深拷贝单个参数实例并拦截循环引用。
static func _clone_params(src: BaseParams, ancestors: Array[int], depth: int) -> BaseParams:
	if src == null or depth > MAX_DEPTH:
		return null
	var inst_id: int = src.get_instance_id()
	if inst_id in ancestors:
		push_warning("BaseParams.clone: Circular reference detected on id=%d, breaking cycle." % inst_id)
		return null

	var script: Script = src.get_script() as Script
	var dst: BaseParams = script.new() as BaseParams if (script != null and script.can_instantiate()) else BaseParams.new()
	if dst == null:
		return BaseParams.new()

	ancestors.push_back(inst_id)
	var fields: Array = _get_schema(src)["fields"]
	for field: Dictionary in fields:
		var prop_name: String = field["name"]
		dst.set(prop_name, _clone_value(src.get(prop_name), ancestors, depth + 1))
	ancestors.pop_back()
	return dst


## 按值类型分发嵌套实体、脚本化资源与可变容器的递归深拷贝。
static func _clone_value(val: Variant, ancestors: Array[int], depth: int) -> Variant:
	if val == null or depth > MAX_DEPTH:
		return null
	if val is BaseParams:
		return _clone_params(val as BaseParams, ancestors, depth)
	if val is Resource:
		return ResourceCodec.clone(val as Resource) if val.get_script() != null else val
	return _clone_container(val, ancestors, depth)


## 深拷贝数组、字典及紧缩数组缓冲区，阻断 GDScript 引用共享导致的跨实例污染。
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
	if typeof(val) >= TYPE_PACKED_BYTE_ARRAY:
		return val.duplicate()
	return val

#endregion


#region Schema Cache & Script Guards

## 获取或构建指定参数子类的预编译公开属性模具表，每个脚本全生命周期仅反射扫描一次。
static func _get_schema(params: BaseParams) -> Dictionary:
	var script: Script = params.get_script() as Script
	var cache_key: int = script.get_instance_id() if script != null else 0
	if _schema_cache.has(cache_key):
		return _schema_cache[cache_key]

	var fields: Array[Dictionary] = []
	var field_map: Dictionary = {}
	for prop: Dictionary in params.get_property_list():
		var usage: int = prop.get("usage", 0)
		var name_str: String = prop.get("name", "")
		# 过滤非脚本成员变量及下划线前缀的内部私有状态与保留键
		if (usage & PROPERTY_USAGE_SCRIPT_VARIABLE) == 0 or name_str.is_empty() or name_str.begins_with("_"):
			continue
		var meta: Dictionary = ScriptSchemaRegistry.build_field_meta(name_str, prop)
		fields.append(meta)
		field_map[name_str] = meta

	var schema: Dictionary = {"fields": fields, "map": field_map}
	_schema_cache[cache_key] = schema
	return schema


## 按输入多态标签、容器模具脚本、当前实例脚本与属性声明类名优先级解析目标脚本。
static func _resolve_target_script(current_val: Variant, mold: Dictionary, in_dict: Dictionary) -> Script:
	if in_dict.has(TYPE_KEY):
		return ScriptSchemaRegistry.resolve_script(StringName(str(in_dict[TYPE_KEY])), &"RefCounted")
	var mold_script: Script = mold.get("script") as Script
	if mold_script != null:
		return mold_script
	if current_val is Object:
		var cur_script: Script = (current_val as Object).get_script() as Script
		if cur_script != null:
			return cur_script
	return ScriptSchemaRegistry.resolve_script(mold.get("class_name", &""), &"RefCounted")


## 沿脚本继承链静态核验目标脚本是否派生自 BaseParams，阻止误实例化普通引用计数类。
static func _is_params_script(script: Script) -> bool:
	var cur: Script = script
	while cur != null:
		if cur == BaseParams or cur.get_global_name() == &"BaseParams":
			return true
		cur = cur.get_base_script()
	return false

#endregion
