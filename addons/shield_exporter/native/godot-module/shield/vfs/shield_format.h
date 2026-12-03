// ==============================================================================
// 文件职责：.spck 加密归档二进制容器格式定义与域分离 Merkle 树原语
//
// 核心组件：
// 1. 容器布局常量：定义格式版本、16384 字节明文页大小、16 字节 AEAD 标签与密文步长、
//    160 字节包头、48 字节资产索引记录及 16 字节单文件内嵌尾部定位块长度。
// 2. ShieldArchiveHeader / ShieldAssetRecord / ShieldEmbeddedTrailer：提供零未定义
//    对齐行为的小端编解码方法，并定义底包与热更包权限掩码 ShieldPermissionFlags。
// 3. compute_expected_magic / compute_trailer_magic：基于 build_id 与掩码生成每次
//    构建唯一魔数，消除固定文件头特征。
// 4. hash_merkle_leaf / hash_merkle_parent：带域分离前缀字节的叶节点与父节点哈希，
//    防御 Merkle 第二原像攻击。
// ==============================================================================
#pragma once

#include "../crypto/chacha20_poly1305.h"
#include "../crypto/sha2.h"
#include "../crypto/siphash_salted.h"
#include <cstddef>
#include <cstdint>
#include <cstring>

namespace shield::vfs {

static constexpr uint32_t SHIELD_FORMAT_VERSION = 1u;
static constexpr uint32_t SHIELD_PAGE_SIZE = 16384u;
static constexpr uint32_t SHIELD_TAG_SIZE = 16u;
static constexpr uint32_t SHIELD_CIPHER_PAGE_STRIDE = SHIELD_PAGE_SIZE + SHIELD_TAG_SIZE;
static constexpr size_t SHIELD_HEADER_SIGNED_BYTES = 96u;
static constexpr size_t SHIELD_HEADER_TOTAL_BYTES = 160u;
static constexpr size_t SHIELD_ASSET_RECORD_BYTES = 48u;
static constexpr size_t SHIELD_EMBED_TRAILER_BYTES = 16u;

enum ShieldPermissionFlags : uint32_t {
	SHIELD_PERM_ASSETS_ONLY = 0u,
	SHIELD_PERM_ALLOW_SCRIPTS = 1u << 0,
	SHIELD_PERM_ALLOW_SCENES_WITH_INLINE_CODE = 1u << 1,
	SHIELD_PERM_BASE_ARCHIVE = 1u << 31,
};

/// 归档头 160 字节二进制协议结构，前 96 字节受离线私钥数字签名保护
struct ShieldArchiveHeader {
	uint64_t obfuscated_magic;
	uint32_t format_version;
	uint32_t permission_flags;
	uint64_t target_build_id;
	uint64_t patch_sequence;
	uint32_t asset_count;
	uint32_t total_page_count;
	uint64_t index_offset;
	uint64_t merkle_offset;
	uint64_t pages_offset;
	uint8_t merkle_root[32];
	uint8_t ed25519_sig[64];

	/// 按固定小端字节序将包头序列化为 160 字节连续数组
	void serialize(uint8_t r_buf[SHIELD_HEADER_TOTAL_BYTES]) const {
		crypto::store_le64(r_buf + 0, obfuscated_magic);
		crypto::store_le32(r_buf + 8, format_version);
		crypto::store_le32(r_buf + 12, permission_flags);
		crypto::store_le64(r_buf + 16, target_build_id);
		crypto::store_le64(r_buf + 24, patch_sequence);
		crypto::store_le32(r_buf + 32, asset_count);
		crypto::store_le32(r_buf + 36, total_page_count);
		crypto::store_le64(r_buf + 40, index_offset);
		crypto::store_le64(r_buf + 48, merkle_offset);
		crypto::store_le64(r_buf + 56, pages_offset);
		memcpy(r_buf + 64, merkle_root, 32);
		memcpy(r_buf + 96, ed25519_sig, 64);
	}

	/// 从 160 字节原始头部缓冲区反序列化还原包头字段
	static ShieldArchiveHeader deserialize(const uint8_t p_buf[SHIELD_HEADER_TOTAL_BYTES]) {
		ShieldArchiveHeader h{};
		h.obfuscated_magic = crypto::load_le64_unaligned(p_buf + 0);
		h.format_version = crypto::load_le32(p_buf + 8);
		h.permission_flags = crypto::load_le32(p_buf + 12);
		h.target_build_id = crypto::load_le64_unaligned(p_buf + 16);
		h.patch_sequence = crypto::load_le64_unaligned(p_buf + 24);
		h.asset_count = crypto::load_le32(p_buf + 32);
		h.total_page_count = crypto::load_le32(p_buf + 36);
		h.index_offset = crypto::load_le64_unaligned(p_buf + 40);
		h.merkle_offset = crypto::load_le64_unaligned(p_buf + 48);
		h.pages_offset = crypto::load_le64_unaligned(p_buf + 56);
		memcpy(h.merkle_root, p_buf + 64, 32);
		memcpy(h.ed25519_sig, p_buf + 96, 64);
		return h;
	}
};

enum ShieldAssetFlags : uint32_t {
	SHIELD_ASSET_GENERIC = 0u,
	SHIELD_ASSET_PROTECTED_CODE = 1u << 0,
	SHIELD_ASSET_TEXT_RESOURCE = 1u << 1,
};

/// 单条虚拟资产的 48 字节索引元数据与文件独立随机盐
struct ShieldAssetRecord {
	uint64_t path_hash;
	uint64_t data_offset;
	uint64_t plain_size;
	uint32_t first_page_index;
	uint32_t asset_flags;
	uint8_t asset_salt[16];

	/// 按小端字节序序列化单条资产索引记录供整表加密
	void serialize(uint8_t r_buf[SHIELD_ASSET_RECORD_BYTES]) const {
		crypto::store_le64(r_buf + 0, path_hash);
		crypto::store_le64(r_buf + 8, data_offset);
		crypto::store_le64(r_buf + 16, plain_size);
		crypto::store_le32(r_buf + 24, first_page_index);
		crypto::store_le32(r_buf + 28, asset_flags);
		memcpy(r_buf + 32, asset_salt, 16);
	}

	/// 从解密后的索引表缓冲区反序列化还原单条资产记录
	static ShieldAssetRecord deserialize(const uint8_t p_buf[SHIELD_ASSET_RECORD_BYTES]) {
		ShieldAssetRecord r{};
		r.path_hash = crypto::load_le64_unaligned(p_buf + 0);
		r.data_offset = crypto::load_le64_unaligned(p_buf + 8);
		r.plain_size = crypto::load_le64_unaligned(p_buf + 16);
		r.first_page_index = crypto::load_le32(p_buf + 24);
		r.asset_flags = crypto::load_le32(p_buf + 28);
		memcpy(r.asset_salt, p_buf + 32, 16);
		return r;
	}
};

/// 根据构建标识与掩码混洗生成单次构建专属包头魔数
inline uint64_t compute_expected_magic(uint64_t p_build_id, uint64_t p_magic_mask) {
	return (p_build_id ^ p_magic_mask) * 0x9E3779B97F4A7C15ULL;
}

/// 生成单文件内嵌模式追加在可执行文件末尾的混淆定位尾标魔数
inline uint64_t compute_trailer_magic(uint64_t p_build_id, uint64_t p_magic_mask) {
	return ((p_build_id ^ ~p_magic_mask) * 0xBF58476D1CE4E5B9ULL) ^ 0x94D049BB133111EBULL;
}

/// 单文件内嵌归档 16 字节尾部定位结构，消除固定 GDPC 尾标特征
struct ShieldEmbeddedTrailer {
	uint64_t archive_start_offset;
	uint64_t obfuscated_trailer_magic;

	void serialize(uint8_t r_buf[SHIELD_EMBED_TRAILER_BYTES]) const {
		crypto::store_le64(r_buf + 0, archive_start_offset);
		crypto::store_le64(r_buf + 8, obfuscated_trailer_magic);
	}

	static ShieldEmbeddedTrailer deserialize(const uint8_t p_buf[SHIELD_EMBED_TRAILER_BYTES]) {
		ShieldEmbeddedTrailer t{};
		t.archive_start_offset = crypto::load_le64_unaligned(p_buf + 0);
		t.obfuscated_trailer_magic = crypto::load_le64_unaligned(p_buf + 8);
		return t;
	}
};

/// 计算带序号与叶子域前缀的单页密文节点摘要
inline void hash_merkle_leaf(uint32_t p_leaf_index, const uint8_t *p_cipher_and_tag, size_t p_len, uint8_t r_hash[32]) {
	// 叶子节点与内部节点分离前缀域，防御哈希树二阶原像伪造
	uint8_t prefix[5];
	prefix[0] = 0x00u;
	crypto::store_le32(prefix + 1, p_leaf_index);
	crypto::Sha256Ctx ctx;
	ctx.init();
	ctx.update(prefix, sizeof(prefix));
	ctx.update(p_cipher_and_tag, p_len);
	ctx.finalize(r_hash);
}

/// 计算带内部节点域前缀的左右子节点父级摘要
inline void hash_merkle_parent(const uint8_t p_left[32], const uint8_t p_right[32], uint8_t r_hash[32]) {
	uint8_t prefix = 0x01u;
	crypto::Sha256Ctx ctx;
	ctx.init();
	ctx.update(&prefix, 1);
	ctx.update(p_left, 32);
	ctx.update(p_right, 32);
	ctx.finalize(r_hash);
}

} // namespace shield::vfs
