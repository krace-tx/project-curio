# 框架编码黄金范式

## 1. 内核角色直呼与沙盒 I/O
```gdscript
var dir_res: Result = SandboxFS.ensure_dir_exists(SandboxFS.USER_SAVES_DIR)
var key: String = CryptoDigest.derive_passphrase("secret", "save", true)
var save_path: String = SandboxFS.USER_SAVES_DIR.path_join("profile.dat")
var write_res: Result = FileIO.write_encrypted_json(save_path, {"id": Uuid.v4()}, key, true, true)
var spawn_res: Result = NodeTree.spawn(packed_scene, parent_node, "ActorRoot")
```

## 2. 参数契约与压缩加密
```gdscript
class_name SessionPayloadParams
extends BaseParams

var session_id: String = ""
var elapsed_text: String = TimeFormat.format_mm_ss(0)

static func seal_payload(raw_bytes: PackedByteArray, passphrase: String) -> Result:
	var comp_res: Result = ZstdCodec.compress_bytes(raw_bytes)
	if comp_res.is_err():
		return comp_res
	return CryptoCipher.encrypt_bytes(comp_res.value as PackedByteArray, passphrase)
```

## 3. 叶节点服务根门面与显式构造注入
```gdscript
class_name AudioSystem
extends Node

const MODULE_ID: StringName = &"audio"
const REQUIRED_MODULES: Array[StringName] = []
const OPTIONAL_MODULES: Array[StringName] = [&"asset", &"logger"]

var _asset_system: BaseAssetSystem = null
var _logger: BaseFrameworkLogger = null

func _init(asset_system: BaseAssetSystem = null, logger: BaseFrameworkLogger = null) -> void:
	_asset_system = asset_system
	_logger = logger
```

## 4. 领域存档实体绑定
```gdscript
class_name TalentTreeEntity
extends BaseParams

const STORAGE_DOMAIN: StringName = &"talent"
const STORAGE_SUBJECT: String = "talent_tree"
const SCHEMA_VERSION: int = 1

var unlocked_ids: Array[int] = []

static func storage_item() -> StorageItem:
	return StorageItem.for_save(STORAGE_DOMAIN, STORAGE_SUBJECT, SCHEMA_VERSION)
```

## 5. Addressables 分包准备与生命周期加载
```gdscript
if not await Addressables.ensure_group_ready_async(&"gameplay_boss_pvp"):
	return
App.scene.replace(Addressables.resolve_path(&"boss_pvp/stage"), session_spec)

var handle: AddressableHandle = await Addressables.load_async(&"arena/shaders/shd_arena_telegraph_ring", self)
if handle.is_valid():
	ring_material.shader = handle.get_asset() as Shader
```
