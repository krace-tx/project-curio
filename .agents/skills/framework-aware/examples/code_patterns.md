# Skill Wiki · 框架编码正反范例库

> **Wiki 定位**：通过黄金范式与反模式对照，指导编写符合方案 C 三层单向依赖、内核五域角色命名与 100% 静态类型规范的 GDScript 代码。

---

## 范例 1：方案 C 内核角色命名与零杂物袋调用

### 典型反模式
```gdscript
# 错误：使用已淘汰的 *Utils 后缀或绕开 SandboxFS 裸调 DirAccess
var dir := DirAccess.open("user://saves")
var raw := FileUtils.read_bytes(path)
var key := CryptoUtils.derive_passphrase("secret", "save", true)
```

### 黄金范式
```gdscript
# 正确：按职责角色直呼 core/ 全局类名，零 preload 别名
var dir_res: Result = SandboxFS.ensure_dir_exists(SandboxFS.USER_SAVES_DIR)
var key: String = CryptoDigest.derive_passphrase("secret", "save", true)
var save_path: String = SandboxFS.USER_SAVES_DIR.path_join("profile.dat")
var write_res: Result = FileIO.write_encrypted_json(save_path, {"id": Uuid.v4()}, key, true, true)
var spawn_res: Result = NodeTree.spawn(packed_scene, parent_node, "ActorRoot")
```

---

## 范例 2：四位一体编解码与强类型参数契约

```gdscript
# 1. 自定义参数实体继承 BaseParams，内置预编译 Schema 缓存
class_name SessionPayloadParams
extends BaseParams

var session_id: String = ""
var elapsed_text: String = TimeFormat.format_mm_ss(0)

# 2. 内存压缩与认证加密正交串联
static func seal_payload(raw_bytes: PackedByteArray, passphrase: String) -> Result:
	var comp_res: Result = ZstdCodec.compress_bytes(raw_bytes)
	if comp_res.is_err():
		return comp_res
	return CryptoCipher.encrypt_bytes(comp_res.value as PackedByteArray, passphrase)
```

---

## 范例 3：常驻服务显式构造注入与门面隔离

```gdscript
# servers/audio/internal/audio_system.gd：严禁访问 App.xxx，所有跨服依赖走 Base* 门面注入
class_name AudioSystem
extends BaseAudioSystem

#region Module Dependency Manifest
const MODULE_ID: StringName = &"audio"
const REQUIRED_MODULES: Array[StringName] = []
const OPTIONAL_MODULES: Array[StringName] = [&"asset", &"logger"]
#endregion

var _asset: BaseAssetSystem = null
var _logger: BaseFrameworkLogger = null


func _init(asset: BaseAssetSystem = null, logger: BaseFrameworkLogger = null) -> void:
	_asset = asset
	_logger = logger


func _extract_texture(res: Result, payload: Dictionary) -> Texture2D:
	var count: int = int(payload.get("count", 0))
	if res.is_err() or count <= 0:
		return null
	var tex: Texture2D = res.value as Texture2D
	return tex
```

---

## 范例 4：本地沙盒持久化与领域目录绑定

### 典型反模式
```gdscript
# 错误：业务层裸写 "user://..." 字面量
func save_talent_tree(data: Dictionary) -> void:
	var f: FileAccess = FileAccess.open("user://talent_save.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(data))
```

### 黄金范式
```gdscript
# 路径：src/features/meta/talent/data/talent_tree_entity.gd
class_name TalentTreeEntity
extends BaseParams

const STORAGE_DOMAIN: StringName = &"talent"
const STORAGE_SUBJECT: String = "talent_tree"
const SCHEMA_VERSION: int = 1

var unlocked_ids: Array[int] = []


static func storage_item() -> StorageItem:
	return StorageItem.for_save(STORAGE_DOMAIN, STORAGE_SUBJECT, SCHEMA_VERSION)
```
