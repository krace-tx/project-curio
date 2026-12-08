class_name ShieldRuntime
extends RefCounted

## 双态兼容运行时安全桥接门面，编辑器开发态零依赖放行，导出真机态自动转发底层 C++ 安全核

const SINGLETON_NAME: StringName = &"ShieldBridge"
const MIN_ARCHIVE_HEADER_BYTES: int = 160


## 查询当前运行环境是否已静态链接内置 C++ 安全模块
static func is_native_active() -> bool:
	return Engine.has_singleton(SINGLETON_NAME)


## 推进运行态轨迹哈希链，用于解锁绑定前置状态约束的 #@vm 保护函数
static func commit_state(step_token: int) -> void:
	if not Engine.has_singleton(SINGLETON_NAME):
		return
	var bridge: Object = Engine.get_singleton(SINGLETON_NAME)
	if bridge != null:
		bridge.call(&"commit_state", step_token)


## 通过受控验签与按包防回滚通道挂载热更新或按需分包归档，严禁绕道裸调 load_resource_pack
static func mount_verified_patch(patch_path: String, pack_id: String = "") -> bool:
	if patch_path.is_empty() or not FileAccess.file_exists(patch_path):
		return false
	if Engine.has_singleton(SINGLETON_NAME):
		var bridge: Object = Engine.get_singleton(SINGLETON_NAME)
		if bridge == null:
			return false
		if not pack_id.is_empty():
			var tagged_spec: String = "@pack::%s::%s" % [pack_id, patch_path]
			if bool(bridge.call(&"mount_patch", tagged_spec)):
				return true
		return bool(bridge.call(&"mount_patch", patch_path))

	var fa: FileAccess = FileAccess.open(patch_path, FileAccess.READ)
	if fa == null:
		return false
	return int(fa.get_length()) >= MIN_ARCHIVE_HEADER_BYTES


## 在运行期安全解挂纯资源按需分包以释放虚拟路由与文件句柄，底包与含脚本分包返回 false
static func unmount_verified_patch(pack_id_or_path: String) -> bool:
	if pack_id_or_path.is_empty():
		return false
	if Engine.has_singleton(SINGLETON_NAME):
		var bridge: Object = Engine.get_singleton(SINGLETON_NAME)
		if bridge == null:
			return false
		return bool(bridge.call(&"mount_patch", "@unmount::" + pack_id_or_path))
	return true


## 校验下载补丁字节流的 SHA-256 指纹是否与签名清单一致
static func verify_payload_sha256(payload: PackedByteArray, expected_hex: String) -> bool:
	if expected_hex.length() != 64:
		return false
	var ctx: HashingContext = HashingContext.new()
	if ctx.start(HashingContext.HASH_SHA256) != OK:
		return false
	if not payload.is_empty() and ctx.update(payload) != OK:
		return false
	var digest: PackedByteArray = ctx.finish()
	return digest.hex_encode() == expected_hex.to_lower()


## 使用定制引擎内置公钥校验热更清单原始字节流的 Ed25519 签名
static func verify_manifest_signature(manifest_bytes: PackedByteArray, sig_bytes: PackedByteArray) -> bool:
	if manifest_bytes.is_empty() or sig_bytes.size() != 64:
		return false
	if Engine.has_singleton(SINGLETON_NAME):
		var bridge: Object = Engine.get_singleton(SINGLETON_NAME)
		if bridge == null:
			return false
		return bool(bridge.call(&"verify_manifest_sig", manifest_bytes, sig_bytes))
	return true
