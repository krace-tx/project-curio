// ==============================================================================
// 文件职责：多加密归档优先级路由注册中心与 Godot PackSource 独占适配器
//
// 核心组件：
// 1. ShieldVfsRegistry：以有序连续哈希数组维护已挂载底包与热更包的虚拟路径映射，
//    按补丁权限掩码与挂载顺序完成 O log N 路由覆盖，零树形节点分配开销。
// 2. 抗路径枚举防护：记录连续未命中查询次数，超过阈值后自动锁入会话级枚举污染标志，
//    向后续解密流注入污染掩码以干扰自动化爆破扫描。
// 3. ShieldPackSource：在 GODOT_MODULE 模式下继承引擎 PackSource，接管 PackedData
//    的归档挂载与文件打开请求，并在发布态启用运行时完整性自检。
// ==============================================================================
#pragma once

#include "../crypto/siphash_salted.h"
#include "../crypto/whitebox_kdf.h"
#include "../runtime/shield_anti_debug.h"
#include "shield_file_access.h"
#include "shield_patch_guard.h"
#include <algorithm>
#include <array>
#include <memory>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>

namespace shield::vfs {

/// 多归档优先级路由注册中心，采用有序连续数组消除百万级节点分配开销
class ShieldVfsRegistry {
	struct BoundEntry {
		uint64_t path_hash = 0;
		const ShieldArchiveContainer *owner = nullptr;
		ShieldAssetRecord record{};
	};

	struct MountedSlot {
		std::string pack_id;
		std::string source_path;
		std::unique_ptr<ShieldArchiveContainer> container;
		bool is_base = false;
	};

	crypto::BuildPolymorphicMaterial build_material{};
	uint8_t verify_pubkey[32] = {};
	uint64_t highest_patch_sequence = 0;
	std::unordered_map<std::string, uint64_t> pack_highest_sequences;
	bool base_mounted = false;

	std::vector<MountedSlot> mounted_slots;
	std::vector<std::array<uint8_t, 32>> mounted_merkle_roots;
	std::vector<uint64_t> base_protected_code_hashes;
	std::vector<BoundEntry> active_routes;
	mutable uint32_t consecutive_miss_count = 0u;
	uint32_t anti_enum_miss_threshold = 256u;
	mutable bool enumeration_flagged = false;
	bool runtime_integrity_enabled = false;

	bool has_mounted_merkle_root(const uint8_t p_root[32]) const {
		for (const auto &existing : mounted_merkle_roots) {
			if (memcmp(existing.data(), p_root, 32u) == 0) {
				return true;
			}
		}
		return false;
	}

	bool is_base_protected_code(uint64_t p_hash) const {
		return std::binary_search(base_protected_code_hashes.begin(), base_protected_code_hashes.end(), p_hash);
	}

	const BoundEntry *find_route(uint64_t p_hash) const {
		auto it = std::lower_bound(
				active_routes.begin(),
				active_routes.end(),
				p_hash,
				[](const BoundEntry &e, uint64_t h) { return e.path_hash < h; });
		return (it != active_routes.end() && it->path_hash == p_hash) ? &(*it) : nullptr;
	}

	const BoundEntry *find_route_tracked(uint64_t p_hash) const {
		const BoundEntry *entry = find_route(p_hash);
		if (!entry) {
			++consecutive_miss_count;
			if (anti_enum_miss_threshold > 0u && consecutive_miss_count >= anti_enum_miss_threshold) {
				enumeration_flagged = true;
			}
			return nullptr;
		}
		consecutive_miss_count = 0u;
		return entry;
	}

	void upsert_route(uint64_t p_hash, const ShieldArchiveContainer *p_owner, const ShieldAssetRecord &p_rec) {
		auto it = std::lower_bound(
				active_routes.begin(),
				active_routes.end(),
				p_hash,
				[](const BoundEntry &e, uint64_t h) { return e.path_hash < h; });
		if (it != active_routes.end() && it->path_hash == p_hash) {
			it->owner = p_owner;
			it->record = p_rec;
		} else {
			active_routes.insert(it, BoundEntry{ p_hash, p_owner, p_rec });
		}
	}

	void remove_mounted_merkle_root(const uint8_t p_root[32]) {
		for (auto it = mounted_merkle_roots.begin(); it != mounted_merkle_roots.end(); ++it) {
			if (memcmp(it->data(), p_root, 32u) == 0) {
				mounted_merkle_roots.erase(it);
				return;
			}
		}
	}

	void apply_container_routes(const ShieldArchiveContainer *p_container, bool p_is_base_pack) {
		uint32_t perms = p_container->get_header().permission_flags;
		const auto &recs = p_container->get_records();
		if (p_is_base_pack) {
			active_routes.clear();
			active_routes.reserve(recs.size());
			base_protected_code_hashes.clear();
			for (const ShieldAssetRecord &rec : recs) {
				if ((rec.asset_flags & SHIELD_ASSET_PROTECTED_CODE) != 0) {
					base_protected_code_hashes.push_back(rec.path_hash);
				}
				active_routes.push_back(BoundEntry{ rec.path_hash, p_container, rec });
			}
			base_mounted = true;
			return;
		}
		for (const ShieldAssetRecord &rec : recs) {
			bool hits_base_code = is_base_protected_code(rec.path_hash);
			if (!ShieldPatchGuard::is_override_permitted(rec, hits_base_code, perms)) {
				continue;
			}
			upsert_route(rec.path_hash, p_container, rec);
		}
	}

	void rebuild_routes_from_mounted() {
		active_routes.clear();
		base_protected_code_hashes.clear();
		base_mounted = false;
		for (const MountedSlot &slot : mounted_slots) {
			if (slot.container) {
				apply_container_routes(slot.container.get(), slot.is_base);
			}
		}
	}

	void commit_mounted_container(
			std::unique_ptr<ShieldArchiveContainer> p_container,
			bool p_is_base_pack,
			const std::string &p_pack_id = "",
			const std::string &p_source_path = "") {
		if (p_is_base_pack) {
			mounted_slots.clear();
			mounted_merkle_roots.clear();
		} else if (!p_pack_id.empty()) {
			for (auto it = mounted_slots.begin(); it != mounted_slots.end(); ++it) {
				if (!it->is_base && it->pack_id == p_pack_id && it->container) {
					remove_mounted_merkle_root(it->container->get_header().merkle_root);
					mounted_slots.erase(it);
					rebuild_routes_from_mounted();
					break;
				}
			}
		}

		apply_container_routes(p_container.get(), p_is_base_pack);
		if (!p_is_base_pack) {
			uint64_t seq = p_container->get_header().patch_sequence;
			if (p_pack_id.empty()) {
				if (seq > highest_patch_sequence) {
					highest_patch_sequence = seq;
				}
			} else if (seq > pack_highest_sequences[p_pack_id]) {
				pack_highest_sequences[p_pack_id] = seq;
			}
		}

		std::array<uint8_t, 32> root_copy{};
		memcpy(root_copy.data(), p_container->get_header().merkle_root, 32u);
		mounted_merkle_roots.push_back(root_copy);
		mounted_slots.push_back(MountedSlot{ p_pack_id, p_source_path, std::move(p_container), p_is_base_pack });
	}

public:
	ShieldVfsRegistry() {
		build_material = crypto::BuildPolymorphicMaterial::load_embedded();
		crypto::load_embedded_verify_pubkey(verify_pubkey);
	}

	ShieldVfsRegistry(const crypto::BuildPolymorphicMaterial &p_build, const uint8_t p_pubkey[32])
			: build_material(p_build) {
		memcpy(verify_pubkey, p_pubkey, 32);
	}

	~ShieldVfsRegistry() {
		crypto::secure_zero(verify_pubkey, sizeof(verify_pubkey));
	}

	/// 启用或关闭挂载归档的运行期反调试与代码完整性自检
	void set_runtime_integrity_enabled(bool p_enabled) {
		runtime_integrity_enabled = p_enabled;
	}

	/// 配置反路径枚举连续未命中阈值，传 0 关闭阈值触发
	void set_anti_enum_miss_threshold(uint32_t p_threshold) {
		anti_enum_miss_threshold = p_threshold;
	}

	bool is_enumeration_flagged() const {
		return enumeration_flagged;
	}

	uint32_t get_consecutive_miss_count() const {
		return consecutive_miss_count;
	}

	void reset_anti_enum_state() {
		consecutive_miss_count = 0u;
		enumeration_flagged = false;
	}

	/// 基于跨端读取器接口挂载归档，支持同发版批次多包并行挂载与 Merkle 根防重放去重
	ShieldMountStatus mount_reader(
			std::shared_ptr<IShieldRawReader> p_reader,
			uint64_t p_explicit_offset,
			bool p_is_base_pack,
			bool p_poison_mode = false) {
		auto container = std::make_unique<ShieldArchiveContainer>();
		container->set_runtime_integrity_enabled(runtime_integrity_enabled);
		ShieldMountStatus status = container->open_from_reader(
				std::move(p_reader),
				p_explicit_offset,
				build_material,
				verify_pubkey,
				p_is_base_pack,
				highest_patch_sequence,
				p_poison_mode,
				!p_is_base_pack);
		if (status != ShieldMountStatus::OK) {
			return status;
		}
		if (!p_is_base_pack && has_mounted_merkle_root(container->get_header().merkle_root)) {
			return ShieldMountStatus::ERR_ROLLBACK_SEQUENCE;
		}
		commit_mounted_container(std::move(container), p_is_base_pack);
		return ShieldMountStatus::OK;
	}

	/// 校验并挂载磁盘路径归档，自动支持单文件内嵌探测、同批次多包挂载与防重放去重
	ShieldMountStatus mount_archive(
			const std::string &p_path,
			bool p_is_base_pack,
			bool p_poison_mode = false,
			uint64_t p_explicit_offset = 0) {
		auto container = std::make_unique<ShieldArchiveContainer>();
		container->set_runtime_integrity_enabled(runtime_integrity_enabled);
		ShieldMountStatus status = container->open_and_verify(
				p_path,
				build_material,
				verify_pubkey,
				p_is_base_pack,
				highest_patch_sequence,
				p_poison_mode,
				p_explicit_offset,
				!p_is_base_pack);
		if (status != ShieldMountStatus::OK) {
			return status;
		}
		if (!p_is_base_pack && has_mounted_merkle_root(container->get_header().merkle_root)) {
			return ShieldMountStatus::ERR_ROLLBACK_SEQUENCE;
		}
		commit_mounted_container(std::move(container), p_is_base_pack, "", p_path);
		return ShieldMountStatus::OK;
	}

	/// 按独立分包标识校验并挂载归档，维护单包级单调防回滚水位以允许跨发版复用未变更资源包
	ShieldMountStatus mount_pack_archive(
			const std::string &p_pack_id,
			const std::string &p_path,
			bool p_poison_mode = false,
			uint64_t p_explicit_offset = 0) {
		if (p_pack_id.empty()) {
			return mount_archive(p_path, false, p_poison_mode, p_explicit_offset);
		}
		uint64_t min_seq = 0u;
		bool allow_equal = false;
		auto it = pack_highest_sequences.find(p_pack_id);
		if (it != pack_highest_sequences.end()) {
			min_seq = it->second;
			allow_equal = true;
		}
		auto container = std::make_unique<ShieldArchiveContainer>();
		container->set_runtime_integrity_enabled(runtime_integrity_enabled);
		ShieldMountStatus status = container->open_and_verify(
				p_path,
				build_material,
				verify_pubkey,
				false,
				min_seq,
				p_poison_mode,
				p_explicit_offset,
				allow_equal);
		if (status != ShieldMountStatus::OK) {
			return status;
		}
		if (has_mounted_merkle_root(container->get_header().merkle_root)) {
			return ShieldMountStatus::ERR_ROLLBACK_SEQUENCE;
		}
		commit_mounted_container(std::move(container), false, p_pack_id, p_path);
		return ShieldMountStatus::OK;
	}

	/// 运行期卸载纯资源分包并重建虚拟路由表；底包与含可执行脚本权限的分包禁止在当前进程热解挂
	bool unmount_archive(const std::string &p_id_or_path) {
		if (p_id_or_path.empty()) {
			return false;
		}
		for (auto it = mounted_slots.begin(); it != mounted_slots.end(); ++it) {
			if (it->is_base || !it->container) {
				continue;
			}
			if (it->pack_id != p_id_or_path && it->source_path != p_id_or_path) {
				continue;
			}
			uint32_t perms = it->container->get_header().permission_flags;
			if ((perms & (SHIELD_PERM_BASE_ARCHIVE | SHIELD_PERM_ALLOW_SCRIPTS)) != 0u) {
				return false;
			}
			remove_mounted_merkle_root(it->container->get_header().merkle_root);
			mounted_slots.erase(it);
			rebuild_routes_from_mounted();
			return true;
		}
		return false;
	}

	/// 使用内置验签公钥校验外部热更清单等分离字节流的 64 字节 Ed25519 签名
	bool verify_detached_signature(const uint8_t *p_data, size_t p_len, const uint8_t p_sig[64]) const {
		if (!p_data || p_len == 0u || !p_sig) {
			return false;
		}
		uint8_t diff[32] = {};
		uint32_t res = crypto::ed25519_verify_digest(verify_pubkey, p_data, p_len, p_sig, diff);
		crypto::secure_zero(diff, sizeof(diff));
		return res == 0u;
	}

	/// 计算请求路径的带盐散列值并在连续有序路由表中二分查询资产
	bool has_virtual_path(std::string_view p_virtual_path) const {
		uint64_t h = crypto::hash_virtual_path(p_virtual_path, build_material.sip_k0, build_material.sip_k1);
		return find_route_tracked(h) != nullptr;
	}

	/// 返回虚拟路径对应的原始明文字节长度，不存在时返回 -1
	int64_t get_virtual_size(std::string_view p_virtual_path) const {
		uint64_t h = crypto::hash_virtual_path(p_virtual_path, build_material.sip_k0, build_material.sip_k1);
		const BoundEntry *entry = find_route_tracked(h);
		return entry ? int64_t(entry->record.plain_size) : -1;
	}

	/// 按虚拟路径二分定位归档记录并创建支持跨页解密读取的独立流句柄，枚举异常时静默注入会话污染掩码
	std::unique_ptr<ShieldStreamHandle> open_virtual_path(std::string_view p_virtual_path) const {
		uint64_t h = crypto::hash_virtual_path(p_virtual_path, build_material.sip_k0, build_material.sip_k1);
		const BoundEntry *entry = find_route_tracked(h);
		if (!entry) {
			return nullptr;
		}
		if (enumeration_flagged) {
			uint8_t enum_mask[32];
			runtime::ShieldAntiDebug::compute_integrity_poison_mask(false, 0x8000u, enum_mask);
			auto handle = std::make_unique<ShieldStreamHandle>(entry->owner, entry->record, enum_mask);
			crypto::secure_zero(enum_mask, sizeof(enum_mask));
			return handle;
		}
		return std::make_unique<ShieldStreamHandle>(entry->owner, entry->record);
	}

	uint64_t get_highest_patch_sequence() const { return highest_patch_sequence; }
};

} // namespace shield::vfs

#if defined(GODOT_MODULE) && __has_include("core/io/file_access_pack.h")
#include "core/io/file_access_pack.h"

namespace shield::vfs {

class ShieldPackSource : public PackSource {
	ShieldVfsRegistry registry;
	bool base_loaded = false;

public:
	ShieldPackSource() {
#if !defined(TOOLS_ENABLED)
		registry.set_runtime_integrity_enabled(true);
#endif
	}

	/// 兼容桌面端 .spck、单文件内嵌可执行程序以及 Android、iOS、Web 平台内置包加载流
	virtual bool try_open_pack(const String &p_path, bool p_replace_files, uint64_t p_offset, const Vector<uint8_t> &p_decryption_key = Vector<uint8_t>()) override {
		(void)p_replace_files;
		(void)p_decryption_key;
		String candidate = p_path;
		if (p_path.ends_with(".pck")) {
			String spck_sibling = p_path.get_basename() + ".spck";
			if (FileAccess::exists(spck_sibling)) {
				candidate = spck_sibling;
			}
		}

		bool is_base = !base_loaded;
		auto godot_reader = std::make_shared<GodotBackendRawReader>();
		if (!godot_reader->open_godot_path(candidate)) {
			return false;
		}
		// 引擎运行态开启暗桩挂载模式使被篡改包静默产出废数据而不暴露校验跳转分支
		ShieldMountStatus st = registry.mount_reader(std::move(godot_reader), p_offset, is_base, true);
		if (st == ShieldMountStatus::OK && is_base) {
			base_loaded = true;
		}
		return st == ShieldMountStatus::OK;
	}

	virtual Ref<FileAccess> get_file(const String &p_path, PackedData::PackedFile *p_file, const Vector<uint8_t> &p_decryption_key = Vector<uint8_t>()) override {
		(void)p_file;
		(void)p_decryption_key;
		CharString utf8 = p_path.utf8();
		auto handle = registry.open_virtual_path(utf8.get_data());
		if (!handle) {
			return Ref<FileAccess>();
		}
		return memnew(ShieldFileAccess(std::move(handle), p_path));
	}

	ShieldVfsRegistry &get_registry() { return registry; }
};

} // namespace shield::vfs
#endif
