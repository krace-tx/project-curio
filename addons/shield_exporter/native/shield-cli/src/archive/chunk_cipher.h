#pragma once

#include "../../../godot-module/shield/crypto/chacha20_poly1305.h"
#include "../../../godot-module/shield/crypto/whitebox_kdf.h"
#include "../../../godot-module/shield/vfs/shield_format.h"
#include "../config/key_store.h"
#include "path_index.h"
#include <algorithm>
#include <array>
#include <atomic>
#include <fstream>
#include <thread>
#include <unordered_map>
#include <vector>

namespace shield::cli {

/// 内存态资产索引记录集、去重连续密文页池与对应哈希树叶子摘要集合
struct EncryptedAssetArena {
	std::vector<vfs::ShieldAssetRecord> records;
	std::vector<uint8_t> cipher_arena;
	std::vector<std::array<uint8_t, 32>> page_leaf_hashes;
	uint32_t total_pages = 0;
};

/// 执行物理资产去重、单次连续内存预分配与多核并行分页认证加密
inline bool encrypt_staged_assets(
		const std::vector<StagedAsset> &p_staged,
		const uint8_t p_master_material[32],
		EncryptedAssetArena &r_out,
		std::string &r_error) {
	r_out = EncryptedAssetArena{};
	if (p_staged.empty()) {
		return true;
	}

	struct UniquePayloadTask {
		const StagedAsset *rep = nullptr;
		uint64_t plain_size = 0;
		uint64_t data_offset = 0;
		uint32_t first_page_index = 0;
		uint32_t page_count = 0;
		uint8_t asset_salt[16] = {};
	};

	std::vector<UniquePayloadTask> unique_tasks;
	unique_tasks.reserve(p_staged.size());
	std::unordered_map<std::string, size_t> disk_dedup_map;
	std::vector<size_t> staged_to_unique(p_staged.size(), 0);

	uint64_t total_cipher_bytes = 0;
	uint32_t running_pages = 0;

	for (size_t i = 0; i < p_staged.size(); ++i) {
		const StagedAsset &sa = p_staged[i];
		if (!sa.override_bytes.has_value() && !sa.disk_path.empty()) {
			std::string canonical_disk = sa.disk_path.lexically_normal().string();
			auto dup_it = disk_dedup_map.find(canonical_disk);
			if (dup_it != disk_dedup_map.end()) {
				// 指向同一物理导入文件的虚拟路径复用同一份加密数据页，彻底消除重复密文膨胀
				staged_to_unique[i] = dup_it->second;
				continue;
			}
			disk_dedup_map[canonical_disk] = unique_tasks.size();
		}

		uint64_t psize = 0;
		if (sa.override_bytes.has_value()) {
			psize = uint64_t(sa.override_bytes->size());
		} else {
			std::error_code ec;
			uintmax_t fsz = std::filesystem::file_size(sa.disk_path, ec);
			if (ec) {
				r_error = "读取文件长度失败: " + sa.disk_path.string();
				return false;
			}
			psize = uint64_t(fsz);
		}

		uint32_t pcount = psize == 0 ? 0u : uint32_t((psize + vfs::SHIELD_PAGE_SIZE - 1u) / vfs::SHIELD_PAGE_SIZE);
		uint64_t cbytes = psize + uint64_t(pcount) * vfs::SHIELD_TAG_SIZE;

		UniquePayloadTask task{};
		task.rep = &sa;
		task.plain_size = psize;
		task.data_offset = total_cipher_bytes;
		task.first_page_index = running_pages;
		task.page_count = pcount;
		if (!os_random_bytes(task.asset_salt, sizeof(task.asset_salt))) {
			r_error = "生成资产随机盐失败";
			return false;
		}

		staged_to_unique[i] = unique_tasks.size();
		unique_tasks.push_back(task);
		total_cipher_bytes += cbytes;
		running_pages += pcount;
	}

	r_out.total_pages = running_pages;
	r_out.cipher_arena.resize(size_t(total_cipher_bytes));
	r_out.page_leaf_hashes.resize(size_t(running_pages));
	r_out.records.resize(p_staged.size());

	for (size_t i = 0; i < p_staged.size(); ++i) {
		const StagedAsset &sa = p_staged[i];
		const UniquePayloadTask &ut = unique_tasks[staged_to_unique[i]];
		vfs::ShieldAssetRecord rec{};
		rec.path_hash = sa.path_hash;
		rec.data_offset = ut.data_offset;
		rec.plain_size = ut.plain_size;
		rec.first_page_index = ut.first_page_index;
		rec.asset_flags = sa.asset_flags;
		memcpy(rec.asset_salt, ut.asset_salt, sizeof(rec.asset_salt));
		r_out.records[i] = rec;
	}

	std::atomic<size_t> next_task{ 0 };
	std::atomic<bool> failed{ false };
	std::string worker_err;

	unsigned hw = std::thread::hardware_concurrency();
	unsigned worker_count = std::min<unsigned>(8u, std::max<unsigned>(1u, hw));
	if (unique_tasks.size() < 32) {
		worker_count = 1u;
	}

	auto run_worker = [&]() {
		uint8_t zero_tamper[32] = {};
		std::vector<uint8_t> plain_buf(vfs::SHIELD_PAGE_SIZE);

		while (!failed.load(std::memory_order_relaxed)) {
			size_t tid = next_task.fetch_add(1, std::memory_order_relaxed);
			if (tid >= unique_tasks.size()) {
				break;
			}
			const UniquePayloadTask &ut = unique_tasks[tid];
			if (ut.plain_size == 0) {
				continue;
			}

			std::ifstream ifs;
			if (!ut.rep->override_bytes.has_value()) {
				ifs.open(ut.rep->disk_path, std::ios::binary);
				if (!ifs.is_open()) {
					failed.store(true, std::memory_order_relaxed);
					return;
				}
			}

			uint64_t remaining = ut.plain_size;
			uint64_t mem_cursor = 0;
			uint64_t arena_write_off = ut.data_offset;

			for (uint32_t page_i = 0; page_i < ut.page_count; ++page_i) {
				size_t chunk_len = remaining > vfs::SHIELD_PAGE_SIZE ? vfs::SHIELD_PAGE_SIZE : size_t(remaining);
				if (ut.rep->override_bytes.has_value()) {
					memcpy(plain_buf.data(), ut.rep->override_bytes->data() + mem_cursor, chunk_len);
					mem_cursor += chunk_len;
				} else if (!ifs.read(reinterpret_cast<char *>(plain_buf.data()), std::streamsize(chunk_len))) {
					failed.store(true, std::memory_order_relaxed);
					return;
				}

				uint32_t global_page_idx = ut.first_page_index + page_i;
				uint8_t page_key[32], page_nonce[12], aad[16];
				crypto::derive_asset_page_key_and_nonce(
						p_master_material,
						ut.data_offset,
						ut.asset_salt,
						global_page_idx,
						zero_tamper,
						page_key,
						page_nonce);
				crypto::format_page_aad(ut.data_offset, global_page_idx, uint32_t(chunk_len), aad);

				uint8_t *dst_cipher = r_out.cipher_arena.data() + arena_write_off;
				crypto::aead_chacha20_poly1305_encrypt(
						page_key,
						page_nonce,
						aad, sizeof(aad),
						plain_buf.data(), chunk_len,
						dst_cipher,
						dst_cipher + chunk_len);

				size_t blob_len = chunk_len + vfs::SHIELD_TAG_SIZE;
				vfs::hash_merkle_leaf(1u + global_page_idx, dst_cipher, blob_len, r_out.page_leaf_hashes[global_page_idx].data());

				crypto::secure_zero(page_key, sizeof(page_key));
				crypto::secure_zero(page_nonce, sizeof(page_nonce));

				arena_write_off += blob_len;
				remaining -= chunk_len;
			}
		}
		crypto::secure_zero(plain_buf.data(), plain_buf.size());
	};

	if (worker_count == 1u) {
		run_worker();
	} else {
		std::vector<std::thread> pool;
		pool.reserve(worker_count);
		for (unsigned w = 0; w < worker_count; ++w) {
			pool.emplace_back(run_worker);
		}
		for (auto &th : pool) {
			th.join();
		}
	}

	if (failed.load()) {
		r_error = "并行读取或加密待打包资产失败";
		return false;
	}
	return true;
}

} // namespace shield::cli
