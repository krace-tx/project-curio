#pragma once

#include "../../../godot-module/shield/crypto/ed25519_verify.h"
#include "../../../godot-module/shield/crypto/sha2.h"
#include "../../../godot-module/shield/vfs/shield_pack_source.h"
#include "../codegen/whitebox_gen.h"
#include "../config/policy_config.h"
#include "../frontend/export_ignore.h"
#include "../passes/pipeline_driver.h"
#include "chunk_cipher.h"
#include "merkle_tree.h"
#include <fstream>
#include <iomanip>
#include <sstream>
#include <string>
#include <vector>

namespace shield::cli {

/// 离线封包输入输出路径、序列号、代码变换策略与热更沙盒授权开关配置
struct PackOptions {
	std::filesystem::path input_dir;
	std::filesystem::path output_archive;
	std::string ignore_file_path;
	std::string policy_file_path;
	std::filesystem::path lexicon_dir;
	std::string map_output_path;
	bool run_code_passes = false;
	uint64_t patch_sequence = 0;
	bool allow_scripts_in_patch = false;
	bool allow_inline_code_in_scenes = false;
};

struct ArchiveWriteMeta {
	uint32_t asset_count = 0;
	uint32_t page_count = 0;
	uint64_t byte_size = 0;
	std::string sha256_hex;
};

inline std::string bytes_to_hex_lower(const uint8_t *p_data, size_t p_len) {
	static constexpr char HEX[] = "0123456789abcdef";
	std::string out;
	out.reserve(p_len * 2u);
	for (size_t i = 0; i < p_len; ++i) {
		out.push_back(HEX[(p_data[i] >> 4) & 0x0Fu]);
		out.push_back(HEX[p_data[i] & 0x0Fu]);
	}
	return out;
}

/// 将已整理完毕的资产切片执行分页认证加密、Merkle 建树、Ed25519 头部签名并写出到磁盘，同时返回完整 SHA-256 与字节长度
inline bool write_signed_archive_from_staged(
		const ShieldKeyBundle &p_bundle,
		const std::vector<StagedAsset> &p_staged,
		uint64_t p_patch_sequence,
		uint32_t p_permission_flags,
		const std::filesystem::path &p_output_archive,
		ArchiveWriteMeta &r_meta,
		std::string &r_error) {
	r_meta = ArchiveWriteMeta{};
	crypto::BuildPolymorphicMaterial mat = p_bundle.derive_polymorphic_material();

	std::vector<StagedAsset> sorted_staged = p_staged;
	std::sort(sorted_staged.begin(), sorted_staged.end(), [](const StagedAsset &a, const StagedAsset &b) {
		return a.path_hash < b.path_hash;
	});

	uint8_t master_material[32];
	evaluate_bundle_master_material(p_bundle, mat.build_id, p_patch_sequence, master_material);

	EncryptedAssetArena arena;
	if (!encrypt_staged_assets(sorted_staged, master_material, arena, r_error)) {
		crypto::secure_zero(master_material, sizeof(master_material));
		return false;
	}

	uint64_t obfuscated_magic = vfs::compute_expected_magic(mat.build_id, mat.magic_mask);

	std::vector<uint8_t> index_plain(arena.records.size() * vfs::SHIELD_ASSET_RECORD_BYTES);
	for (size_t i = 0; i < arena.records.size(); ++i) {
		arena.records[i].serialize(index_plain.data() + i * vfs::SHIELD_ASSET_RECORD_BYTES);
	}

	uint8_t zero_tamper[32] = {};
	uint8_t idx_key[32], idx_nonce[12], idx_aad[16];
	crypto::derive_index_key_and_nonce(
			master_material,
			mat.build_id,
			p_patch_sequence,
			obfuscated_magic,
			zero_tamper,
			idx_key,
			idx_nonce);
	crypto::store_le64(idx_aad + 0, mat.build_id);
	crypto::store_le64(idx_aad + 8, p_patch_sequence);

	std::vector<uint8_t> index_cipher(index_plain.size() + vfs::SHIELD_TAG_SIZE);
	crypto::aead_chacha20_poly1305_encrypt(
			idx_key,
			idx_nonce,
			idx_aad, sizeof(idx_aad),
			index_plain.data(), index_plain.size(),
			index_cipher.data(),
			index_cipher.data() + index_plain.size());

	crypto::secure_zero(master_material, sizeof(master_material));
	crypto::secure_zero(idx_key, sizeof(idx_key));
	crypto::secure_zero(idx_nonce, sizeof(idx_nonce));
	crypto::secure_zero(index_plain.data(), index_plain.size());

	std::vector<std::array<uint8_t, 32>> all_leaves;
	all_leaves.reserve(1u + arena.page_leaf_hashes.size());

	// 将加密索引表置于第 0 号叶子纳入同一哈希树根以防篡改资产元数据
	std::array<uint8_t, 32> leaf0_hash{};
	vfs::hash_merkle_leaf(0u, index_cipher.data(), index_cipher.size(), leaf0_hash.data());
	all_leaves.push_back(leaf0_hash);
	all_leaves.insert(all_leaves.end(), arena.page_leaf_hashes.begin(), arena.page_leaf_hashes.end());

	MerkleTreeBuilder merkle;
	merkle.build_from_leaf_hashes(all_leaves);
	std::vector<uint8_t> flat_merkle = merkle.serialize_flat_tree();

	vfs::ShieldArchiveHeader hdr{};
	hdr.obfuscated_magic = obfuscated_magic;
	hdr.format_version = vfs::SHIELD_FORMAT_VERSION;
	hdr.permission_flags = p_permission_flags;
	hdr.target_build_id = mat.build_id;
	hdr.patch_sequence = p_patch_sequence;
	hdr.asset_count = uint32_t(arena.records.size());
	hdr.total_page_count = arena.total_pages;
	hdr.index_offset = vfs::SHIELD_HEADER_TOTAL_BYTES;
	hdr.merkle_offset = hdr.index_offset + index_cipher.size();
	hdr.pages_offset = hdr.merkle_offset + flat_merkle.size();
	memcpy(hdr.merkle_root, merkle.get_root(), 32);

	uint8_t raw_hdr[vfs::SHIELD_HEADER_TOTAL_BYTES] = {};
	hdr.serialize(raw_hdr);
	crypto::ed25519_sign(
			p_bundle.ed25519_seed,
			p_bundle.ed25519_pubkey,
			raw_hdr,
			vfs::SHIELD_HEADER_SIGNED_BYTES,
			hdr.ed25519_sig);
	hdr.serialize(raw_hdr);

	std::vector<uint8_t> full_blob;
	full_blob.reserve(sizeof(raw_hdr) + index_cipher.size() + flat_merkle.size() + arena.cipher_arena.size());
	full_blob.insert(full_blob.end(), raw_hdr, raw_hdr + sizeof(raw_hdr));
	full_blob.insert(full_blob.end(), index_cipher.begin(), index_cipher.end());
	full_blob.insert(full_blob.end(), flat_merkle.begin(), flat_merkle.end());
	full_blob.insert(full_blob.end(), arena.cipher_arena.begin(), arena.cipher_arena.end());

	uint8_t sha_digest[32];
	crypto::sha256(full_blob.data(), full_blob.size(), sha_digest);

	if (p_output_archive.has_parent_path()) {
		std::filesystem::create_directories(p_output_archive.parent_path());
	}
	std::ofstream ofs(p_output_archive, std::ios::binary | std::ios::trunc);
	if (!ofs.is_open()) {
		r_error = "无法写入输出归档: " + p_output_archive.string();
		return false;
	}
	if (!full_blob.empty()) {
		ofs.write(reinterpret_cast<const char *>(full_blob.data()), std::streamsize(full_blob.size()));
	}
	if (!ofs.good()) {
		r_error = "写入归档字节流失败";
		return false;
	}

	r_meta.asset_count = hdr.asset_count;
	r_meta.page_count = hdr.total_page_count;
	r_meta.byte_size = uint64_t(full_blob.size());
	r_meta.sha256_hex = bytes_to_hex_lower(sha_digest, sizeof(sha_digest));
	return true;
}

/// 串联路径扫描、可选反 AI 四趟代码变换、分页加密、构建全包哈希树及包头签名落盘全流程
inline bool build_and_sign_archive(
		const ShieldKeyBundle &p_bundle,
		const PackOptions &p_opts,
		uint32_t &r_packed_assets,
		uint32_t &r_packed_pages,
		PipelineStats &r_pass_stats,
		std::string &r_error) {
	crypto::BuildPolymorphicMaterial mat = p_bundle.derive_polymorphic_material();

	ExportIgnoreFilter ignore_filter;
	const ExportIgnoreFilter *filter_ptr = nullptr;
	if (!p_opts.ignore_file_path.empty()) {
		ignore_filter.load_file(p_opts.ignore_file_path);
		filter_ptr = &ignore_filter;
	} else if (std::filesystem::exists(p_opts.input_dir / ".exportignore")) {
		ignore_filter.load_file((p_opts.input_dir / ".exportignore").string());
		filter_ptr = &ignore_filter;
	}

	std::vector<StagedAsset> staged;
	if (!scan_directory_index(p_opts.input_dir, mat.sip_k0, mat.sip_k1, staged, r_error, filter_ptr)) {
		return false;
	}

	r_pass_stats = PipelineStats{};
	if (p_opts.run_code_passes) {
		ShieldPolicyConfig policy;
		if (!p_opts.policy_file_path.empty()) {
			policy.load_from_toml(p_opts.policy_file_path);
		}
		if (!ShieldPassPipeline::run_on_staged_assets(
					p_bundle,
					policy,
					p_opts.lexicon_dir,
					p_opts.map_output_path,
					staged,
					r_pass_stats,
					r_error,
					p_opts.input_dir)) {
			return false;
		}
	}

	uint32_t perms = vfs::SHIELD_PERM_ASSETS_ONLY;
	if (p_opts.patch_sequence == 0) {
		perms |= vfs::SHIELD_PERM_BASE_ARCHIVE | vfs::SHIELD_PERM_ALLOW_SCRIPTS | vfs::SHIELD_PERM_ALLOW_SCENES_WITH_INLINE_CODE;
	} else {
		if (p_opts.allow_scripts_in_patch) {
			perms |= vfs::SHIELD_PERM_ALLOW_SCRIPTS;
		}
		if (p_opts.allow_inline_code_in_scenes) {
			perms |= vfs::SHIELD_PERM_ALLOW_SCENES_WITH_INLINE_CODE;
		}
	}

	ArchiveWriteMeta meta{};
	if (!write_signed_archive_from_staged(p_bundle, staged, p_opts.patch_sequence, perms, p_opts.output_archive, meta, r_error)) {
		return false;
	}
	r_packed_assets = meta.asset_count;
	r_packed_pages = meta.page_count;
	return true;
}

} // namespace shield::cli
