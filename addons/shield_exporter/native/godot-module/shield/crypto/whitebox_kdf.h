// ==============================================================================
// 文件职责：多态白盒密钥网络求值与分级会话密钥派生层
//
// 核心组件：
// 1. BuildPolymorphicMaterial：从 shield_polymorphic.gen.h 的混合布尔算术函数中提取
//    当次构建固化的 build_id、魔数掩码与路径散列盐值，未生成头时提供编译回退桩。
// 2. load_embedded_verify_pubkey：在栈上动态拼装分片存储的 32 字节 Ed25519 验证公钥。
// 3. evaluate_embedded_whitebox：以构建号与补丁序列号驱动内嵌白盒网络计算根材料。
// 4. derive_index_key_and_nonce / derive_asset_page_key_and_nonce：将包头验签与运行
//    时完整性偏差无分支异或耦合进 HKDF 密钥派生，任何篡改均导致索引与数据页解出乱码。
// ==============================================================================
#pragma once

#include "chacha20_poly1305.h"
#include "obf_str.h"
#include "sha2.h"
#include <cstddef>
#include <cstdint>
#include <cstring>

#if __has_include("../generated/shield_polymorphic.gen.h")
#include "../generated/shield_polymorphic.gen.h"
#define SHIELD_HAS_GENERATED_POLYMORPHIC 1
#endif

namespace shield::crypto {

#ifndef SHIELD_HAS_GENERATED_POLYMORPHIC
// 未生成多态头文件前提供回退桩实现以保障模块独立静态检查通过
namespace generated_fallback {
inline uint64_t get_build_id() { return 0x534849454C443030ULL; }
inline uint64_t get_magic_mask() { return 0xA9C35E1782B4D06FULL; }
inline void get_path_siphash_salt(uint64_t &r_k0, uint64_t &r_k1) {
	r_k0 = 0x0706050403020100ULL;
	r_k1 = 0x0f0e0d0c0b0a0908ULL;
}
inline void evaluate_whitebox_root(const uint8_t p_context[16], uint8_t r_secret[32]) {
	static constexpr auto FALLBACK_LBL = SHIELD_OBF_STR("SHIELD_FALLBACK", 0x9E3779B97F4A7C15ULL);
	char lbl_buf[sizeof("SHIELD_FALLBACK")];
	FALLBACK_LBL.decode(lbl_buf);
	hmac_sha256(p_context, 16, reinterpret_cast<const uint8_t *>(lbl_buf), FALLBACK_LBL.length(), r_secret);
	secure_zero(lbl_buf, sizeof(lbl_buf));
}
inline void reconstruct_verify_pubkey(uint8_t r_pubkey[32]) {
	memset(r_pubkey, 0, 32);
}
} // namespace generated_fallback
#endif

/// 单次构建固化的多态标识、魔数混淆掩码与路径散列盐值集合
struct BuildPolymorphicMaterial {
	uint64_t build_id;
	uint64_t magic_mask;
	uint64_t sip_k0;
	uint64_t sip_k1;

	/// 从自动生成的混合布尔算术多态函数中提取当前构建参数
	static BuildPolymorphicMaterial load_embedded() {
		BuildPolymorphicMaterial m{};
#ifdef SHIELD_HAS_GENERATED_POLYMORPHIC
		m.build_id = shield::generated::get_build_id();
		m.magic_mask = shield::generated::get_magic_mask();
		shield::generated::get_path_siphash_salt(m.sip_k0, m.sip_k1);
#else
		m.build_id = generated_fallback::get_build_id();
		m.magic_mask = generated_fallback::get_magic_mask();
		generated_fallback::get_path_siphash_salt(m.sip_k0, m.sip_k1);
#endif
		return m;
	}
};

/// 在栈上动态拼装打散存储的 32 字节非对称验证公钥
inline void load_embedded_verify_pubkey(uint8_t r_pubkey[32]) {
#ifdef SHIELD_HAS_GENERATED_POLYMORPHIC
	shield::generated::reconstruct_verify_pubkey(r_pubkey);
#else
	generated_fallback::reconstruct_verify_pubkey(r_pubkey);
#endif
}

/// 驱动内嵌四维掩码白盒查找表计算当前归档的根派生材料
inline void evaluate_embedded_whitebox(uint64_t p_build_id, uint64_t p_patch_sequence, uint8_t r_master_material[32]) {
	// 仅以包头公开元数据驱动白盒求值以消除密文哈希树与加密密钥间的循环依赖
	uint8_t folded_ctx[16];
	store_le64(folded_ctx + 0, p_build_id);
	store_le64(folded_ctx + 8, p_patch_sequence ^ 0xA55A3C69F00DBABEULL);
#ifdef SHIELD_HAS_GENERATED_POLYMORPHIC
	shield::generated::evaluate_whitebox_root(folded_ctx, r_master_material);
#else
	generated_fallback::evaluate_whitebox_root(folded_ctx, r_master_material);
#endif
	secure_zero(folded_ctx, sizeof(folded_ctx));
}

/// 融合白盒根材料与包头完整性偏差摘要派生资产索引表解密密钥与随机数
inline void derive_index_key_and_nonce(
		const uint8_t p_master_material[32],
		uint64_t p_build_id,
		uint64_t p_patch_sequence,
		uint64_t p_obfuscated_magic,
		const uint8_t p_tamper_accumulator[32],
		uint8_t r_key[32],
		uint8_t r_nonce[12]) {
	uint8_t salt[24];
	store_le64(salt + 0, p_build_id);
	store_le64(salt + 8, p_patch_sequence);
	store_le64(salt + 16, p_obfuscated_magic);

	uint8_t ikm[32];
	for (int i = 0; i < 32; ++i) {
		// 将包头签名与完整性校验偏差无分支耦合进索引表密钥材料
		ikm[i] = p_master_material[i] ^ p_tamper_accumulator[i];
	}
	uint8_t okm[44];
	static constexpr auto INDEX_INFO = SHIELD_OBF_STR("SHIELD_INDEX_AEAD_V1", 0x517CC1B727220A95ULL);
	char info_buf[sizeof("SHIELD_INDEX_AEAD_V1")];
	INDEX_INFO.decode(info_buf);
	hkdf_sha256(salt, sizeof(salt), ikm, sizeof(ikm), reinterpret_cast<const uint8_t *>(info_buf), INDEX_INFO.length(), okm, sizeof(okm));
	secure_zero(info_buf, sizeof(info_buf));
	memcpy(r_key, okm, 32);
	memcpy(r_nonce, okm + 32, 12);
	secure_zero(ikm, sizeof(ikm));
	secure_zero(okm, sizeof(okm));
}

/// 融合数据池物理偏移、文件随机盐、全局页序号与实时校验偏差派生单页专属密钥与随机数
inline void derive_asset_page_key_and_nonce(
		const uint8_t p_master_material[32],
		uint64_t p_data_offset,
		const uint8_t p_asset_salt[16],
		uint32_t p_global_page_index,
		const uint8_t p_tamper_accumulator[32],
		uint8_t r_key[32],
		uint8_t r_nonce[12]) {
	uint8_t ikm[32];
	for (int i = 0; i < 32; ++i) {
		ikm[i] = p_master_material[i] ^ p_tamper_accumulator[i];
	}
	uint8_t info[20];
	store_le64(info + 0, p_data_offset);
	store_le32(info + 8, p_global_page_index);
	static constexpr auto PAGE_TAG = SHIELD_OBF_STR("SPG2", 0xD6E8FEB86659FD93ULL);
	char tag_buf[sizeof("SPG2")];
	PAGE_TAG.decode(tag_buf);
	memcpy(info + 12, tag_buf, PAGE_TAG.length());
	secure_zero(tag_buf, sizeof(tag_buf));
	store_le32(info + 16, p_global_page_index ^ 0x5A5AA5A5u);

	uint8_t okm[44];
	hkdf_sha256(p_asset_salt, 16, ikm, sizeof(ikm), info, sizeof(info), okm, sizeof(okm));
	memcpy(r_key, okm, 32);
	memcpy(r_nonce, okm + 32, 12);

	secure_zero(ikm, sizeof(ikm));
	secure_zero(okm, sizeof(okm));
}

/// 构造绑定物理偏移、全局页序号与明文长度的 16 字节附加认证数据，支持重映射别名共享单份密文页
inline void format_page_aad(uint64_t p_data_offset, uint32_t p_global_page_index, uint32_t p_plain_len, uint8_t r_aad[16]) {
	store_le64(r_aad + 0, p_data_offset);
	store_le32(r_aad + 8, p_global_page_index);
	store_le32(r_aad + 12, p_plain_len);
}

} // namespace shield::crypto
