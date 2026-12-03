class_name VariantCodec
extends RefCounted

## 引擎基础标量、几何值与紧缩数组的 JSON 原语编解码器。[br]
##
## [b]模块定位与核心职责：[/b][br]
## 1. 为 [BaseParams] 与 [ResourceCodec] 统一提供基础值类型与 JSON 友好结构的双向转换能力；[br]
## 2. 覆盖布尔、数值、字符串、向量、矩形、颜色及全系常用 [code]Packed*Array[/code] 的宽容反序列化；[br]
## 3. [b]依赖边界与内存安全[/b]：纯无状态静态工具，仅依赖引擎内置类型与 [Marshalls]，零缓存、零外部对象持有。


#region Public API

## 将引擎内置基础值、几何结构或紧缩数组转换为 JSON 友好表示。
static func encode_primitive(value: Variant) -> Variant:
	match typeof(value):
		TYPE_VECTOR2, TYPE_VECTOR2I:
			return {"x": value.x, "y": value.y}
		TYPE_VECTOR3, TYPE_VECTOR3I:
			return {"x": value.x, "y": value.y, "z": value.z}
		TYPE_RECT2, TYPE_RECT2I:
			return {"x": value.position.x, "y": value.position.y, "w": value.size.x, "h": value.size.y}
		TYPE_COLOR:
			return (value as Color).to_html(true)
		TYPE_STRING_NAME:
			return String(value)
		TYPE_PACKED_BYTE_ARRAY:
			return _encode_packed_bytes(value as PackedByteArray)
		TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_INT64_ARRAY, \
		TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_FLOAT64_ARRAY, \
		TYPE_PACKED_STRING_ARRAY:
			return Array(value)
		TYPE_PACKED_VECTOR2_ARRAY:
			return _encode_packed_vector2_array(value as PackedVector2Array)
		_:
			return value


## 按预期属性类型将原始输入还原为强类型基础标量、几何值或紧缩数组。
static func decode_primitive(raw: Variant, expected_type: int) -> Variant:
	if expected_type <= TYPE_STRING or expected_type == TYPE_STRING_NAME:
		return _decode_scalar(raw, expected_type)
	if expected_type <= TYPE_COLOR:
		return _decode_geometry_value(raw, expected_type)
	if expected_type >= TYPE_PACKED_BYTE_ARRAY and expected_type <= TYPE_PACKED_VECTOR2_ARRAY:
		return _decode_packed_array(raw, expected_type)
	return raw

#endregion


#region Internal Encode Helpers

## 将原始字节数组编码为 Base64 字符串，空数组直接返回空串。
static func _encode_packed_bytes(bytes: PackedByteArray) -> String:
	return "" if bytes.is_empty() else Marshalls.raw_to_base64(bytes)


## 将二维向量紧缩数组展开为含 x 与 y 键的字典数组。
static func _encode_packed_vector2_array(vecs: PackedVector2Array) -> Array:
	var out: Array = []
	out.resize(vecs.size())
	for i: int in vecs.size():
		out[i] = {"x": vecs[i].x, "y": vecs[i].y}
	return out

#endregion


#region Internal Decode Helpers

## 解码布尔、整数、浮点、字符串与 StringName 标量。
static func _decode_scalar(raw: Variant, expected_type: int) -> Variant:
	match expected_type:
		TYPE_BOOL:
			return _decode_bool(raw)
		TYPE_INT:
			return _decode_int(raw)
		TYPE_FLOAT:
			return _decode_float(raw)
		TYPE_STRING:
			return str(raw) if raw != null else ""
		TYPE_STRING_NAME:
			return StringName(str(raw)) if raw != null else &""
		_:
			return raw


## 宽容解析布尔值，兼容原生布尔、真值字符串及数值输入。
static func _decode_bool(raw: Variant) -> bool:
	if raw is bool:
		return raw
	if raw is String:
		var s: String = (raw as String).strip_edges().to_lower()
		return s == "true" or s == "1" or s == "yes"
	return bool(raw)


## 宽容解析整数标量，不支持的类型安全回退为 0。
static func _decode_int(raw: Variant) -> int:
	if raw is int or raw is float or raw is String or raw is bool:
		return int(raw)
	return 0


## 宽容解析浮点标量，不支持的类型安全回退为 0.0。
static func _decode_float(raw: Variant) -> float:
	if raw is float or raw is int or raw is String:
		return float(raw)
	return 0.0


## 解码向量、矩形与颜色等引擎内置几何值类型。
static func _decode_geometry_value(raw: Variant, expected_type: int) -> Variant:
	match expected_type:
		TYPE_VECTOR2:
			return _decode_vector2(raw)
		TYPE_VECTOR2I:
			var v2: Vector2 = _decode_vector2(raw)
			return Vector2i(int(roundf(v2.x)), int(roundf(v2.y)))
		TYPE_VECTOR3:
			return _decode_vector3(raw)
		TYPE_VECTOR3I:
			var v3: Vector3 = _decode_vector3(raw)
			return Vector3i(int(roundf(v3.x)), int(roundf(v3.y)), int(roundf(v3.z)))
		TYPE_RECT2:
			return _decode_rect2(raw)
		TYPE_RECT2I:
			var r2: Rect2 = _decode_rect2(raw)
			return Rect2i(
				Vector2i(int(roundf(r2.position.x)), int(roundf(r2.position.y))),
				Vector2i(int(roundf(r2.size.x)), int(roundf(r2.size.y)))
			)
		TYPE_COLOR:
			return _decode_color(raw)
		_:
			return raw


## 解码字节、数值、字符串与二维向量紧缩数组。
static func _decode_packed_array(raw: Variant, expected_type: int) -> Variant:
	match expected_type:
		TYPE_PACKED_BYTE_ARRAY:
			return _decode_packed_bytes(raw)
		TYPE_PACKED_INT32_ARRAY:
			return _coerce_packed(raw, PackedInt32Array(), TYPE_PACKED_INT32_ARRAY)
		TYPE_PACKED_INT64_ARRAY:
			return _coerce_packed(raw, PackedInt64Array(), TYPE_PACKED_INT64_ARRAY)
		TYPE_PACKED_FLOAT32_ARRAY:
			return _coerce_packed(raw, PackedFloat32Array(), TYPE_PACKED_FLOAT32_ARRAY)
		TYPE_PACKED_FLOAT64_ARRAY:
			return _coerce_packed(raw, PackedFloat64Array(), TYPE_PACKED_FLOAT64_ARRAY)
		TYPE_PACKED_STRING_ARRAY:
			return _coerce_packed(raw, PackedStringArray(), TYPE_PACKED_STRING_ARRAY)
		TYPE_PACKED_VECTOR2_ARRAY:
			return _decode_packed_vector2_array(raw)
		_:
			return raw


## 将普通数组或同类型紧缩数组转换为目标紧缩数组，非法输入返回空默认实例。
static func _coerce_packed(raw: Variant, empty_default: Variant, target_type: int) -> Variant:
	if typeof(raw) == target_type:
		return raw
	if raw is Array:
		return type_convert(raw, target_type)
	return empty_default


## 解码原始字节数组，兼容原生字节数组、Base64 字符串与普通数组输入。
static func _decode_packed_bytes(raw: Variant) -> PackedByteArray:
	if raw is PackedByteArray:
		return raw
	if raw is String:
		var s: String = raw as String
		return PackedByteArray() if s.is_empty() else Marshalls.base64_to_raw(s)
	if raw is Array:
		return PackedByteArray(raw)
	return PackedByteArray()


## 将二维向量数组或字典列表还原为 PackedVector2Array。
static func _decode_packed_vector2_array(raw: Variant) -> PackedVector2Array:
	if raw is PackedVector2Array:
		return raw
	if not (raw is Array):
		return PackedVector2Array()
	var raw_arr: Array = raw as Array
	var out: PackedVector2Array = PackedVector2Array()
	out.resize(raw_arr.size())
	for i: int in raw_arr.size():
		out[i] = _decode_vector2(raw_arr[i])
	return out


## 宽容解析二维向量，兼容 Vector2、Vector2i、字典、数组与字符串格式。
static func _decode_vector2(value: Variant) -> Vector2:
	if value is Vector2:
		return value
	if value is Vector2i:
		return Vector2(value.x, value.y)
	if value is Dictionary:
		var d: Dictionary = value as Dictionary
		var x: Variant = d.get("x", d.get("width", d.get("w", 0.0)))
		var y: Variant = d.get("y", d.get("height", d.get("h", 0.0)))
		return Vector2(float(x), float(y))
	if value is Array and (value as Array).size() >= 2:
		return Vector2(float(value[0]), float(value[1]))
	if value is String:
		var cleaned: String = (value as String).trim_prefix("Vector2i").trim_prefix("Vector2").trim_prefix("(").trim_suffix(")")
		var parts: PackedStringArray = cleaned.split(",")
		if parts.size() >= 2:
			return Vector2(float(parts[0].strip_edges()), float(parts[1].strip_edges()))
	return Vector2.ZERO


## 宽容解析三维向量，兼容 Vector3、Vector3i、字典与数组格式。
static func _decode_vector3(value: Variant) -> Vector3:
	if value is Vector3:
		return value
	if value is Vector3i:
		return Vector3(value.x, value.y, value.z)
	if value is Dictionary:
		var d: Dictionary = value as Dictionary
		return Vector3(float(d.get("x", 0.0)), float(d.get("y", 0.0)), float(d.get("z", 0.0)))
	if value is Array and (value as Array).size() >= 3:
		return Vector3(float(value[0]), float(value[1]), float(value[2]))
	return Vector3.ZERO


## 宽容解析二维矩形，兼容 Rect2、Rect2i、位置尺寸字典、xywh 字典与四元数组。
static func _decode_rect2(value: Variant) -> Rect2:
	if value is Rect2:
		return value
	if value is Rect2i:
		return Rect2(value.position, value.size)
	if value is Dictionary:
		var d: Dictionary = value as Dictionary
		if d.has("position") and d.has("size"):
			return Rect2(_decode_vector2(d["position"]), _decode_vector2(d["size"]))
		return Rect2(
			float(d.get("x", 0.0)),
			float(d.get("y", 0.0)),
			float(d.get("w", d.get("width", 0.0))),
			float(d.get("h", d.get("height", 0.0)))
		)
	if value is Array and (value as Array).size() >= 4:
		return Rect2(float(value[0]), float(value[1]), float(value[2]), float(value[3]))
	return Rect2()


## 宽容解析颜色值，兼容 Color、HTML 与命名颜色字符串、RGBA 字典及三或四元数组。
static func _decode_color(value: Variant) -> Color:
	if value is Color:
		return value
	if value is String:
		var s: String = (value as String).strip_edges()
		return Color.html(s) if Color.html_is_valid(s) else Color.from_string(s, Color.WHITE)
	if value is Dictionary:
		var d: Dictionary = value as Dictionary
		return Color(float(d.get("r", 1.0)), float(d.get("g", 1.0)), float(d.get("b", 1.0)), float(d.get("a", 1.0)))
	if value is Array and (value as Array).size() >= 3:
		var a: float = float(value[3]) if (value as Array).size() >= 4 else 1.0
		return Color(float(value[0]), float(value[1]), float(value[2]), a)
	return Color.WHITE

#endregion
