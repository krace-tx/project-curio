// 纯防御性密码学向量、静态特征审计、运行时完整性及防枚举综合验证套件
#include "archive/chunk_cipher.h"
#include "archive/merkle_tree.h"
#include "archive/pack_slicer.h"
#include "archive/path_index.h"
#include "codegen/bridge_name_gen.h"
#include "codegen/whitebox_gen.h"
#include "config/key_store.h"
#include "config/policy_config.h"
#include "crypto/chacha20_poly1305.h"
#include "crypto/ed25519_verify.h"
#include "crypto/obf_str.h"
#include "crypto/sha2.h"
#include "crypto/siphash_salted.h"
#include "crypto/whitebox_kdf.h"
#include "passes/pipeline_driver.h"
#include "runtime/shield_anti_debug.h"
#include "runtime/shield_integrity_guard.h"
#include "symbolicate/map_vault.h"
#include "vfs/shield_file_access.h"
#include "vfs/shield_format.h"
#include "vfs/shield_pack_source.h"
#include "vfs/shield_patch_guard.h"

#include <algorithm>
#include <array>
#include <cstdint>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <optional>
#include <sstream>
#include <string>
#include <string_view>
#include <vector>

namespace {

#define SHIELD_CHECK(p_cond) \
	do { \
		if (!(p_cond)) { \
			std::cerr << "[FAIL] " << __FILE__ << ":" << __LINE__ << " condition=" << #p_cond << "\n"; \
			return false; \
		} \
	} while (false)

std::vector<uint8_t> hex_to_bytes(std::string_view p_hex) {
	std::vector<uint8_t> out;
	out.reserve(p_hex.size() / 2u);
	auto nibble = [](char c) -> int {
		if (c >= '0' && c <= '9') return c - '0';
		if (c >= 'a' && c <= 'f') return c - 'a' + 10;
		if (c >= 'A' && c <= 'F') return c - 'A' + 10;
		return -1;
	};
	for (size_t i = 0; i + 1u < p_hex.size(); i += 2u) {
		int hi = nibble(p_hex[i]);
		int lo = nibble(p_hex[i + 1u]);
		if (hi >= 0 && lo >= 0) {
			out.push_back(uint8_t((hi << 4) | lo));
		}
	}
	return out;
}

bool read_bytes_disk(const std::filesystem::path &p_path, std::vector<uint8_t> &r_out) {
	std::ifstream ifs(p_path, std::ios::binary | std::ios::ate);
	if (!ifs.is_open()) {
		return false;
	}
	std::streamsize sz = ifs.tellg();
	if (sz < 0) {
		return false;
	}
	r_out.resize(size_t(sz));
	ifs.seekg(0, std::ios::beg);
	if (sz > 0 && !ifs.read(reinterpret_cast<char *>(r_out.data()), sz)) {
		return false;
	}
	return true;
}

bool write_bytes_disk(const std::filesystem::path &p_path, const std::vector<uint8_t> &p_data) {
	if (p_path.has_parent_path()) {
		std::filesystem::create_directories(p_path.parent_path());
	}
	std::ofstream ofs(p_path, std::ios::binary | std::ios::trunc);
	if (!ofs.is_open()) {
		return false;
	}
	if (!p_data.empty()) {
		ofs.write(reinterpret_cast<const char *>(p_data.data()), std::streamsize(p_data.size()));
	}
	return ofs.good();
}

size_t count_literal(const std::vector<uint8_t> &p_bytes, std::string_view p_lit) {
	if (p_lit.empty() || p_bytes.size() < p_lit.size()) {
		return 0u;
	}
	const uint8_t *first = reinterpret_cast<const uint8_t *>(p_lit.data());
	const uint8_t *last = first + p_lit.size();
	size_t hits = 0u;
	auto it = p_bytes.begin();
	while ((it = std::search(it, p_bytes.end(), first, last)) != p_bytes.end()) {
		++hits;
		it += std::ptrdiff_t(p_lit.size());
	}
	return hits;
}

struct SyntheticAssetSpec {
	std::string virtual_path;
	uint32_t asset_flags = shield::vfs::SHIELD_ASSET_GENERIC;
	std::vector<uint8_t> data;
};

struct SyntheticArchiveInfo {
	shield::vfs::ShieldArchiveHeader header{};
	shield::cli::EncryptedAssetArena arena{};
};

/// 仅利用运行态内嵌白盒求值接口打包测试归档，避免测试依赖外部私钥文件是否存在
bool build_embedded_test_archive(
		const std::filesystem::path &p_out_path,
		const shield::crypto::BuildPolymorphicMaterial &p_build,
		const uint8_t p_ed_seed[32],
		const uint8_t p_ed_pub[32],
		uint64_t p_patch_seq,
		uint32_t p_perm_flags,
		const std::vector<SyntheticAssetSpec> &p_specs,
		SyntheticArchiveInfo &r_info) {
	std::vector<shield::cli::StagedAsset> staged;
	staged.reserve(p_specs.size());
	for (const auto &spec : p_specs) {
		shield::cli::StagedAsset sa{};
		sa.virtual_path = spec.virtual_path;
		sa.path_hash = shield::crypto::hash_virtual_path(spec.virtual_path, p_build.sip_k0, p_build.sip_k1);
		sa.asset_flags = spec.asset_flags;
		sa.override_bytes = spec.data;
		staged.push_back(std::move(sa));
	}
	std::sort(staged.begin(), staged.end(), [](const auto &a, const auto &b) {
		return a.path_hash < b.path_hash;
	});

	uint8_t master_material[32];
	shield::crypto::evaluate_embedded_whitebox(p_build.build_id, p_patch_seq, master_material);

	std::string err;
	if (!shield::cli::encrypt_staged_assets(staged, master_material, r_info.arena, err)) {
		shield::crypto::secure_zero(master_material, sizeof(master_material));
		return false;
	}

	uint64_t magic = shield::vfs::compute_expected_magic(p_build.build_id, p_build.magic_mask);
	std::vector<uint8_t> index_plain(r_info.arena.records.size() * shield::vfs::SHIELD_ASSET_RECORD_BYTES);
	for (size_t i = 0; i < r_info.arena.records.size(); ++i) {
		r_info.arena.records[i].serialize(index_plain.data() + i * shield::vfs::SHIELD_ASSET_RECORD_BYTES);
	}

	uint8_t zero_tamper[32] = {};
	uint8_t idx_key[32], idx_nonce[12], idx_aad[16];
	shield::crypto::derive_index_key_and_nonce(
			master_material, p_build.build_id, p_patch_seq, magic, zero_tamper, idx_key, idx_nonce);
	shield::crypto::store_le64(idx_aad + 0, p_build.build_id);
	shield::crypto::store_le64(idx_aad + 8, p_patch_seq);

	std::vector<uint8_t> index_cipher(index_plain.size() + shield::vfs::SHIELD_TAG_SIZE);
	shield::crypto::aead_chacha20_poly1305_encrypt(
			idx_key, idx_nonce, idx_aad, sizeof(idx_aad),
			index_plain.data(), index_plain.size(),
			index_cipher.data(), index_cipher.data() + index_plain.size());
	shield::crypto::secure_zero(master_material, sizeof(master_material));
	shield::crypto::secure_zero(idx_key, sizeof(idx_key));
	shield::crypto::secure_zero(idx_nonce, sizeof(idx_nonce));
	shield::crypto::secure_zero(index_plain.data(), index_plain.size());

	std::vector<std::array<uint8_t, 32>> leaves;
	leaves.reserve(1u + r_info.arena.page_leaf_hashes.size());
	std::array<uint8_t, 32> leaf0{};
	shield::vfs::hash_merkle_leaf(0u, index_cipher.data(), index_cipher.size(), leaf0.data());
	leaves.push_back(leaf0);
	leaves.insert(leaves.end(), r_info.arena.page_leaf_hashes.begin(), r_info.arena.page_leaf_hashes.end());

	shield::cli::MerkleTreeBuilder merkle;
	merkle.build_from_leaf_hashes(leaves);
	std::vector<uint8_t> flat_merkle = merkle.serialize_flat_tree();

	shield::vfs::ShieldArchiveHeader &hdr = r_info.header;
	hdr = {};
	hdr.obfuscated_magic = magic;
	hdr.format_version = shield::vfs::SHIELD_FORMAT_VERSION;
	hdr.permission_flags = p_perm_flags;
	hdr.target_build_id = p_build.build_id;
	hdr.patch_sequence = p_patch_seq;
	hdr.asset_count = uint32_t(r_info.arena.records.size());
	hdr.total_page_count = r_info.arena.total_pages;
	hdr.index_offset = shield::vfs::SHIELD_HEADER_TOTAL_BYTES;
	hdr.merkle_offset = hdr.index_offset + index_cipher.size();
	hdr.pages_offset = hdr.merkle_offset + flat_merkle.size();
	memcpy(hdr.merkle_root, merkle.get_root(), 32u);

	uint8_t raw_hdr[shield::vfs::SHIELD_HEADER_TOTAL_BYTES] = {};
	hdr.serialize(raw_hdr);
	shield::crypto::ed25519_sign(
			p_ed_seed, p_ed_pub, raw_hdr, shield::vfs::SHIELD_HEADER_SIGNED_BYTES, hdr.ed25519_sig);
	hdr.serialize(raw_hdr);

	std::vector<uint8_t> out;
	out.reserve(sizeof(raw_hdr) + index_cipher.size() + flat_merkle.size() + r_info.arena.cipher_arena.size());
	out.insert(out.end(), raw_hdr, raw_hdr + sizeof(raw_hdr));
	out.insert(out.end(), index_cipher.begin(), index_cipher.end());
	out.insert(out.end(), flat_merkle.begin(), flat_merkle.end());
	out.insert(out.end(), r_info.arena.cipher_arena.begin(), r_info.arena.cipher_arena.end());
	return write_bytes_disk(p_out_path, out);
}

bool run_suite_a_crypto_vectors() {
	std::cout << "[Suite A] 密码学标准向量与认证抗篡改校验\n";

	// SHA-256 空串与 abc 向量
	uint8_t sha_empty[32];
	shield::crypto::sha256(nullptr, 0u, sha_empty);
	SHIELD_CHECK(memcmp(sha_empty, hex_to_bytes("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855").data(), 32u) == 0);

	const uint8_t abc[] = { 'a', 'b', 'c' };
	uint8_t sha_abc[32];
	shield::crypto::sha256(abc, sizeof(abc), sha_abc);
	SHIELD_CHECK(memcmp(sha_abc, hex_to_bytes("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad").data(), 32u) == 0);

	// RFC 5869 Test Case 1 HKDF-SHA256
	std::vector<uint8_t> ikm(22u, 0x0Bu);
	std::vector<uint8_t> salt = hex_to_bytes("000102030405060708090a0b0c");
	std::vector<uint8_t> info = hex_to_bytes("f0f1f2f3f4f5f6f7f8f9");
	std::vector<uint8_t> okm(42u, 0u);
	shield::crypto::hkdf_sha256(salt.data(), salt.size(), ikm.data(), ikm.size(), info.data(), info.size(), okm.data(), okm.size());
	std::vector<uint8_t> want_okm = hex_to_bytes("3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865");
	SHIELD_CHECK(memcmp(okm.data(), want_okm.data(), want_okm.size()) == 0);

	// SipHash-2-4 官方参考向量
	std::vector<uint8_t> sip_msg = hex_to_bytes("000102030405060708090a0b0c0d0e");
	uint64_t sip_val = shield::crypto::siphash24(sip_msg.data(), sip_msg.size(), 0x0706050403020100ULL, 0x0f0e0d0c0b0a0908ULL);
	SHIELD_CHECK(sip_val == 0xa129ca6149be45e5ULL);

	// RFC 8439 2.8.2 ChaCha20-Poly1305
	const std::string rfc_plain = "Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it.";
	std::vector<uint8_t> rfc_key = hex_to_bytes("808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f");
	std::vector<uint8_t> rfc_nonce = hex_to_bytes("070000004041424344454647");
	std::vector<uint8_t> rfc_aad = hex_to_bytes("50515253c0c1c2c3c4c5c6c7");
	std::vector<uint8_t> want_ct = hex_to_bytes(
			"d31a8d34648e60db7b86afbc53ef7ec2a4aded51296e08fea9e2b5a736ee62d6"
			"3dbea45e8ca9671282fafb69da92728b1a71de0a9e060b2905d6a5b67ecd3b36"
			"92ddbd7f2d778b8c9803aee328091b58fab324e4fad675945585808b4831d7bc"
			"3ff4def08e4b7a9de576d26586cec64b6116");
	std::vector<uint8_t> want_tag = hex_to_bytes("1ae10b594f09e26a7e902ecbd0600691");

	std::vector<uint8_t> ct(rfc_plain.size(), 0u);
	uint8_t tag[16] = {};
	shield::crypto::aead_chacha20_poly1305_encrypt(
			rfc_key.data(), rfc_nonce.data(), rfc_aad.data(), rfc_aad.size(),
			reinterpret_cast<const uint8_t *>(rfc_plain.data()), rfc_plain.size(), ct.data(), tag);
	SHIELD_CHECK(ct.size() == want_ct.size());
	SHIELD_CHECK(memcmp(ct.data(), want_ct.data(), ct.size()) == 0);
	SHIELD_CHECK(memcmp(tag, want_tag.data(), 16u) == 0);

	std::vector<uint8_t> dec(rfc_plain.size(), 0u);
	uint32_t ok_diff = shield::crypto::aead_chacha20_poly1305_decrypt_branchless(
			rfc_key.data(), rfc_nonce.data(), rfc_aad.data(), rfc_aad.size(),
			ct.data(), ct.size(), tag, dec.data());
	SHIELD_CHECK(ok_diff == 0u);
	SHIELD_CHECK(memcmp(dec.data(), rfc_plain.data(), rfc_plain.size()) == 0);

	std::vector<uint8_t> ct_bad = ct;
	ct_bad[7] ^= 0x01u;
	uint32_t ct_diff = shield::crypto::aead_chacha20_poly1305_decrypt_branchless(
			rfc_key.data(), rfc_nonce.data(), rfc_aad.data(), rfc_aad.size(),
			ct_bad.data(), ct_bad.size(), tag, dec.data());
	SHIELD_CHECK(ct_diff != 0u);
	SHIELD_CHECK(memcmp(dec.data(), rfc_plain.data(), rfc_plain.size()) != 0);

	uint8_t tag_bad[16];
	memcpy(tag_bad, tag, 16u);
	tag_bad[0] ^= 0x80u;
	uint32_t tag_diff = shield::crypto::aead_chacha20_poly1305_decrypt_branchless(
			rfc_key.data(), rfc_nonce.data(), rfc_aad.data(), rfc_aad.size(),
			ct.data(), ct.size(), tag_bad, dec.data());
	SHIELD_CHECK(tag_diff != 0u);

	std::vector<uint8_t> aad_bad = rfc_aad;
	aad_bad[0] ^= 0x01u;
	uint32_t aad_diff = shield::crypto::aead_chacha20_poly1305_decrypt_branchless(
			rfc_key.data(), rfc_nonce.data(), aad_bad.data(), aad_bad.size(),
			ct.data(), ct.size(), tag, dec.data());
	SHIELD_CHECK(aad_diff != 0u);

	// RFC 8032 Section 7.1 Test 1 Ed25519 空消息向量
	std::vector<uint8_t> ed_seed = hex_to_bytes("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60");
	std::vector<uint8_t> want_ed_pub = hex_to_bytes("d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a");
	std::vector<uint8_t> want_ed_sig = hex_to_bytes(
			"e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e06522490155"
			"5fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b");
	uint8_t derived_pub[32] = {};
	shield::crypto::ed25519_public_from_seed(ed_seed.data(), derived_pub);
	SHIELD_CHECK(memcmp(derived_pub, want_ed_pub.data(), 32u) == 0);

	uint8_t ed_sig[64] = {};
	shield::crypto::ed25519_sign(ed_seed.data(), derived_pub, nullptr, 0u, ed_sig);
	SHIELD_CHECK(memcmp(ed_sig, want_ed_sig.data(), 64u) == 0);
	SHIELD_CHECK(shield::crypto::ed25519_verify(derived_pub, nullptr, 0u, ed_sig));

	uint8_t sig_flip[64];
	memcpy(sig_flip, ed_sig, 64u);
	sig_flip[10] ^= 0x01u;
	SHIELD_CHECK(!shield::crypto::ed25519_verify(derived_pub, nullptr, 0u, sig_flip));

	uint8_t non_canonical[64];
	memcpy(non_canonical, ed_sig, 64u);
	non_canonical[63] = 0xFFu;
	SHIELD_CHECK(!shield::crypto::ed25519_verify(derived_pub, nullptr, 0u, non_canonical));

	uint8_t bad_pub[32];
	memcpy(bad_pub, derived_pub, 32u);
	bad_pub[0] ^= 0x02u;
	SHIELD_CHECK(!shield::crypto::ed25519_verify(bad_pub, nullptr, 0u, ed_sig));

	const uint8_t non_empty_msg[1] = { 0x42u };
	SHIELD_CHECK(!shield::crypto::ed25519_verify(derived_pub, non_empty_msg, 1u, ed_sig));
	return true;
}

bool run_suite_b_obfstr_and_binary_scan(const std::string &p_binary_path) {
	std::cout << "[Suite B] 编译期字符串异或解码擦除与二进制明文零残留扫描\n";

	static constexpr auto OBF_TOKEN = SHIELD_OBF_STR("VERIFY_TOKEN_2026", 0x13579BDF2468ACE1ULL);
	std::vector<uint8_t> raw_enc(OBF_TOKEN.enc, OBF_TOKEN.enc + sizeof(OBF_TOKEN.enc));
	SHIELD_CHECK(count_literal(raw_enc, "VERIFY") == 0u);

	char stack_buf[sizeof("VERIFY_TOKEN_2026")] = {};
	OBF_TOKEN.decode(stack_buf);
	SHIELD_CHECK(strcmp(stack_buf, "VERIFY_TOKEN_2026") == 0);
	shield::crypto::secure_zero(stack_buf, sizeof(stack_buf));
	for (char c : stack_buf) {
		SHIELD_CHECK(c == '\0');
	}

	std::vector<uint8_t> bin_bytes;
	SHIELD_CHECK(read_bytes_disk(p_binary_path, bin_bytes));
	static constexpr std::string_view FORBIDDEN[] = {
		"SHIELD_INDEX_AEAD_V1",
		"SPG2",
		"SHIELDVM",
		"SHIELD_EMPTY_LEAF",
		"SHIELD_FALLBACK",
		"ShieldBridge",
		"vm_exec_int",
		"res://.shield/vm/",
		"DYLD_INSERT_LIBRARIES",
		"frida",
	};
	for (std::string_view pat : FORBIDDEN) {
		size_t hits = count_literal(bin_bytes, pat);
		if (hits > 0u) {
			std::cerr << "[FAIL] 二进制残留特征 " << pat << " hits=" << hits << "\n";
			return false;
		}
	}
	return true;
}

bool run_suite_c_archive_tamper_and_wipe(const std::filesystem::path &p_work_dir) {
	std::cout << "[Suite C] 多页归档加密、Merkle防篡改、防回滚、热更沙盒与内存瞬时擦除校验\n";

	auto build_mat = shield::crypto::BuildPolymorphicMaterial::load_embedded();
	uint8_t ed_seed[32] = {};
	uint8_t ed_pub[32] = {};
	SHIELD_CHECK(shield::cli::os_random_bytes(ed_seed, sizeof(ed_seed)));
	shield::crypto::ed25519_public_from_seed(ed_seed, ed_pub);

	std::vector<uint8_t> big_plain(40000u);
	for (size_t i = 0; i < big_plain.size(); ++i) {
		big_plain[i] = uint8_t(((i * 131u) ^ (i >> 7)) | 1u);
	}
	const std::string core_code = "extends Node\nfunc tick_logic(): return 77\n";
	const std::string safe_scene = "[gd_scene format=3]\n[node name=\"Root\" type=\"Node2D\"]\n";

	std::vector<SyntheticAssetSpec> base_specs = {
		{ "res://big.bin", shield::vfs::SHIELD_ASSET_GENERIC, big_plain },
		{ "res://scripts/core.gd", shield::vfs::SHIELD_ASSET_PROTECTED_CODE, std::vector<uint8_t>(core_code.begin(), core_code.end()) },
		{ "res://scenes/safe.tscn", shield::vfs::SHIELD_ASSET_TEXT_RESOURCE, std::vector<uint8_t>(safe_scene.begin(), safe_scene.end()) },
	};

	std::filesystem::path base_path = p_work_dir / "base.spck";
	SyntheticArchiveInfo base_info{};
	SHIELD_CHECK(build_embedded_test_archive(
			base_path, build_mat, ed_seed, ed_pub, 0u, shield::vfs::SHIELD_PERM_BASE_ARCHIVE, base_specs, base_info));

	// 正常挂载与跨 16KB 页读取及析构擦除验证
	{
		shield::vfs::ShieldVfsRegistry vfs(build_mat, ed_pub);
		SHIELD_CHECK(vfs.mount_archive(base_path.string(), true, false) == shield::vfs::ShieldMountStatus::OK);
		uint8_t mirror[256] = {};
		{
			auto big_stream = vfs.open_virtual_path("res://big.bin");
			SHIELD_CHECK(big_stream != nullptr);
			SHIELD_CHECK(big_stream->get_length() == big_plain.size());
			big_stream->attach_wipe_observer(mirror, sizeof(mirror));
			big_stream->seek(16380u);
			std::vector<uint8_t> chunk(128u, 0u);
			size_t got = big_stream->read_bytes(chunk.data(), chunk.size());
			SHIELD_CHECK(got == chunk.size());
			SHIELD_CHECK(big_stream->get_integrity_diff() == 0u);
			SHIELD_CHECK(memcmp(chunk.data(), big_plain.data() + 16380u, chunk.size()) == 0);
			bool mirror_nonzero = false;
			for (uint8_t b : mirror) {
				if (b != 0u) {
					mirror_nonzero = true;
					break;
				}
			}
			SHIELD_CHECK(mirror_nonzero);
		}
		for (uint8_t b : mirror) {
			SHIELD_CHECK(b == 0u);
		}
	}

	std::vector<uint8_t> base_bytes;
	SHIELD_CHECK(read_bytes_disk(base_path, base_bytes));

	// 1. 翻转签名保护范围内的包头字节
	{
		std::vector<uint8_t> bad = base_bytes;
		bad[12] ^= 0x04u;
		std::filesystem::path p = p_work_dir / "tamper_hdr.spck";
		SHIELD_CHECK(write_bytes_disk(p, bad));
		shield::vfs::ShieldVfsRegistry vfs(build_mat, ed_pub);
		SHIELD_CHECK(vfs.mount_archive(p.string(), true, false) == shield::vfs::ShieldMountStatus::ERR_SIGNATURE_INVALID);
	}

	// 2. 翻转 Leaf 0 加密索引字节
	{
		std::vector<uint8_t> bad = base_bytes;
		bad[size_t(base_info.header.index_offset) + 3u] ^= 0x10u;
		std::filesystem::path p = p_work_dir / "tamper_idx.spck";
		SHIELD_CHECK(write_bytes_disk(p, bad));
		shield::vfs::ShieldVfsRegistry vfs(build_mat, ed_pub);
		SHIELD_CHECK(vfs.mount_archive(p.string(), true, false) == shield::vfs::ShieldMountStatus::ERR_INDEX_CORRUPT);
	}

	// 3. 翻转 Merkle 树数据区字节
	{
		std::vector<uint8_t> bad = base_bytes;
		bad[size_t(base_info.header.merkle_offset) + 5u] ^= 0x20u;
		std::filesystem::path p = p_work_dir / "tamper_merkle.spck";
		SHIELD_CHECK(write_bytes_disk(p, bad));
		shield::vfs::ShieldVfsRegistry vfs(build_mat, ed_pub);
		SHIELD_CHECK(vfs.mount_archive(p.string(), true, false) == shield::vfs::ShieldMountStatus::ERR_INDEX_CORRUPT);
	}

	// 4. 翻转大文件第 1 号密文页，校验实时叶子与 Poly1305 无分支污染
	{
		uint64_t big_hash = shield::crypto::hash_virtual_path("res://big.bin", build_mat.sip_k0, build_mat.sip_k1);
		std::optional<shield::vfs::ShieldAssetRecord> big_rec;
		for (const auto &r : base_info.arena.records) {
			if (r.path_hash == big_hash) {
				big_rec = r;
				break;
			}
		}
		SHIELD_CHECK(big_rec.has_value());
		size_t page1_file_off = size_t(base_info.header.pages_offset + big_rec->data_offset + shield::vfs::SHIELD_CIPHER_PAGE_STRIDE + 8u);
		std::vector<uint8_t> bad = base_bytes;
		bad[page1_file_off] ^= 0x40u;
		std::filesystem::path p = p_work_dir / "tamper_page1.spck";
		SHIELD_CHECK(write_bytes_disk(p, bad));
		shield::vfs::ShieldVfsRegistry vfs(build_mat, ed_pub);
		SHIELD_CHECK(vfs.mount_archive(p.string(), true, false) == shield::vfs::ShieldMountStatus::OK);
		auto strm = vfs.open_virtual_path("res://big.bin");
		SHIELD_CHECK(strm != nullptr);
		strm->seek(shield::vfs::SHIELD_PAGE_SIZE);
		uint8_t got_buf[64] = {};
		strm->read_bytes(got_buf, sizeof(got_buf));
		SHIELD_CHECK(strm->get_integrity_diff() != 0u);
		SHIELD_CHECK(memcmp(got_buf, big_plain.data() + shield::vfs::SHIELD_PAGE_SIZE, sizeof(got_buf)) != 0);
	}

	// 5. 错误 build_id 拒绝策略测试
	{
		shield::crypto::BuildPolymorphicMaterial other_build = build_mat;
		other_build.build_id ^= 1ULL;
		uint8_t tamper[32] = {};
		uint8_t raw_hdr[shield::vfs::SHIELD_HEADER_TOTAL_BYTES];
		memcpy(raw_hdr, base_bytes.data(), sizeof(raw_hdr));
		SHIELD_CHECK(shield::vfs::ShieldPatchGuard::validate_header_policy(
				base_info.header, raw_hdr, other_build, ed_pub, true, 0u, tamper) == shield::vfs::ShieldMountStatus::ERR_FORMAT_MAGIC);

		shield::vfs::ShieldArchiveHeader matching_magic_hdr = base_info.header;
		matching_magic_hdr.obfuscated_magic = shield::vfs::compute_expected_magic(other_build.build_id, other_build.magic_mask);
		matching_magic_hdr.serialize(raw_hdr);
		SHIELD_CHECK(shield::vfs::ShieldPatchGuard::validate_header_policy(
				matching_magic_hdr, raw_hdr, other_build, ed_pub, true, 0u, tamper) == shield::vfs::ShieldMountStatus::ERR_BUILD_MISMATCH);
	}

	// 6. 防重放与回滚拦截；7. 无脚本授权代码覆盖拦截；8. 场景寄生脚本拦截
	shield::vfs::ShieldVfsRegistry vfs(build_mat, ed_pub);
	SHIELD_CHECK(vfs.mount_archive(base_path.string(), true, false) == shield::vfs::ShieldMountStatus::OK);

	const std::string p1_note = "hotfix_seq1_ok";
	std::filesystem::path p1_path = p_work_dir / "patch1.spck";
	SyntheticArchiveInfo p1_info{};
	SHIELD_CHECK(build_embedded_test_archive(
			p1_path, build_mat, ed_seed, ed_pub, 1u, shield::vfs::SHIELD_PERM_ASSETS_ONLY,
			{ { "res://notes/v1.txt", shield::vfs::SHIELD_ASSET_GENERIC, std::vector<uint8_t>(p1_note.begin(), p1_note.end()) } },
			p1_info));
	SHIELD_CHECK(vfs.mount_archive(p1_path.string(), false, false) == shield::vfs::ShieldMountStatus::OK);
	SHIELD_CHECK(vfs.mount_archive(p1_path.string(), false, false) == shield::vfs::ShieldMountStatus::ERR_ROLLBACK_SEQUENCE);

	const std::string hijacked_code = "HACKED_OVERRIDE_ATTEMPT";
	std::filesystem::path p2_path = p_work_dir / "patch2.spck";
	SyntheticArchiveInfo p2_info{};
	SHIELD_CHECK(build_embedded_test_archive(
			p2_path, build_mat, ed_seed, ed_pub, 2u, shield::vfs::SHIELD_PERM_ASSETS_ONLY,
			{ { "res://scripts/core.gd", shield::vfs::SHIELD_ASSET_PROTECTED_CODE, std::vector<uint8_t>(hijacked_code.begin(), hijacked_code.end()) } },
			p2_info));
	SHIELD_CHECK(vfs.mount_archive(p2_path.string(), false, false) == shield::vfs::ShieldMountStatus::OK);
	{
		auto strm = vfs.open_virtual_path("res://scripts/core.gd");
		SHIELD_CHECK(strm != nullptr);
		std::string actual(size_t(strm->get_length()), '\0');
		strm->read_bytes(reinterpret_cast<uint8_t *>(actual.data()), actual.size());
		SHIELD_CHECK(actual == core_code);
	}

	const std::string evil_scene = "[gd_scene format=3]\n[sub_resource type=\"GDScript\" id=\"1\"]\nscript/source = \"OS.execute()\"\n";
	std::filesystem::path p3_path = p_work_dir / "patch3.spck";
	SyntheticArchiveInfo p3_info{};
	SHIELD_CHECK(build_embedded_test_archive(
			p3_path, build_mat, ed_seed, ed_pub, 3u, shield::vfs::SHIELD_PERM_ASSETS_ONLY,
			{ { "res://scenes/evil.tscn", shield::vfs::SHIELD_ASSET_TEXT_RESOURCE, std::vector<uint8_t>(evil_scene.begin(), evil_scene.end()) } },
			p3_info));
	SHIELD_CHECK(vfs.mount_archive(p3_path.string(), false, false) == shield::vfs::ShieldMountStatus::OK);
	{
		auto strm = vfs.open_virtual_path("res://scenes/evil.tscn");
		SHIELD_CHECK(strm != nullptr);
		std::vector<uint8_t> buf(size_t(strm->get_length()), 0xAAu);
		strm->read_bytes(buf.data(), buf.size());
		for (uint8_t b : buf) {
			SHIELD_CHECK(b == 0u);
		}
	}

	// 9. 非内嵌 Windows PE 可执行文件在 poison_mode 下必须返回 ERR_FORMAT_MAGIC 以放行同级 .pck 回退加载
	{
		std::vector<uint8_t> fake_pe(256u, 0u);
		fake_pe[0] = 'M';
		fake_pe[1] = 'Z';
		fake_pe[2] = 0x90u;
		fake_pe[4] = 0x03u;
		fake_pe[0x3Cu] = 0x80u;
		fake_pe[0x80u] = 'P';
		fake_pe[0x81u] = 'E';
		std::filesystem::path fake_exe = p_work_dir / "fake_unembedded.exe";
		SHIELD_CHECK(write_bytes_disk(fake_exe, fake_pe));

		shield::vfs::ShieldVfsRegistry pe_vfs(build_mat, ed_pub);
		SHIELD_CHECK(pe_vfs.mount_archive(fake_exe.string(), true, true) == shield::vfs::ShieldMountStatus::ERR_FORMAT_MAGIC);
		SHIELD_CHECK(pe_vfs.mount_archive(base_path.string(), true, true) == shield::vfs::ShieldMountStatus::OK);
		SHIELD_CHECK(pe_vfs.has_virtual_path("res://big.bin"));
	}
	return true;
}

bool run_suite_d_runtime_integrity(const std::filesystem::path &p_work_dir) {
	std::cout << "[Suite D] 内联跳板检测、函数基线守护与运行态静默污染联动校验\n";

	// 正常指令前导零误报
	const uint8_t clean_x86[16] = { 0x55u, 0x48u, 0x89u, 0xE5u, 0x41u, 0x57u, 0x41u, 0x56u, 0x53u, 0x48u, 0x83u, 0xECu, 0x20u, 0x90u, 0x90u, 0x90u };
	SHIELD_CHECK(shield::runtime::detect_x86_64_hook_prologue(clean_x86, sizeof(clean_x86)) == 0u);
	const uint8_t clean_arm[16] = { 0xFDu, 0x7Bu, 0xBFu, 0xA9u, 0xFDu, 0x03u, 0x00u, 0x91u, 0xE0u, 0x0Fu, 0x00u, 0xF9u, 0xC0u, 0x03u, 0x5Fu, 0xD6u };
	SHIELD_CHECK(shield::runtime::detect_arm64_hook_prologue(clean_arm, sizeof(clean_arm)) == 0u);

	// x86_64 各类典型跳板与断点模式
	const uint8_t x86_e9[6] = { 0xE9u, 0x11u, 0x22u, 0x33u, 0x44u, 0x90u };
	SHIELD_CHECK((shield::runtime::detect_inline_hook_prologue(x86_e9, sizeof(x86_e9)) & 0x01u) != 0u);
	const uint8_t x86_ff25[6] = { 0xFFu, 0x25u, 0x00u, 0x00u, 0x00u, 0x00u };
	SHIELD_CHECK((shield::runtime::detect_inline_hook_prologue(x86_ff25, sizeof(x86_ff25)) & 0x02u) != 0u);
	const uint8_t x86_rax[12] = { 0x48u, 0xB8u, 1, 2, 3, 4, 5, 6, 7, 8, 0xFFu, 0xE0u };
	SHIELD_CHECK((shield::runtime::detect_inline_hook_prologue(x86_rax, sizeof(x86_rax)) & 0x04u) != 0u);
	const uint8_t x86_r11[13] = { 0x49u, 0xBBu, 1, 2, 3, 4, 5, 6, 7, 8, 0x41u, 0xFFu, 0xE3u };
	SHIELD_CHECK((shield::runtime::detect_inline_hook_prologue(x86_r11, sizeof(x86_r11)) & 0x08u) != 0u);
	const uint8_t x86_pushret[6] = { 0x68u, 0x10u, 0x20u, 0x30u, 0x40u, 0xC3u };
	SHIELD_CHECK((shield::runtime::detect_inline_hook_prologue(x86_pushret, sizeof(x86_pushret)) & 0x10u) != 0u);
	const uint8_t x86_int3[4] = { 0xCCu, 0x90u, 0x90u, 0x90u };
	SHIELD_CHECK((shield::runtime::detect_inline_hook_prologue(x86_int3, sizeof(x86_int3)) & 0x20u) != 0u);

	// ARM64 典型无条件分支、BRK 与 LDR+BR 跳板模式
	const uint8_t arm_b[4] = { 0x10u, 0x00u, 0x00u, 0x14u };
	SHIELD_CHECK((shield::runtime::detect_inline_hook_prologue(arm_b, sizeof(arm_b)) & 0x100u) != 0u);
	const uint8_t arm_brk[4] = { 0x00u, 0x00u, 0x20u, 0xD4u };
	SHIELD_CHECK((shield::runtime::detect_inline_hook_prologue(arm_brk, sizeof(arm_brk)) & 0x200u) != 0u);
	const uint8_t arm_ldr_br[8] = { 0x50u, 0x00u, 0x00u, 0x58u, 0x00u, 0x02u, 0x1Fu, 0xD6u };
	SHIELD_CHECK((shield::runtime::detect_inline_hook_prologue(arm_ldr_br, sizeof(arm_ldr_br)) & 0x400u) != 0u);

	// 缓冲区基线捕获与字节篡改感知
	uint8_t sample[16];
	memcpy(sample, clean_arm, sizeof(sample));
	shield::runtime::PrologueBaseline buf_base;
	buf_base.capture_buffer(sample, sizeof(sample));
	SHIELD_CHECK(buf_base.verify_buffer(sample, sizeof(sample)));
	sample[9] ^= 0x01u;
	SHIELD_CHECK(!buf_base.verify_buffer(sample, sizeof(sample)));

	// 真实已编译目标函数代码页零误报校验
	const void *target_fn = reinterpret_cast<const void *>(&shield::crypto::evaluate_embedded_whitebox);
	SHIELD_CHECK(shield::runtime::inspect_current_arch_prologue(target_fn) == 0u);
	shield::runtime::PrologueBaseline fn_base;
	fn_base.capture_function(target_fn);
	SHIELD_CHECK(fn_base.verify_function(target_fn));

	// 模拟运行态篡改标记触发无分支密钥流静默污染
	auto build_mat = shield::crypto::BuildPolymorphicMaterial::load_embedded();
	uint8_t ed_seed[32] = {};
	uint8_t ed_pub[32] = {};
	SHIELD_CHECK(shield::cli::os_random_bytes(ed_seed, sizeof(ed_seed)));
	shield::crypto::ed25519_public_from_seed(ed_seed, ed_pub);

	const std::string payload = "SHIELD_INTEGRITY_VERIFIED_PAYLOAD_STREAM_DATA_0123456789ABCDEF";
	std::filesystem::path arc_path = p_work_dir / "integrity.spck";
	SyntheticArchiveInfo arc_info{};
	SHIELD_CHECK(build_embedded_test_archive(
			arc_path, build_mat, ed_seed, ed_pub, 0u, shield::vfs::SHIELD_PERM_BASE_ARCHIVE,
			{ { "res://payload.dat", shield::vfs::SHIELD_ASSET_GENERIC, std::vector<uint8_t>(payload.begin(), payload.end()) } },
			arc_info));

	shield::vfs::ShieldArchiveContainer container;
	container.bind_prologue_baseline(target_fn);
	SHIELD_CHECK(container.open_and_verify(
			arc_path.string(), build_mat, ed_pub, true, 0u, true) == shield::vfs::ShieldMountStatus::OK);
	uint64_t ph = shield::crypto::hash_virtual_path("res://payload.dat", build_mat.sip_k0, build_mat.sip_k1);
	const auto *rec = container.find_record(ph);
	SHIELD_CHECK(rec != nullptr);

	{
		shield::vfs::ShieldStreamHandle clean_strm(&container, *rec);
		std::string clean_out(size_t(clean_strm.get_length()), '\0');
		clean_strm.read_bytes(reinterpret_cast<uint8_t *>(clean_out.data()), clean_out.size());
		SHIELD_CHECK(clean_strm.get_integrity_diff() == 0u);
		SHIELD_CHECK(clean_out == payload);
	}

	container.set_simulated_tamper_flags(0x100u);
	{
		shield::vfs::ShieldStreamHandle poisoned_strm(&container, *rec);
		std::string bad_out(size_t(poisoned_strm.get_length()), '\0');
		poisoned_strm.read_bytes(reinterpret_cast<uint8_t *>(bad_out.data()), bad_out.size());
		SHIELD_CHECK(poisoned_strm.get_integrity_diff() != 0u);
		SHIELD_CHECK(bad_out != payload);
	}
	return true;
}

bool run_suite_e_anti_enumeration(const std::filesystem::path &p_work_dir) {
	std::cout << "[Suite E] 反路径枚举连续未命中熔断与静默会话污染校验\n";

	auto build_mat = shield::crypto::BuildPolymorphicMaterial::load_embedded();
	uint8_t ed_seed[32] = {};
	uint8_t ed_pub[32] = {};
	SHIELD_CHECK(shield::cli::os_random_bytes(ed_seed, sizeof(ed_seed)));
	shield::crypto::ed25519_public_from_seed(ed_seed, ed_pub);

	const std::string secret_cfg = "config_key=clean_expected_secret_value_7749";
	std::filesystem::path arc_path = p_work_dir / "antienum.spck";
	SyntheticArchiveInfo arc_info{};
	SHIELD_CHECK(build_embedded_test_archive(
			arc_path, build_mat, ed_seed, ed_pub, 0u, shield::vfs::SHIELD_PERM_BASE_ARCHIVE,
			{ { "res://cfg/real.cfg", shield::vfs::SHIELD_ASSET_GENERIC, std::vector<uint8_t>(secret_cfg.begin(), secret_cfg.end()) } },
			arc_info));

	shield::vfs::ShieldVfsRegistry vfs(build_mat, ed_pub);
	vfs.set_anti_enum_miss_threshold(5u);
	SHIELD_CHECK(vfs.mount_archive(arc_path.string(), true, false) == shield::vfs::ShieldMountStatus::OK);

	// 低于阈值时允许由有效命中复位计数器并保持干净解密
	for (int i = 0; i < 4; ++i) {
		SHIELD_CHECK(!vfs.has_virtual_path("res://probe_miss_" + std::to_string(i)));
	}
	SHIELD_CHECK(vfs.get_consecutive_miss_count() == 4u);
	SHIELD_CHECK(!vfs.is_enumeration_flagged());

	{
		auto ok_strm = vfs.open_virtual_path("res://cfg/real.cfg");
		SHIELD_CHECK(ok_strm != nullptr);
		SHIELD_CHECK(vfs.get_consecutive_miss_count() == 0u);
		std::string out(size_t(ok_strm->get_length()), '\0');
		ok_strm->read_bytes(reinterpret_cast<uint8_t *>(out.data()), out.size());
		SHIELD_CHECK(ok_strm->get_integrity_diff() == 0u);
		SHIELD_CHECK(out == secret_cfg);
	}

	// 连续未命中达到阈值后置位枚举污染锁，不暴露报错分支而静默损毁后续读流
	for (int i = 0; i < 5; ++i) {
		SHIELD_CHECK(!vfs.has_virtual_path("res://brute_probe_" + std::to_string(i)));
	}
	SHIELD_CHECK(vfs.is_enumeration_flagged());
	{
		auto tainted_strm = vfs.open_virtual_path("res://cfg/real.cfg");
		SHIELD_CHECK(tainted_strm != nullptr);
		std::string tainted_out(size_t(tainted_strm->get_length()), '\0');
		tainted_strm->read_bytes(reinterpret_cast<uint8_t *>(tainted_out.data()), tainted_out.size());
		SHIELD_CHECK(tainted_strm->get_integrity_diff() != 0u);
		SHIELD_CHECK(tainted_out != secret_cfg);
	}

	vfs.reset_anti_enum_state();
	SHIELD_CHECK(!vfs.is_enumeration_flagged());
	{
		auto recovered_strm = vfs.open_virtual_path("res://cfg/real.cfg");
		SHIELD_CHECK(recovered_strm != nullptr);
		std::string ok_out(size_t(recovered_strm->get_length()), '\0');
		recovered_strm->read_bytes(reinterpret_cast<uint8_t *>(ok_out.data()), ok_out.size());
		SHIELD_CHECK(recovered_strm->get_integrity_diff() == 0u);
		SHIELD_CHECK(ok_out == secret_cfg);
	}
	return true;
}

bool run_suite_f_polymorphic_bridge_and_symbolication(const std::filesystem::path &p_work_dir) {
	std::cout << "[Suite F] 多态桥梁内存态重写与混淆日志精准还原校验\n";

	std::filesystem::path proj_dir = p_work_dir / "poly_proj";
	std::filesystem::path runtime_disk = proj_dir / "addons/shield_exporter/runtime/shield_runtime.gd";
	std::filesystem::path battle_disk = proj_dir / "scripts/battle.gd";
	std::filesystem::path map_path = p_work_dir / "poly_shield.map";

	const std::string runtime_orig =
			"extends Node\n"
			"func commit_state(token: int) -> void:\n"
			"\tif Engine.has_singleton(\"ShieldBridge\"):\n"
			"\t\tEngine.get_singleton(\"ShieldBridge\").call(\"commit_state\", token)\n"
			"func mount_verified_patch(patch_path: String) -> bool:\n"
			"\tif Engine.has_singleton(\"ShieldBridge\"):\n"
			"\t\treturn Engine.get_singleton(\"ShieldBridge\").call(\"mount_patch\", patch_path)\n"
			"\treturn false\n";

	const std::string battle_orig =
			"extends Node\n"
			"func mark_player_hp(target: Node, hp: int) -> void:\n"
			"\ttarget.set_meta(\"hp\", hp)\n"
			"#@vm\n"
			"func calc_crit_damage(atk: int, bonus: int) -> int:\n"
			"\treturn atk * 2 + bonus\n";

	SHIELD_CHECK(write_bytes_disk(runtime_disk, std::vector<uint8_t>(runtime_orig.begin(), runtime_orig.end())));
	SHIELD_CHECK(write_bytes_disk(battle_disk, std::vector<uint8_t>(battle_orig.begin(), battle_orig.end())));

	shield::cli::ShieldKeyBundle bundle;
	SHIELD_CHECK(bundle.generate_fresh());
	shield::cli::BridgeNameTable bridge = shield::cli::BridgeNameTable::derive(bundle);
	SHIELD_CHECK(bridge.class_name != "ShieldBridge");
	SHIELD_CHECK(bridge.vm_exec_method != "vm_exec_int");
	SHIELD_CHECK(bridge.call_slot_method != "call_slot");
	SHIELD_CHECK(bridge.commit_state_method != "commit_state");
	SHIELD_CHECK(bridge.mount_patch_method != "mount_patch");

	auto mat = bundle.derive_polymorphic_material();
	std::vector<shield::cli::StagedAsset> staged;
	{
		shield::cli::StagedAsset rt{};
		rt.virtual_path = "res://addons/shield_exporter/runtime/shield_runtime.gd";
		rt.disk_path = runtime_disk;
		rt.path_hash = shield::crypto::hash_virtual_path(rt.virtual_path, mat.sip_k0, mat.sip_k1);
		rt.asset_flags = shield::vfs::SHIELD_ASSET_PROTECTED_CODE;
		staged.push_back(rt);

		shield::cli::StagedAsset bt{};
		bt.virtual_path = "res://scripts/battle.gd";
		bt.disk_path = battle_disk;
		bt.path_hash = shield::crypto::hash_virtual_path(bt.virtual_path, mat.sip_k0, mat.sip_k1);
		bt.asset_flags = shield::vfs::SHIELD_ASSET_PROTECTED_CODE;
		staged.push_back(bt);
	}

	shield::cli::ShieldPolicyConfig policy;
	shield::cli::PipelineStats stats{};
	std::string err;
	SHIELD_CHECK(shield::cli::ShieldPassPipeline::run_on_staged_assets(
			bundle, policy, std::filesystem::path(), map_path.string(), staged, stats, err));
	SHIELD_CHECK(stats.vm_functions == 1u);
	SHIELD_CHECK(stats.gateway_rewrites >= 1u);
	SHIELD_CHECK(stats.poisoned_symbols >= 1u);

	std::string rewritten_runtime;
	std::string rewritten_battle;
	for (const auto &sa : staged) {
		if (sa.virtual_path == "res://addons/shield_exporter/runtime/shield_runtime.gd" && sa.override_bytes.has_value()) {
			rewritten_runtime.assign(sa.override_bytes->begin(), sa.override_bytes->end());
		}
		if (sa.virtual_path == "res://scripts/battle.gd" && sa.override_bytes.has_value()) {
			rewritten_battle.assign(sa.override_bytes->begin(), sa.override_bytes->end());
		}
	}

	SHIELD_CHECK(!rewritten_runtime.empty());
	SHIELD_CHECK(rewritten_runtime.find("ShieldBridge") == std::string::npos);
	SHIELD_CHECK(rewritten_runtime.find("func commit_state(") != std::string::npos);
	SHIELD_CHECK(rewritten_runtime.find("\"" + bridge.class_name + "\"") != std::string::npos);
	SHIELD_CHECK(rewritten_runtime.find("\"" + bridge.commit_state_method + "\"") != std::string::npos);
	SHIELD_CHECK(rewritten_runtime.find("\"" + bridge.mount_patch_method + "\"") != std::string::npos);

	// 验证磁盘源码未被改写
	std::vector<uint8_t> disk_rt_after;
	SHIELD_CHECK(read_bytes_disk(runtime_disk, disk_rt_after));
	SHIELD_CHECK(std::string(disk_rt_after.begin(), disk_rt_after.end()) == runtime_orig);

	SHIELD_CHECK(!rewritten_battle.empty());
	SHIELD_CHECK(rewritten_battle.find("ShieldBridge") == std::string::npos);
	SHIELD_CHECK(rewritten_battle.find("vm_exec_int") == std::string::npos);
	SHIELD_CHECK(rewritten_battle.find("call_slot") == std::string::npos);
	SHIELD_CHECK(rewritten_battle.find(bridge.class_name + "." + bridge.vm_exec_method) != std::string::npos);
	SHIELD_CHECK(rewritten_battle.find(bridge.class_name + "." + bridge.call_slot_method) != std::string::npos);

	// 校验堆栈还原器能够将投毒函数名还原为源码真实符号
	size_t fn_pos = rewritten_battle.find("func ");
	SHIELD_CHECK(fn_pos != std::string::npos);
	size_t fn_start = fn_pos + 5u;
	size_t fn_end = fn_start;
	while (fn_end < rewritten_battle.size() && rewritten_battle[fn_end] != '(' && rewritten_battle[fn_end] != ' ') {
		++fn_end;
	}
	std::string poisoned_fn = rewritten_battle.substr(fn_start, fn_end - fn_start);
	std::string crash_log = "ERROR in " + poisoned_fn + " during call\n";
	std::string restored;
	SHIELD_CHECK(shield::cli::SymbolMapVault::symbolicate_text(bundle, map_path.string(), crash_log, restored, err));
	SHIELD_CHECK(restored.find("mark_player_hp") != std::string::npos || restored.find("calc_crit_damage") != std::string::npos);
	return true;
}

bool run_suite_g_generic_policy_and_auto_keep(const std::filesystem::path &p_work_dir) {
	std::cout << "[Suite G] 零配置通用自动保留、反射基类推断与全管线混淆验证...\n";
	std::filesystem::path proj_dir = p_work_dir / "suite_g_proj";
	std::filesystem::create_directories(proj_dir / "shared");
	std::filesystem::create_directories(proj_dir / "packs/alpha");

	{
		std::ofstream ofs(proj_dir / "project.godot");
		ofs << "[autoload]\nGameBus=\"*res://shared/game_bus.gd\"\n";
	}
	{
		std::ofstream ofs(proj_dir / "packs/alpha/scene.tscn");
		ofs << "[gd_scene format=3]\n"
			<< "tracks/0/path = NodePath(\"Hero:custom_anim_prop\")\n"
			<< "method = &\"anim_track_hook\"\n"
			<< "[connection signal=\"custom_clicked\" from=\"Btn\" to=\".\" method=\"on_btn_clicked\"]\n";
	}
	{
		std::ofstream ofs(proj_dir / "shared/shared_contract.gd");
		ofs << "class_name CustomSerialBase\nextends RefCounted\n"
			<< "var serial_version: int = 1\n"
			<< "func dump_fields() -> Array:\n"
			<< "\tvar out: Array = []\n"
			<< "\tfor prop in get_property_list():\n"
			<< "\t\tout.append(prop.name)\n"
			<< "\treturn _serial_private_helper(out)\n"
			<< "func _serial_private_helper(items: Array) -> Array:\n"
			<< "\treturn items\n";
	}
	{
		std::ofstream ofs(proj_dir / "packs/alpha/hero_data.gd");
		ofs << "class_name HeroData\nextends CustomSerialBase\n"
			<< "signal custom_clicked\n"
			<< "var gold_balance: int = 100\n"
			<< "var custom_anim_prop: float = 0.0\n"
			<< "# @shield:keep\n"
			<< "func pinned_by_comment() -> int:\n"
			<< "\tcall(\"dynamic_hook_cb\")\n"
			<< "\treturn secret_damage_formula(42)\n"
			<< "func dynamic_hook_cb() -> void:\n"
			<< "\tpass\n"
			<< "func anim_track_hook() -> void:\n"
			<< "\tpass\n"
			<< "func on_btn_clicked() -> void:\n"
			<< "\tpass\n"
			<< "func secret_damage_formula(raw_attack: int) -> int:\n"
			<< "\tvar banner_msg: String = \"Critical Strike Applied!\"\n"
			<< "\tvar scaled_hit: int = raw_attack * 250 + banner_msg.length()\n"
			<< "\treturn gold_balance + scaled_hit\n";
	}

	shield::cli::ShieldKeyBundle bundle;
	SHIELD_CHECK(bundle.generate_fresh());

	shield::cli::ShieldPolicyConfig policy_a;
	SHIELD_CHECK(policy_a.is_path_exempt("res://addons/any/file.gd"));

	shield::cli::ShieldPolicyConfig policy_b = policy_a;
	policy_b.keep_symbols.insert("extra_runtime_keep");
	SHIELD_CHECK(policy_a.compute_template_policy_fingerprint() == policy_b.compute_template_policy_fingerprint());
	policy_b.routed_methods.push_back("find_child");
	SHIELD_CHECK(policy_a.compute_template_policy_fingerprint() != policy_b.compute_template_policy_fingerprint());

	auto mat = bundle.derive_polymorphic_material();
	std::vector<shield::cli::StagedAsset> staged;
	std::string err;
	SHIELD_CHECK(shield::cli::scan_directory_index(proj_dir, mat.sip_k0, mat.sip_k1, staged, err));

	shield::cli::PipelineStats stats{};
	SHIELD_CHECK(shield::cli::ShieldPassPipeline::run_on_staged_assets(
			bundle,
			policy_a,
			"",
			"",
			staged,
			stats,
			err,
			proj_dir));

	auto find_rewritten = [&](const std::string &p_vpath) -> std::string {
		for (const auto &sa : staged) {
			if (sa.virtual_path == p_vpath && sa.override_bytes.has_value() && !sa.override_bytes->empty()) {
				return std::string(sa.override_bytes->begin(), sa.override_bytes->end());
			}
		}
		return "";
	};

	const std::string shared_out = find_rewritten("res://shared/shared_contract.gd");
	SHIELD_CHECK(!shared_out.empty());
	SHIELD_CHECK(shared_out.find("serial_version") != std::string::npos);
	SHIELD_CHECK(shared_out.find("_serial_private_helper") == std::string::npos);

	const std::string hero_out = find_rewritten("res://packs/alpha/hero_data.gd");
	SHIELD_CHECK(!hero_out.empty());
	SHIELD_CHECK(hero_out.find("gold_balance") != std::string::npos);
	SHIELD_CHECK(hero_out.find("custom_anim_prop") != std::string::npos);
	SHIELD_CHECK(hero_out.find("pinned_by_comment") != std::string::npos);
	SHIELD_CHECK(hero_out.find("dynamic_hook_cb") != std::string::npos);
	SHIELD_CHECK(hero_out.find("anim_track_hook") != std::string::npos);
	SHIELD_CHECK(hero_out.find("on_btn_clicked") != std::string::npos);
	SHIELD_CHECK(hero_out.find("custom_clicked") != std::string::npos);
	SHIELD_CHECK(hero_out.find("secret_damage_formula") == std::string::npos);
	SHIELD_CHECK(hero_out.find("raw_attack") == std::string::npos);
	SHIELD_CHECK(hero_out.find("scaled_hit") == std::string::npos);
	SHIELD_CHECK(hero_out.find("Critical Strike Applied!") == std::string::npos);
	SHIELD_CHECK(hero_out.find("PackedByteArray([") != std::string::npos);
	SHIELD_CHECK(stats.poisoned_locals > 0u);
	SHIELD_CHECK(stats.encrypted_strings > 0u);
	SHIELD_CHECK(stats.obfuscated_ints > 0u);
	return true;
}

bool run_suite_h_pack_slicing_and_manifest_signing(const std::filesystem::path &p_work_dir) {
	std::cout << "[Suite H] 多包同序列号防重放挂载、自动垂直分包切片与 Ed25519 清单验签验证...\n";

	// 1. 验证同 release_seq 多分包并行挂载 + 精确 Merkle 重放拦截 + 旧序号降级拦截
	{
		auto build_mat = shield::crypto::BuildPolymorphicMaterial::load_embedded();
		uint8_t ed_seed[32] = {};
		uint8_t ed_pub[32] = {};
		SHIELD_CHECK(shield::cli::os_random_bytes(ed_seed, sizeof(ed_seed)));
		shield::crypto::ed25519_public_from_seed(ed_seed, ed_pub);

		std::filesystem::path base_p = p_work_dir / "h_base.spck";
		std::filesystem::path mod_a = p_work_dir / "h_mod_a_s5.spck";
		std::filesystem::path mod_b = p_work_dir / "h_mod_b_s5.spck";
		std::filesystem::path old_s4 = p_work_dir / "h_old_s4.spck";
		SyntheticArchiveInfo info{};

		SHIELD_CHECK(build_embedded_test_archive(
				base_p, build_mat, ed_seed, ed_pub, 0u,
				shield::vfs::SHIELD_PERM_BASE_ARCHIVE | shield::vfs::SHIELD_PERM_ALLOW_SCRIPTS,
				{ { "res://base.txt", shield::vfs::SHIELD_ASSET_GENERIC, { 'B', 'A', 'S', 'E' } } },
				info));
		SHIELD_CHECK(build_embedded_test_archive(
				mod_a, build_mat, ed_seed, ed_pub, 5u,
				shield::vfs::SHIELD_PERM_ALLOW_SCRIPTS,
				{ { "res://mod_a.txt", shield::vfs::SHIELD_ASSET_GENERIC, { 'M', 'O', 'D', 'A' } } },
				info));
		SHIELD_CHECK(build_embedded_test_archive(
				mod_b, build_mat, ed_seed, ed_pub, 5u,
				shield::vfs::SHIELD_PERM_ALLOW_SCRIPTS,
				{ { "res://mod_b.txt", shield::vfs::SHIELD_ASSET_GENERIC, { 'M', 'O', 'D', 'B' } } },
				info));
		SHIELD_CHECK(build_embedded_test_archive(
				old_s4, build_mat, ed_seed, ed_pub, 4u,
				shield::vfs::SHIELD_PERM_ALLOW_SCRIPTS,
				{ { "res://old.txt", shield::vfs::SHIELD_ASSET_GENERIC, { 'O', 'L', 'D' } } },
				info));

		shield::vfs::ShieldVfsRegistry vfs(build_mat, ed_pub);
		SHIELD_CHECK(vfs.mount_archive(base_p.string(), true, false) == shield::vfs::ShieldMountStatus::OK);
		SHIELD_CHECK(vfs.mount_archive(mod_a.string(), false, false) == shield::vfs::ShieldMountStatus::OK);
		SHIELD_CHECK(vfs.mount_archive(mod_b.string(), false, false) == shield::vfs::ShieldMountStatus::OK);
		SHIELD_CHECK(vfs.mount_archive(mod_a.string(), false, false) == shield::vfs::ShieldMountStatus::ERR_ROLLBACK_SEQUENCE);
		SHIELD_CHECK(vfs.mount_archive(old_s4.string(), false, false) == shield::vfs::ShieldMountStatus::ERR_ROLLBACK_SEQUENCE);
		SHIELD_CHECK(vfs.has_virtual_path("res://base.txt"));
		SHIELD_CHECK(vfs.has_virtual_path("res://mod_a.txt"));
		SHIELD_CHECK(vfs.has_virtual_path("res://mod_b.txt"));

		// 分离清单 Ed25519 验签正反例
		const std::string manifest_raw = "{\"schema_version\":1,\"release_seq\":5}";
		uint8_t sig[64] = {};
		shield::crypto::ed25519_sign(ed_seed, ed_pub, reinterpret_cast<const uint8_t *>(manifest_raw.data()), manifest_raw.size(), sig);
		SHIELD_CHECK(vfs.verify_detached_signature(reinterpret_cast<const uint8_t *>(manifest_raw.data()), manifest_raw.size(), sig));
		sig[0] ^= 0x01u;
		SHIELD_CHECK(!vfs.verify_detached_signature(reinterpret_cast<const uint8_t *>(manifest_raw.data()), manifest_raw.size(), sig));
	}

	// 2. 端到端自动分包切片 slice_and_sign_release + verify_manifest_file + 篡改拦截
	{
		std::filesystem::path proj = p_work_dir / "slice_proj";
		std::filesystem::path out_dir = p_work_dir / "slice_out";
		std::filesystem::create_directories(proj / "src/framework/core");
		std::filesystem::create_directories(proj / "src/shared/scripts/routing");
		std::filesystem::create_directories(proj / "src/modules/sys/core");
		std::filesystem::create_directories(proj / "src/modules/game/alpha/stage");
		std::filesystem::create_directories(proj / "src/modules/game/alpha/chapters/beta/stage");

		auto write_str = [](const std::filesystem::path &p, const std::string &s) -> bool {
			return write_bytes_disk(p, std::vector<uint8_t>(s.begin(), s.end()));
		};
		SHIELD_CHECK(write_str(proj / "project.godot", "[application]\nconfig/name=\"Demo\"\n"));
		SHIELD_CHECK(write_str(proj / "src/framework/core/app.gd", "extends Node\nfunc boot_kernel() -> int:\n\treturn 1\n"));
		SHIELD_CHECK(write_str(proj / "src/shared/config/scene_paths.gd", "extends RefCounted\nconst HOME: String = \"ok\"\n"));
		SHIELD_CHECK(write_str(proj / "src/modules/sys/core/core_service.gd", "extends RefCounted\nstatic func ping() -> int:\n\treturn 0\n"));
		SHIELD_CHECK(write_str(proj / "src/modules/game/alpha/pack.json", "{\"id\":\"game_alpha\",\"stage\":\"on_demand\",\"dependencies\":[]}\n"));
		SHIELD_CHECK(write_str(proj / "src/modules/game/alpha/stage/alpha.gd", "extends Node\nfunc calc_alpha_score(x: int) -> int:\n\treturn x * 3 + 7\n"));
		SHIELD_CHECK(write_str(proj / "src/modules/game/alpha/chapters/beta/pack.json", "{\"id\":\"game_beta\",\"stage\":\"on_demand\",\"dependencies\":[\"game_alpha\"]}\n"));
		SHIELD_CHECK(write_str(proj / "src/modules/game/alpha/chapters/beta/stage/beta.gd", "extends Node\nfunc calc_beta_score(y: int) -> int:\n\treturn y * 5 + 11\n"));

		shield::cli::ShieldKeyBundle bundle;
		SHIELD_CHECK(bundle.generate_fresh());

		shield::cli::SliceOptions opts{};
		opts.input_dir = proj;
		opts.out_dir = out_dir;
		opts.platform = "macos";
		opts.release_seq = 3u;
		opts.cdn_mirrors = { "https://cdn.example.invalid/patch" };

		shield::cli::SliceReleaseSummary summary{};
		std::string err;
		SHIELD_CHECK(shield::cli::slice_and_sign_release(bundle, opts, summary, err));
		SHIELD_CHECK(std::filesystem::exists(summary.base_archive_path));
		SHIELD_CHECK(std::filesystem::exists(summary.manifest_path));
		SHIELD_CHECK(std::filesystem::exists(summary.signature_path));
		SHIELD_CHECK(summary.packs.size() == 3u);

		bool saw_base_boot = false;
		bool saw_alpha_on_demand = false;
		bool saw_beta_dep_alpha = false;
		for (const auto &pk : summary.packs) {
			if (pk.id == "base" && pk.stage == "boot" && pk.restart_required && pk.asset_count == 4u) {
				saw_base_boot = true;
			}
			if (pk.id == "game_alpha" && pk.stage == "on_demand" && !pk.restart_required && pk.asset_count == 2u) {
				saw_alpha_on_demand = true;
			}
			if (pk.id == "game_beta" && pk.stage == "on_demand" && !pk.restart_required && pk.asset_count == 2u) {
				for (const auto &d : pk.deps) {
					if (d == "game_alpha") saw_beta_dep_alpha = true;
				}
			}
		}
		SHIELD_CHECK(saw_base_boot);
		SHIELD_CHECK(saw_alpha_on_demand);
		SHIELD_CHECK(saw_beta_dep_alpha);

		uint32_t verified_packs = 0u;
		SHIELD_CHECK(shield::cli::verify_manifest_file(
				bundle, summary.manifest_path, summary.signature_path, out_dir / "packs", verified_packs, err));
		SHIELD_CHECK(verified_packs == 3u);

		// 篡改 manifest.json 单字节后验签必须失败
		std::vector<uint8_t> tampered_manifest;
		SHIELD_CHECK(read_bytes_disk(summary.manifest_path, tampered_manifest));
		tampered_manifest.back() = '\r';
		std::filesystem::path bad_m = p_work_dir / "bad_manifest.json";
		SHIELD_CHECK(write_bytes_disk(bad_m, tampered_manifest));
		SHIELD_CHECK(!shield::cli::verify_manifest_file(bundle, bad_m, summary.signature_path, {}, verified_packs, err));
	}

	// 3. Addressables slice_plan.json 切片、#@vm 同包落位、按包防回滚水位、纯资源包热解挂与 shield.map 符号锚定
	{
		std::filesystem::path proj = p_work_dir / "addr_proj";
		std::filesystem::path out_v1 = p_work_dir / "addr_out_v1";
		std::filesystem::path out_v2 = p_work_dir / "addr_out_v2";
		std::filesystem::path map_v1 = p_work_dir / "addr_v1.map";
		std::filesystem::path map_v2 = p_work_dir / "addr_v2.map";
		std::filesystem::create_directories(proj / "src/core");
		std::filesystem::create_directories(proj / "src/assets/arena");
		std::filesystem::create_directories(proj / "src/features/pvp");
		std::filesystem::create_directories(proj / "addressables");

		auto write_str = [](const std::filesystem::path &p, const std::string &s) -> bool {
			return write_bytes_disk(p, std::vector<uint8_t>(s.begin(), s.end()));
		};
		SHIELD_CHECK(write_str(proj / "project.godot", "[application]\nconfig/name=\"AddrDemo\"\n"));
		SHIELD_CHECK(write_str(proj / "src/core/boot.gd", "extends Node\nfunc start_core(v: int) -> int:\n\treturn v + 1\n"));
		SHIELD_CHECK(write_str(proj / "src/assets/arena/sky.gdshader", "shader_type spatial;\n"));
		SHIELD_CHECK(write_str(
				proj / "src/features/pvp/pvp_calc.gd",
				"extends RefCounted\n#@vm\nfunc eval_pvp_dmg(atk: int, def_v: int) -> int:\n\treturn atk * 2 - def_v\n"));
		SHIELD_CHECK(write_str(
				proj / "addressables/runtime_catalog.json",
				"{\"schema_version\":1,\"entries\":{\"arena/sky\":{\"path\":\"res://src/assets/arena/sky.gdshader\",\"group\":\"assets_arena\"}}}\n"));
		SHIELD_CHECK(write_str(
				proj / "addressables/slice_plan.json",
				"{\n"
				"  \"schema_version\": 1,\n"
				"  \"groups\": [\n"
				"    {\"id\": \"assets_arena\", \"stage\": \"on_demand\", \"ship_in_base\": false, \"restart_required\": false, \"allow_scripts\": false, \"dependencies\": [], \"prefixes\": [\"res://src/assets/arena/\"], \"files\": []},\n"
				"    {\"id\": \"gameplay_pvp\", \"stage\": \"on_demand\", \"ship_in_base\": false, \"restart_required\": false, \"allow_scripts\": true, \"dependencies\": [\"assets_arena\"], \"prefixes\": [\"res://src/features/pvp/\"], \"files\": []}\n"
				"  ]\n"
				"}\n"));

		shield::cli::ShieldKeyBundle bundle;
		SHIELD_CHECK(bundle.generate_fresh());

		shield::cli::SliceOptions opts1{};
		opts1.input_dir = proj;
		opts1.out_dir = out_v1;
		opts1.map_output_path = map_v1.string();
		opts1.release_seq = 1u;
		shield::cli::SliceReleaseSummary sum1{};
		std::string err;
		SHIELD_CHECK(shield::cli::slice_and_sign_release(bundle, opts1, sum1, err));

		std::filesystem::path arena_v1_spck;
		std::filesystem::path pvp_v1_spck;
		for (const auto &pk : sum1.packs) {
			if (pk.id == "assets_arena") {
				arena_v1_spck = out_v1 / pk.file;
				SHIELD_CHECK(pk.asset_count == 1u);
			} else if (pk.id == "gameplay_pvp") {
				pvp_v1_spck = out_v1 / pk.file;
				// pvp_calc.gd 加上随源脚本同包切片的 #@vm .vbc 字节码共 2 项资产
				SHIELD_CHECK(pk.asset_count == 2u);
			}
		}
		SHIELD_CHECK(std::filesystem::exists(arena_v1_spck));
		SHIELD_CHECK(std::filesystem::exists(pvp_v1_spck));

		// 热更 v2：新增函数并用 --pin-map 锁定 v1 已发布符号不漂移
		SHIELD_CHECK(write_str(
				proj / "src/features/pvp/pvp_calc.gd",
				"extends RefCounted\nfunc extra_helper(z: int) -> int:\n\treturn z + 9\n#@vm\nfunc eval_pvp_dmg(atk: int, def_v: int) -> int:\n\treturn atk * 3 - def_v\n"));
		shield::cli::SliceOptions opts2 = opts1;
		opts2.out_dir = out_v2;
		opts2.pin_map_path = map_v1.string();
		opts2.map_output_path = map_v2.string();
		opts2.release_seq = 2u;
		shield::cli::SliceReleaseSummary sum2{};
		SHIELD_CHECK(shield::cli::slice_and_sign_release(bundle, opts2, sum2, err));

		std::unordered_map<std::string, std::string> pinned1, pinned2;
		SHIELD_CHECK(shield::cli::SymbolMapVault::load_pinned_symbols(bundle, map_v1.string(), pinned1, err));
		SHIELD_CHECK(shield::cli::SymbolMapVault::load_pinned_symbols(bundle, map_v2.string(), pinned2, err));
		for (const auto &kv : pinned1) {
			SHIELD_CHECK(pinned2[kv.first] == kv.second);
		}

		std::filesystem::path pvp_v2_spck;
		for (const auto &pk : sum2.packs) {
			if (pk.id == "gameplay_pvp") pvp_v2_spck = out_v2 / pk.file;
		}
		SHIELD_CHECK(std::filesystem::exists(pvp_v2_spck));

		uint32_t verified_v1 = 0u, verified_v2 = 0u;
		SHIELD_CHECK(shield::cli::verify_manifest_file(bundle, sum1.manifest_path, sum1.signature_path, out_v1 / "packs", verified_v1, err));
		SHIELD_CHECK(verified_v1 == 3u);
		SHIELD_CHECK(shield::cli::verify_manifest_file(bundle, sum2.manifest_path, sum2.signature_path, out_v2 / "packs", verified_v2, err));
		SHIELD_CHECK(verified_v2 == 3u);

		// 使用内嵌白盒材料验证跨发版混合序号按包挂载与纯资源包运行期热解挂
		auto emb_mat = shield::crypto::BuildPolymorphicMaterial::load_embedded();
		uint8_t ed_seed[32] = {};
		uint8_t ed_pub[32] = {};
		SHIELD_CHECK(shield::cli::os_random_bytes(ed_seed, sizeof(ed_seed)));
		shield::crypto::ed25519_public_from_seed(ed_seed, ed_pub);

		std::filesystem::path wb_base = p_work_dir / "wb_base.spck";
		std::filesystem::path wb_arena_s1 = p_work_dir / "wb_arena_s1.spck";
		std::filesystem::path wb_pvp_s1 = p_work_dir / "wb_pvp_s1.spck";
		std::filesystem::path wb_pvp_s2 = p_work_dir / "wb_pvp_s2.spck";
		SyntheticArchiveInfo wb_info{};
		SHIELD_CHECK(build_embedded_test_archive(
				wb_base, emb_mat, ed_seed, ed_pub, 0u,
				shield::vfs::SHIELD_PERM_BASE_ARCHIVE | shield::vfs::SHIELD_PERM_ALLOW_SCRIPTS,
				{
					{ "res://.shield/baseline_manifest.json", shield::vfs::SHIELD_ASSET_GENERIC, { '{', '}' } },
					{ "res://addressables/runtime_catalog.json", shield::vfs::SHIELD_ASSET_GENERIC, { '{', '}' } },
				},
				wb_info));
		SHIELD_CHECK(build_embedded_test_archive(
				wb_arena_s1, emb_mat, ed_seed, ed_pub, 1u,
				shield::vfs::SHIELD_PERM_ASSETS_ONLY,
				{ { "res://src/assets/arena/sky.gdshader", shield::vfs::SHIELD_ASSET_GENERIC, { 'S', 'K', 'Y' } } },
				wb_info));
		SHIELD_CHECK(build_embedded_test_archive(
				wb_pvp_s1, emb_mat, ed_seed, ed_pub, 1u,
				shield::vfs::SHIELD_PERM_ALLOW_SCRIPTS,
				{ { "res://src/features/pvp/pvp_calc.gd", shield::vfs::SHIELD_ASSET_PROTECTED_CODE, { 'V', '1' } } },
				wb_info));
		SHIELD_CHECK(build_embedded_test_archive(
				wb_pvp_s2, emb_mat, ed_seed, ed_pub, 2u,
				shield::vfs::SHIELD_PERM_ALLOW_SCRIPTS,
				{ { "res://src/features/pvp/pvp_calc.gd", shield::vfs::SHIELD_ASSET_PROTECTED_CODE, { 'V', '2' } } },
				wb_info));

		shield::vfs::ShieldVfsRegistry vfs(emb_mat, ed_pub);
		SHIELD_CHECK(vfs.mount_archive(wb_base.string(), true, false) == shield::vfs::ShieldMountStatus::OK);
		SHIELD_CHECK(vfs.has_virtual_path("res://.shield/baseline_manifest.json"));
		SHIELD_CHECK(vfs.has_virtual_path("res://addressables/runtime_catalog.json"));

		// 先挂载 seq=2 的代码包 gameplay_pvp，再挂载未改动 seq=1 的纯资源包 assets_arena 必须成功
		SHIELD_CHECK(vfs.mount_pack_archive("gameplay_pvp", wb_pvp_s2.string()) == shield::vfs::ShieldMountStatus::OK);
		SHIELD_CHECK(vfs.mount_pack_archive("assets_arena", wb_arena_s1.string()) == shield::vfs::ShieldMountStatus::OK);
		SHIELD_CHECK(vfs.has_virtual_path("res://src/assets/arena/sky.gdshader"));
		// 同包回滚到 seq=1 必须被拒绝
		SHIELD_CHECK(vfs.mount_pack_archive("gameplay_pvp", wb_pvp_s1.string()) == shield::vfs::ShieldMountStatus::ERR_ROLLBACK_SEQUENCE);

		// 含脚本包与底包禁止运行期热卸载，纯资源包允许热卸载并在稍后重新挂载
		SHIELD_CHECK(!vfs.unmount_archive("gameplay_pvp"));
		SHIELD_CHECK(vfs.unmount_archive("assets_arena"));
		SHIELD_CHECK(!vfs.has_virtual_path("res://src/assets/arena/sky.gdshader"));
		SHIELD_CHECK(vfs.mount_pack_archive("assets_arena", wb_arena_s1.string()) == shield::vfs::ShieldMountStatus::OK);
		SHIELD_CHECK(vfs.has_virtual_path("res://src/assets/arena/sky.gdshader"));
	}
	return true;
}

} // namespace

int main(int argc, char **argv) {
	std::string binary_path = argc >= 2 ? argv[1] : "build/shield-cli/shield-demo";
	std::filesystem::path work_dir = std::filesystem::temp_directory_path() / "shield_verify_suite_work";
	std::error_code ec;
	std::filesystem::remove_all(work_dir, ec);
	std::filesystem::create_directories(work_dir, ec);

	bool ok = true;
	ok = ok && run_suite_a_crypto_vectors();
	ok = ok && run_suite_b_obfstr_and_binary_scan(binary_path);
	ok = ok && run_suite_c_archive_tamper_and_wipe(work_dir);
	ok = ok && run_suite_d_runtime_integrity(work_dir);
	ok = ok && run_suite_e_anti_enumeration(work_dir);
	ok = ok && run_suite_f_polymorphic_bridge_and_symbolication(work_dir);
	ok = ok && run_suite_g_generic_policy_and_auto_keep(work_dir);
	ok = ok && run_suite_h_pack_slicing_and_manifest_signing(work_dir);

	std::filesystem::remove_all(work_dir, ec);
	if (!ok) {
		std::cerr << "SHIELD_VERIFY_FAILED\n";
		return 1;
	}
	std::cout << "SHIELD_VERIFY_ALL_PASS\n";
	return 0;
}
