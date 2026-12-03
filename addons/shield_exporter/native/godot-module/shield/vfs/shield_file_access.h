// ==============================================================================
// 文件职责：加密归档容器解析、单页解密流与 Godot FileAccess 适配层
//
// 核心组件：
// 1. IShieldRawReader / NativeOsRawReader / GodotBackendRawReader：屏蔽跨平台底层
//    随机文件读取差异，同时支持脱离 Godot 引擎独立单元测试与引擎内原生读取双模式。
// 2. ShieldArchiveContainer：负责解析 .spck 文件头与嵌入尾部、验证白盒密钥与索引表、
//    执行 Merkle 树实时校验，并每 32 次读页触发代码页基线与反调试周期复检。
// 3. ShieldStreamHandle：维护单个 16384 字节明文页缓冲以最小化内存暴露窗口，换页
//    与析构时立即调用 secure_zero 擦除明文。
// 4. ShieldFileAccess：在 GODOT_MODULE 模式下继承引擎 FileAccess，对外提供透明随机读。
// ==============================================================================
#pragma once

#include "../crypto/chacha20_poly1305.h"
#include "../crypto/sha2.h"
#include "../crypto/whitebox_kdf.h"
#include "../runtime/shield_anti_debug.h"
#include "../runtime/shield_integrity_guard.h"
#include "shield_format.h"
#include "shield_patch_guard.h"
#include <algorithm>
#include <cstdio>
#include <memory>
#include <string>
#include <vector>

#if defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#else
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#endif

namespace shield::vfs {

/// 跨六端统一随机寻址底层字节流读取抽象接口
class IShieldRawReader {
public:
	virtual ~IShieldRawReader() = default;
	virtual uint64_t total_size() const = 0;
	virtual bool read_exact_at(uint64_t p_abs_offset, uint8_t *r_dst, size_t p_len) const = 0;
};

/// 支持 Windows 宽字符路径与 POSIX 无锁并发 pread 的原生文件读取器
class NativeOsRawReader final : public IShieldRawReader {
#if defined(_WIN32)
	HANDLE handle = INVALID_HANDLE_VALUE;
#else
	int fd = -1;
#endif
	uint64_t byte_length = 0;

public:
	~NativeOsRawReader() override {
#if defined(_WIN32)
		if (handle != INVALID_HANDLE_VALUE) {
			CloseHandle(handle);
			handle = INVALID_HANDLE_VALUE;
		}
#else
		if (fd >= 0) {
			::close(fd);
			fd = -1;
		}
#endif
	}

	/// 打开磁盘文件并缓存总字节长度，Windows 端自动转换 UTF-8 至宽字符支持多语言安装目录
	bool open_utf8(const std::string &p_path) {
#if defined(_WIN32)
		int wlen = MultiByteToWideChar(CP_UTF8, 0, p_path.c_str(), int(p_path.size()), nullptr, 0);
		if (wlen <= 0) {
			return false;
		}
		std::wstring wpath(size_t(wlen), L'\0');
		MultiByteToWideChar(CP_UTF8, 0, p_path.c_str(), int(p_path.size()), wpath.data(), wlen);
		handle = CreateFileW(
				wpath.c_str(),
				GENERIC_READ,
				FILE_SHARE_READ | FILE_SHARE_WRITE,
				nullptr,
				OPEN_EXISTING,
				FILE_ATTRIBUTE_NORMAL,
				nullptr);
		if (handle == INVALID_HANDLE_VALUE) {
			return false;
		}
		LARGE_INTEGER sz{};
		if (!GetFileSizeEx(handle, &sz) || sz.QuadPart < 0) {
			CloseHandle(handle);
			handle = INVALID_HANDLE_VALUE;
			return false;
		}
		byte_length = uint64_t(sz.QuadPart);
		return true;
#else
		int flags = O_RDONLY;
#ifdef O_CLOEXEC
		flags |= O_CLOEXEC;
#endif
		fd = ::open(p_path.c_str(), flags);
		if (fd < 0) {
			return false;
		}
		struct stat st{};
		if (fstat(fd, &st) != 0 || st.st_size < 0) {
			::close(fd);
			fd = -1;
			return false;
		}
		byte_length = uint64_t(st.st_size);
		return true;
#endif
	}

	uint64_t total_size() const override { return byte_length; }

	/// 基于无游标偏移原语执行线程安全随机读取，保障多线程资源异步加载零锁竞争
	bool read_exact_at(uint64_t p_abs_offset, uint8_t *r_dst, size_t p_len) const override {
		if (p_len == 0) {
			return true;
		}
		if (p_abs_offset > byte_length || p_len > byte_length - p_abs_offset) {
			return false;
		}
#if defined(_WIN32)
		size_t done = 0;
		while (done < p_len) {
			uint64_t cur = p_abs_offset + done;
			OVERLAPPED ov{};
			ov.Offset = DWORD(cur & 0xFFFFFFFFULL);
			ov.OffsetHigh = DWORD(cur >> 32);
			DWORD chunk = DWORD((p_len - done) > 0x40000000u ? 0x40000000u : (p_len - done));
			DWORD got = 0;
			if (!ReadFile(handle, r_dst + done, chunk, &got, &ov) || got == 0) {
				return false;
			}
			done += size_t(got);
		}
		return true;
#else
		size_t done = 0;
		while (done < p_len) {
			ssize_t got = ::pread(fd, r_dst + done, p_len - done, static_cast<off_t>(p_abs_offset + done));
			if (got <= 0) {
				return false;
			}
			done += size_t(got);
		}
		return true;
#endif
	}
};

/// 单个已挂载加密归档实例，采用连续平铺数组索引与内存钉住叶子摘要实现单次系统调用读页
class ShieldArchiveContainer {
	std::shared_ptr<IShieldRawReader> reader;
	uint64_t base_offset = 0;
	ShieldArchiveHeader header{};
	uint8_t master_material[32] = {};
	uint8_t header_tamper[32] = {};
	std::vector<uint8_t> verified_leaf_hashes;
	std::vector<ShieldAssetRecord> sorted_records;
	bool runtime_integrity_enabled = false;
	uint32_t simulated_tamper_flags = 0u;
	mutable uint32_t page_read_counter = 0u;
	const void *bound_prologue_fn = nullptr;
	runtime::PrologueBaseline bound_prologue_baseline{};

	bool read_rel(uint64_t p_rel_offset, uint8_t *r_dst, size_t p_len) const {
		return reader && reader->read_exact_at(base_offset + p_rel_offset, r_dst, p_len);
	}

	void sample_runtime_integrity_mask(uint8_t r_mask[32]) const {
		uint32_t extra = simulated_tamper_flags;
		if (runtime_integrity_enabled) {
			extra |= runtime::inspect_current_arch_prologue(reinterpret_cast<const void *>(&crypto::evaluate_embedded_whitebox));
			if (bound_prologue_fn) {
				extra |= runtime::inspect_current_arch_prologue(bound_prologue_fn);
				if (!bound_prologue_baseline.verify_function(bound_prologue_fn)) {
					extra |= 0x4000u;
				}
			}
		}
		runtime::ShieldAntiDebug::compute_integrity_poison_mask(runtime_integrity_enabled, extra, r_mask);
	}

	/// 自动探测文件起始偏移或单文件可执行程序末尾的 16 字节混淆内嵌尾标
	static bool resolve_archive_offset(
			const IShieldRawReader &p_reader,
			const crypto::BuildPolymorphicMaterial &p_build,
			uint64_t p_explicit_offset,
			uint64_t &r_base_offset) {
		uint64_t total = p_reader.total_size();
		uint64_t expected_magic = compute_expected_magic(p_build.build_id, p_build.magic_mask);

		if (p_explicit_offset + SHIELD_HEADER_TOTAL_BYTES <= total) {
			uint8_t probe[8];
			if (p_reader.read_exact_at(p_explicit_offset, probe, 8) &&
					crypto::load_le64_unaligned(probe) == expected_magic) {
				r_base_offset = p_explicit_offset;
				return true;
			}
		}

		if (total >= SHIELD_HEADER_TOTAL_BYTES + SHIELD_EMBED_TRAILER_BYTES) {
			uint8_t t_buf[SHIELD_EMBED_TRAILER_BYTES];
			if (p_reader.read_exact_at(total - SHIELD_EMBED_TRAILER_BYTES, t_buf, sizeof(t_buf))) {
				ShieldEmbeddedTrailer trailer = ShieldEmbeddedTrailer::deserialize(t_buf);
				uint64_t want_tmagic = compute_trailer_magic(p_build.build_id, p_build.magic_mask);
				if (trailer.obfuscated_trailer_magic == want_tmagic &&
						trailer.archive_start_offset <= total - SHIELD_EMBED_TRAILER_BYTES - SHIELD_HEADER_TOTAL_BYTES) {
					r_base_offset = trailer.archive_start_offset;
					return true;
				}
			}
		}

		r_base_offset = p_explicit_offset;
		return false;
	}

	/// 挂载期一次性顺序读取扁平哈希树并自底向上完整校验至根，随后仅保留紧凑叶子摘要数组
	bool load_and_verify_merkle_tree(uint32_t p_total_leaves, uint8_t r_tree_tamper[32]) {
		memset(r_tree_tamper, 0, 32);
		uint32_t cap = ShieldPatchGuard::next_pow2_leaves(p_total_leaves);
		uint32_t total_nodes = 2u * cap - 1u;
		std::vector<uint8_t> flat_tree(size_t(total_nodes) * 32u);
		if (!read_rel(header.merkle_offset, flat_tree.data(), flat_tree.size())) {
			memset(r_tree_tamper, 0xEE, 32);
			return false;
		}

		auto node_ptr = [&](uint32_t idx) -> const uint8_t * {
			return flat_tree.data() + size_t(idx - 1u) * 32u;
		};

		for (uint32_t idx = cap - 1u; idx >= 1u; --idx) {
			uint8_t calc[32];
			hash_merkle_parent(node_ptr(2u * idx), node_ptr(2u * idx + 1u), calc);
			const uint8_t *stored = node_ptr(idx);
			for (int b = 0; b < 32; ++b) {
				r_tree_tamper[b] |= (calc[b] ^ stored[b]);
			}
		}

		const uint8_t *root_stored = node_ptr(1u);
		for (int b = 0; b < 32; ++b) {
			r_tree_tamper[b] |= (root_stored[b] ^ header.merkle_root[b]);
		}

		verified_leaf_hashes.resize(size_t(p_total_leaves) * 32u);
		memcpy(verified_leaf_hashes.data(), node_ptr(cap), verified_leaf_hashes.size());

		uint32_t any_diff = 0;
		for (int b = 0; b < 32; ++b) {
			any_diff |= r_tree_tamper[b];
		}
		return any_diff == 0;
	}

public:
	~ShieldArchiveContainer() {
		crypto::secure_zero(master_material, sizeof(master_material));
		crypto::secure_zero(header_tamper, sizeof(header_tamper));
	}

	/// 启用或关闭 VFS 挂载与读页主链路的运行期反调试、注入与跳板自检
	void set_runtime_integrity_enabled(bool p_enabled) { runtime_integrity_enabled = p_enabled; }

	/// 注入离线验证用的模拟篡改标志位以测试无分支密钥流污染响应
	void set_simulated_tamper_flags(uint32_t p_flags) { simulated_tamper_flags = p_flags; }

	/// 为指定运行期核心入口函数采集代码页摘要基线供后续周期性核验
	void bind_prologue_baseline(const void *p_fn_addr) {
		bound_prologue_fn = p_fn_addr;
		bound_prologue_baseline.capture_function(p_fn_addr);
	}

	/// 基于抽象读取器完成归档定位、哈希树整块校验与连续有序索引装载
	ShieldMountStatus open_from_reader(
			std::shared_ptr<IShieldRawReader> p_reader,
			uint64_t p_explicit_offset,
			const crypto::BuildPolymorphicMaterial &p_build,
			const uint8_t p_verify_pubkey[32],
			bool p_is_base_pack,
			uint64_t p_min_sequence,
			bool p_allow_tampered_mount_for_poison_mode = false,
			bool p_allow_equal_sequence = false) {
		if (!p_reader || p_reader->total_size() < SHIELD_HEADER_TOTAL_BYTES) {
			return ShieldMountStatus::ERR_IO_READ;
		}
		reader = std::move(p_reader);
		// 魔数与内嵌尾标均未命中时说明目标并非加密归档，须立即拒绝以放行引擎回退探测同级 .pck
		if (!resolve_archive_offset(*reader, p_build, p_explicit_offset, base_offset)) {
			return ShieldMountStatus::ERR_FORMAT_MAGIC;
		}

		uint8_t raw_hdr[SHIELD_HEADER_TOTAL_BYTES];
		if (!read_rel(0, raw_hdr, sizeof(raw_hdr))) {
			return ShieldMountStatus::ERR_IO_READ;
		}
		header = ShieldArchiveHeader::deserialize(raw_hdr);

		ShieldMountStatus policy_status = ShieldPatchGuard::validate_header_policy(
				header, raw_hdr, p_build, p_verify_pubkey, p_is_base_pack, p_min_sequence, header_tamper, p_allow_equal_sequence);
		if (policy_status != ShieldMountStatus::OK && !p_allow_tampered_mount_for_poison_mode) {
			return policy_status;
		}

		uint32_t total_leaves = 1u + header.total_page_count;
		uint8_t tree_tamper[32];
		bool tree_ok = load_and_verify_merkle_tree(total_leaves, tree_tamper);
		for (int i = 0; i < 32; ++i) {
			header_tamper[i] ^= tree_tamper[i];
		}
		if (!tree_ok && !p_allow_tampered_mount_for_poison_mode) {
			return ShieldMountStatus::ERR_INDEX_CORRUPT;
		}

		if (runtime_integrity_enabled || simulated_tamper_flags != 0u) {
			uint8_t rt_tamper[32];
			sample_runtime_integrity_mask(rt_tamper);
			for (int i = 0; i < 32; ++i) {
				header_tamper[i] ^= rt_tamper[i];
			}
			crypto::secure_zero(rt_tamper, sizeof(rt_tamper));
		}

		crypto::evaluate_embedded_whitebox(header.target_build_id, header.patch_sequence, master_material);

		size_t index_plain_len = size_t(header.asset_count) * SHIELD_ASSET_RECORD_BYTES;
		size_t index_blob_len = index_plain_len + SHIELD_TAG_SIZE;
		std::vector<uint8_t> index_blob(index_blob_len);
		if (!read_rel(header.index_offset, index_blob.data(), index_blob_len)) {
			return ShieldMountStatus::ERR_IO_READ;
		}

		uint8_t leaf0_tamper[32];
		verify_leaf_against_pinned(0u, index_blob.data(), index_blob.size(), leaf0_tamper);

		uint8_t combined_tamper[32];
		for (int i = 0; i < 32; ++i) {
			combined_tamper[i] = header_tamper[i] ^ leaf0_tamper[i];
		}

		uint8_t idx_key[32], idx_nonce[12];
		crypto::derive_index_key_and_nonce(
				master_material,
				header.target_build_id,
				header.patch_sequence,
				header.obfuscated_magic,
				combined_tamper,
				idx_key,
				idx_nonce);

		std::vector<uint8_t> index_plain(index_plain_len);
		uint8_t idx_aad[16];
		crypto::store_le64(idx_aad + 0, header.target_build_id);
		crypto::store_le64(idx_aad + 8, header.patch_sequence);

		uint32_t idx_diff = crypto::aead_chacha20_poly1305_decrypt_branchless(
				idx_key,
				idx_nonce,
				idx_aad, sizeof(idx_aad),
				index_blob.data(), index_plain_len,
				index_blob.data() + index_plain_len,
				index_plain.data());

		crypto::secure_zero(idx_key, sizeof(idx_key));
		crypto::secure_zero(idx_nonce, sizeof(idx_nonce));

		uint32_t merkle_failed = 0;
		for (int i = 0; i < 32; ++i) {
			merkle_failed |= leaf0_tamper[i];
		}
		if ((idx_diff != 0 || merkle_failed != 0) && !p_allow_tampered_mount_for_poison_mode) {
			crypto::secure_zero(index_plain.data(), index_plain.size());
			return ShieldMountStatus::ERR_INDEX_CORRUPT;
		}

		sorted_records.resize(header.asset_count);
		for (uint32_t i = 0; i < header.asset_count; ++i) {
			sorted_records[i] = ShieldAssetRecord::deserialize(index_plain.data() + size_t(i) * SHIELD_ASSET_RECORD_BYTES);
		}
		// 保持按 path_hash 有序存储以利用二分查找消除哈希桶节点内存碎片
		std::sort(sorted_records.begin(), sorted_records.end(), [](const ShieldAssetRecord &a, const ShieldAssetRecord &b) {
			return a.path_hash < b.path_hash;
		});
		crypto::secure_zero(index_plain.data(), index_plain.size());
		return ShieldMountStatus::OK;
	}

	/// 通过本地文件路径打开并校验归档包，自动支持 UTF-8 多语言路径与可执行文件内嵌归档
	ShieldMountStatus open_and_verify(
			const std::string &p_file_path,
			const crypto::BuildPolymorphicMaterial &p_build,
			const uint8_t p_verify_pubkey[32],
			bool p_is_base_pack,
			uint64_t p_min_sequence,
			bool p_allow_tampered_mount_for_poison_mode = false,
			uint64_t p_explicit_offset = 0,
			bool p_allow_equal_sequence = false) {
		auto os_reader = std::make_shared<NativeOsRawReader>();
		if (!os_reader->open_utf8(p_file_path)) {
			return ShieldMountStatus::ERR_IO_READ;
		}
		return open_from_reader(
				std::move(os_reader),
				p_explicit_offset,
				p_build,
				p_verify_pubkey,
				p_is_base_pack,
				p_min_sequence,
				p_allow_tampered_mount_for_poison_mode,
				p_allow_equal_sequence);
	}

	/// 将新读入的磁盘密文页实时计算叶子哈希并与挂载期已验签的内存叶子基准比对，实现零额外磁盘读取防篡改
	uint32_t verify_leaf_against_pinned(
			uint32_t p_leaf_index,
			const uint8_t *p_cipher_and_tag,
			size_t p_blob_len,
			uint8_t r_merkle_tamper[32]) const {
		uint8_t cur[32];
		hash_merkle_leaf(p_leaf_index, p_cipher_and_tag, p_blob_len, cur);

		size_t base = size_t(p_leaf_index) * 32u;
		if (base + 32u > verified_leaf_hashes.size()) {
			memset(r_merkle_tamper, 0xFF, 32);
			return 0xFFu;
		}
		const uint8_t *pinned = verified_leaf_hashes.data() + base;
		uint32_t diff = 0;
		for (int i = 0; i < 32; ++i) {
			r_merkle_tamper[i] = cur[i] ^ pinned[i];
			diff |= uint32_t(r_merkle_tamper[i]);
		}
		return diff;
	}

	/// 单次底层读取完成密文页加载、内存叶子摘要比对、无分支认证解密及内联脚本净化
	bool decrypt_single_page(
			const ShieldAssetRecord &p_rec,
			uint32_t p_asset_page_idx,
			uint8_t *r_page_plain,
			size_t &r_plain_len,
			uint32_t &r_integrity_diff,
			const uint8_t *p_session_tamper = nullptr) const {
		r_integrity_diff = 0;
		if (p_rec.plain_size == 0) {
			r_plain_len = 0;
			return true;
		}
		uint64_t page_byte_start = uint64_t(p_asset_page_idx) * SHIELD_PAGE_SIZE;
		if (page_byte_start >= p_rec.plain_size) {
			return false;
		}
		uint64_t rem = p_rec.plain_size - page_byte_start;
		size_t plain_len = rem > SHIELD_PAGE_SIZE ? SHIELD_PAGE_SIZE : size_t(rem);
		size_t disk_blob_len = plain_len + SHIELD_TAG_SIZE;
		uint64_t rel_offset = header.pages_offset + p_rec.data_offset + uint64_t(p_asset_page_idx) * SHIELD_CIPHER_PAGE_STRIDE;

		uint8_t cipher_blob[SHIELD_CIPHER_PAGE_STRIDE];
		if (!read_rel(rel_offset, cipher_blob, disk_blob_len)) {
			return false;
		}

		uint32_t global_page_idx = p_rec.first_page_index + p_asset_page_idx;
		uint32_t merkle_leaf_idx = 1u + global_page_idx;
		uint8_t merkle_tamper[32];
		uint32_t merkle_diff = verify_leaf_against_pinned(merkle_leaf_idx, cipher_blob, disk_blob_len, merkle_tamper);

		uint8_t page_tamper[32];
		for (int i = 0; i < 32; ++i) {
			page_tamper[i] = header_tamper[i] ^ merkle_tamper[i];
		}
		if (p_session_tamper) {
			for (int i = 0; i < 32; ++i) {
				page_tamper[i] ^= p_session_tamper[i];
			}
		}
		++page_read_counter;
		if (simulated_tamper_flags != 0u || (runtime_integrity_enabled && (page_read_counter & 31u) == 0u)) {
			uint8_t rt_tamper[32];
			sample_runtime_integrity_mask(rt_tamper);
			for (int i = 0; i < 32; ++i) {
				page_tamper[i] ^= rt_tamper[i];
			}
			crypto::secure_zero(rt_tamper, sizeof(rt_tamper));
		}

		uint8_t page_key[32], page_nonce[12], aad[16];
		crypto::derive_asset_page_key_and_nonce(
				master_material, p_rec.data_offset, p_rec.asset_salt, global_page_idx, page_tamper, page_key, page_nonce);
		crypto::format_page_aad(p_rec.data_offset, global_page_idx, uint32_t(plain_len), aad);

		uint32_t aead_diff = crypto::aead_chacha20_poly1305_decrypt_branchless(
				page_key,
				page_nonce,
				aad, sizeof(aad),
				cipher_blob, plain_len,
				cipher_blob + plain_len,
				r_page_plain);

		if ((header.permission_flags & SHIELD_PERM_BASE_ARCHIVE) == 0 &&
				(p_rec.asset_flags & SHIELD_ASSET_TEXT_RESOURCE) != 0 &&
				(header.permission_flags & SHIELD_PERM_ALLOW_SCENES_WITH_INLINE_CODE) == 0) {
			if (ShieldPatchGuard::contains_forbidden_inline_script(r_page_plain, plain_len)) {
				// 外部补丁场景检出寄生内联脚本时立即静默损毁明文缓冲
				memset(r_page_plain, 0, plain_len);
				aead_diff |= 0xFFu;
			}
		}

		crypto::secure_zero(cipher_blob, sizeof(cipher_blob));
		crypto::secure_zero(page_key, sizeof(page_key));
		crypto::secure_zero(page_nonce, sizeof(page_nonce));
		crypto::secure_zero(page_tamper, sizeof(page_tamper));

		r_plain_len = plain_len;
		r_integrity_diff = merkle_diff | aead_diff;
		return true;
	}

	const ShieldArchiveHeader &get_header() const { return header; }
	const std::vector<ShieldAssetRecord> &get_records() const { return sorted_records; }

	/// 基于二分查找在连续有序索引中定位目标散列记录
	const ShieldAssetRecord *find_record(uint64_t p_path_hash) const {
		auto it = std::lower_bound(
				sorted_records.begin(),
				sorted_records.end(),
				p_path_hash,
				[](const ShieldAssetRecord &rec, uint64_t h) { return rec.path_hash < h; });
		return (it != sorted_records.end() && it->path_hash == p_path_hash) ? &(*it) : nullptr;
	}
};

/// 面向单个虚拟资产的流式读取句柄，仅驻留单一 16KB 活动明文页并在析构时强制清零
class ShieldStreamHandle {
	const ShieldArchiveContainer *container = nullptr;
	ShieldAssetRecord record{};
	uint64_t cursor = 0;
	mutable uint8_t page_cache[SHIELD_PAGE_SIZE] = {};
	mutable size_t cached_page_len = 0;
	mutable uint32_t cached_page_id = UINT32_MAX;
	mutable uint32_t cumulative_integrity_diff = 0;
	uint8_t session_tamper[32] = {};
	bool has_session_tamper = false;
	uint8_t *wipe_observer_ptr = nullptr;
	size_t wipe_observer_len = 0;

	/// 按需切换并解密目标页，换入前先行擦除旧页残留明文
	bool ensure_page_loaded(uint32_t p_page_id) const {
		if (cached_page_id == p_page_id) {
			return true;
		}
		if (cached_page_id != UINT32_MAX) {
			// 载入新页前先擦除上一活动页明文以保证单句柄内存驻留不超过 16KB
			crypto::secure_zero(page_cache, sizeof(page_cache));
		}
		size_t plain_len = 0;
		uint32_t diff = 0;
		const uint8_t *sess_ptr = has_session_tamper ? session_tamper : nullptr;
		if (!container->decrypt_single_page(record, p_page_id, page_cache, plain_len, diff, sess_ptr)) {
			cached_page_id = UINT32_MAX;
			cached_page_len = 0;
			return false;
		}
		cached_page_id = p_page_id;
		cached_page_len = plain_len;
		cumulative_integrity_diff |= diff;
		return true;
	}

public:
	ShieldStreamHandle(
			const ShieldArchiveContainer *p_container,
			const ShieldAssetRecord &p_record,
			const uint8_t *p_session_tamper = nullptr)
			: container(p_container), record(p_record) {
		if (p_session_tamper) {
			memcpy(session_tamper, p_session_tamper, sizeof(session_tamper));
			has_session_tamper = true;
		}
	}

	void attach_wipe_observer(uint8_t *r_mirror, size_t p_cap) {
		wipe_observer_ptr = r_mirror;
		wipe_observer_len = p_cap < SHIELD_PAGE_SIZE ? p_cap : SHIELD_PAGE_SIZE;
	}

	~ShieldStreamHandle() {
		// 文件读取器释放瞬间强制擦除驻留明文页与会话污染掩码，阻断堆内存残留扫描
		crypto::secure_zero(page_cache, sizeof(page_cache));
		crypto::secure_zero(session_tamper, sizeof(session_tamper));
		if (wipe_observer_ptr && wipe_observer_len > 0) {
			memcpy(wipe_observer_ptr, page_cache, wipe_observer_len);
		}
	}

	uint64_t get_length() const { return record.plain_size; }
	uint64_t get_position() const { return cursor; }
	uint32_t get_integrity_diff() const { return cumulative_integrity_diff; }

	/// 移动虚拟文件读取游标至指定明文字节偏移
	void seek(uint64_t p_pos) {
		cursor = p_pos > record.plain_size ? record.plain_size : p_pos;
	}

	/// 从当前游标起跨页连续读取解密后的明文字节流并推进游标
	size_t read_bytes(uint8_t *r_dst, size_t p_len) {
		if (!r_dst || p_len == 0 || cursor >= record.plain_size) {
			return 0;
		}
		uint64_t avail = record.plain_size - cursor;
		size_t to_read = p_len > avail ? size_t(avail) : p_len;
		size_t copied = 0;

		while (copied < to_read) {
			uint32_t page_id = uint32_t(cursor / SHIELD_PAGE_SIZE);
			size_t page_off = size_t(cursor % SHIELD_PAGE_SIZE);
			if (!ensure_page_loaded(page_id) || page_off >= cached_page_len) {
				break;
			}
			if (wipe_observer_ptr && wipe_observer_len > 0) {
				memcpy(wipe_observer_ptr, page_cache, wipe_observer_len);
			}
			size_t chunk = cached_page_len - page_off;
			size_t rem = to_read - copied;
			if (chunk > rem) {
				chunk = rem;
			}
			memcpy(r_dst + copied, page_cache + page_off, chunk);
			copied += chunk;
			cursor += chunk;
		}
		return copied;
	}
};

} // namespace shield::vfs

#if defined(GODOT_MODULE) && __has_include("core/io/file_access.h")
#include "core/io/file_access.h"
#include "core/os/mutex.h"

namespace shield::vfs {

/// 桥接引擎原生 FileAccess 后端，无缝兼容 Android APK 资产包、iOS 应用包与网页虚拟文件系统
class GodotBackendRawReader final : public IShieldRawReader {
	mutable Mutex io_mutex;
	mutable Ref<FileAccess> fa;
	uint64_t len = 0;

public:
	bool open_godot_path(const String &p_path) {
		fa = FileAccess::open(p_path, FileAccess::READ | FileAccess::SKIP_PACK);
		if (fa.is_null()) {
			return false;
		}
		len = fa->get_length();
		return true;
	}

	uint64_t total_size() const override { return len; }

	bool read_exact_at(uint64_t p_abs_offset, uint8_t *r_dst, size_t p_len) const override {
		if (p_len == 0) {
			return true;
		}
		MutexLock lock(io_mutex);
		if (fa.is_null() || p_abs_offset > len || p_len > len - p_abs_offset) {
			return false;
		}
		fa->seek(p_abs_offset);
		return fa->get_buffer(r_dst, uint64_t(p_len)) == uint64_t(p_len);
	}
};

class ShieldFileAccess : public FileAccess {
	std::unique_ptr<ShieldStreamHandle> stream;
	String virtual_path;

protected:
	virtual Error open_internal(const String &p_path, int p_mode_flags) override { return ERR_UNAVAILABLE; }
	virtual uint64_t _get_modified_time(const String &p_file) override { return 0; }
	virtual uint64_t _get_access_time(const String &p_file) override { return 0; }
	virtual int64_t _get_size(const String &p_file) override { return -1; }
	virtual BitField<FileAccess::UnixPermissionFlags> _get_unix_permissions(const String &p_file) override { return 0; }
	virtual Error _set_unix_permissions(const String &p_file, BitField<FileAccess::UnixPermissionFlags> p_permissions) override { return ERR_UNAVAILABLE; }
	virtual bool _get_hidden_attribute(const String &p_file) override { return false; }
	virtual Error _set_hidden_attribute(const String &p_file, bool p_hidden) override { return ERR_UNAVAILABLE; }
	virtual bool _get_read_only_attribute(const String &p_file) override { return false; }
	virtual Error _set_read_only_attribute(const String &p_file, bool p_ro) override { return ERR_UNAVAILABLE; }

public:
	ShieldFileAccess(std::unique_ptr<ShieldStreamHandle> p_stream, const String &p_path)
			: stream(std::move(p_stream)), virtual_path(p_path) {}

	virtual bool is_open() const override { return stream != nullptr; }
	virtual String get_path() const override { return virtual_path; }
	virtual String get_path_absolute() const override { return virtual_path; }
	virtual void seek(uint64_t p_position) override {
		if (stream) {
			stream->seek(p_position);
		}
	}
	virtual void seek_end(int64_t p_position = 0) override {
		if (!stream) {
			return;
		}
		int64_t target = int64_t(stream->get_length()) + p_position;
		stream->seek(target < 0 ? 0ULL : uint64_t(target));
	}
	virtual uint64_t get_position() const override { return stream ? stream->get_position() : 0; }
	virtual uint64_t get_length() const override { return stream ? stream->get_length() : 0; }
	virtual bool eof_reached() const override { return !stream || stream->get_position() >= stream->get_length(); }
	virtual uint64_t get_buffer(uint8_t *p_dst, uint64_t p_length) const override {
		return stream ? uint64_t(stream->read_bytes(p_dst, size_t(p_length))) : 0ULL;
	}
	virtual Error get_error() const override { return eof_reached() ? ERR_FILE_EOF : OK; }
	virtual Error resize(int64_t p_length) override { return ERR_UNAVAILABLE; }
	virtual void flush() override {}
	virtual bool store_buffer(const uint8_t *p_src, uint64_t p_length) override { return false; }
	virtual bool file_exists(const String &p_name) override { return false; }
	virtual void close() override { stream.reset(); }
};

} // namespace shield::vfs
#endif
