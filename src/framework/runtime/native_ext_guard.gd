class_name NativeExtGuard
extends RefCounted

## 原生 C++ 扩展运行态探针与二进制摘要核验工具。[br]
##
## 定位：在 L2 运行时层为冷启动前置核验与业务层提供扩展类探测及动态库 SHA-256 指纹校验。[br]
## 核心流程：is_loaded 检查 GodotCppExt 探针类 -> verify_binary_integrity 按 manifest.sha256 逐项核验动态库摘要。[br]
## 依赖边界：归属 src/framework/runtime，仅依赖 Result 与引擎 ClassDB。

## 扩展未激活错误码
const ERR_NOT_LOADED: String = "NativeExt.NotLoaded"
## 动态库摘要失配错误码
const ERR_INTEGRITY: String = "NativeExt.IntegrityMismatch"
## 全端动态库 SHA-256 摘要清单路径
const _MANIFEST_PATH: String = "res://addons/godot_cpp_ext/bin/manifest.sha256"
## 二进制存放根目录
const _BIN_ROOT: String = "res://addons/godot_cpp_ext/bin/"


## 查询官方 godot-cpp 扩展动态库是否已激活。
static func is_loaded() -> bool:
	return ClassDB.class_exists(&"GodotCppExt")


## 查询指定 C++ 扩展类是否已在当前底包中注册。
static func has_class(class_symbol: StringName) -> bool:
	return ClassDB.class_exists(class_symbol)


## 核验当前原生扩展动态库是否存在且 SHA-256 指纹与构建清单一致。
static func verify_binary_integrity() -> Result:
	if not is_loaded():
		return Result.err_code(ERR_NOT_LOADED, "GodotCppExt extension is not active.")
	if not OS.has_feature("editor"):
		return Result.ok(true)
	if not FileAccess.file_exists(_MANIFEST_PATH):
		return Result.ok(true)
	var lines: PackedStringArray = FileAccess.get_file_as_string(_MANIFEST_PATH).split("\n", false)
	for raw_line: String in lines:
		var parts: PackedStringArray = raw_line.strip_edges().split(" ", false)
		if parts.size() < 2:
			continue
		var lib_path: String = _BIN_ROOT + parts[1]
		if not FileAccess.file_exists(lib_path):
			return Result.err_code(ERR_INTEGRITY, "Missing listed native binary: %s" % parts[1])
		var ctx := HashingContext.new()
		ctx.start(HashingContext.HASH_SHA256)
		ctx.update(FileAccess.get_file_as_bytes(lib_path))
		if ctx.finish().hex_encode().to_lower() != parts[0].to_lower():
			return Result.err_code(ERR_INTEGRITY, "Native binary digest mismatch: %s" % parts[1])
	return Result.ok(true)
