#pragma once

#include "../config/key_store.h"
#include <array>
#include <fstream>
#include <iomanip>
#include <sstream>
#include <string>

namespace shield::cli {

/// 四维非线性置换表及构建期随机加性与异或盲化掩码参数
struct WhiteboxTables {
	uint32_t raw_sbox[4][256];
	uint32_t xor_mask[4];
	uint32_t add_mask[4];

	~WhiteboxTables() {
		crypto::secure_zero(raw_sbox, sizeof(raw_sbox));
		crypto::secure_zero(xor_mask, sizeof(xor_mask));
		crypto::secure_zero(add_mask, sizeof(add_mask));
	}

	/// 由离线根种子与单次构建种子派生原始置换真值表及双重保护掩码
	static WhiteboxTables derive(const ShieldKeyBundle &p_bundle) {
		WhiteboxTables wb{};
		uint8_t prk[32];
		crypto::hmac_sha256(p_bundle.build_seed, 32, p_bundle.root_seed, 32, prk);

		uint8_t mask_bytes[32];
		static constexpr uint8_t MASK_INFO[] = "SHIELD_WB_MASKS_V1";
		crypto::hkdf_sha256(p_bundle.build_seed, 32, prk, 32, MASK_INFO, sizeof(MASK_INFO) - 1, mask_bytes, sizeof(mask_bytes));
		for (int t = 0; t < 4; ++t) {
			wb.xor_mask[t] = crypto::load_le32(mask_bytes + t * 4);
			wb.add_mask[t] = crypto::load_le32(mask_bytes + 16 + t * 4);
		}

		for (uint32_t t = 0; t < 4; ++t) {
			for (uint32_t x = 0; x < 256; ++x) {
				uint8_t msg[8] = { 'W', 'B', 'T', '1', uint8_t(t), uint8_t(x), uint8_t(t ^ x), 0xA5u };
				uint8_t digest[32];
				crypto::hmac_sha256(prk, 32, msg, sizeof(msg), digest);
				wb.raw_sbox[t][x] = crypto::load_le32(digest);
			}
		}
		crypto::secure_zero(prk, sizeof(prk));
		crypto::secure_zero(mask_bytes, sizeof(mask_bytes));
		return wb;
	}

	/// 在打包端直接查原始置换表求值，确保产出与运行端解掩码算术完全一致的主密钥材料
	void evaluate_direct(const uint8_t p_context[16], uint8_t r_secret[32]) const {
		for (uint32_t word_idx = 0; word_idx < 8; ++word_idx) {
			uint8_t b0 = p_context[(word_idx * 2 + 0) & 15] ^ uint8_t(word_idx * 0x1Du);
			uint8_t b1 = p_context[(word_idx * 2 + 1) & 15] ^ uint8_t(word_idx * 0x37u);
			uint8_t b2 = p_context[(word_idx * 3 + 2) & 15] ^ uint8_t(word_idx * 0x5Bu);
			uint8_t b3 = p_context[(word_idx * 5 + 3) & 15] ^ uint8_t(word_idx * 0x9Eu);

			uint32_t v0 = raw_sbox[0][b0];
			uint32_t v1 = raw_sbox[1][b1];
			uint32_t v2 = raw_sbox[2][b2];
			uint32_t v3 = raw_sbox[3][b3];

			uint32_t acc = ((v0 + v1) ^ crypto::rotl32(v2, 11)) + crypto::rotl32(v3, 23);
			crypto::store_le32(r_secret + word_idx * 4, acc);
		}
	}
};

/// 结合构建标识与补丁序列号在打包期计算当前归档的白盒主密钥材料
inline void evaluate_bundle_master_material(
		const ShieldKeyBundle &p_bundle,
		uint64_t p_build_id,
		uint64_t p_patch_sequence,
		uint8_t r_master_material[32]) {
	uint8_t folded_ctx[16];
	crypto::store_le64(folded_ctx + 0, p_build_id);
	crypto::store_le64(folded_ctx + 8, p_patch_sequence ^ 0xA55A3C69F00DBABEULL);

	WhiteboxTables wb = WhiteboxTables::derive(p_bundle);
	wb.evaluate_direct(folded_ctx, r_master_material);
	crypto::secure_zero(folded_ctx, sizeof(folded_ctx));
}

inline std::string hex_u32(uint32_t v) {
	std::ostringstream oss;
	oss << "0x" << std::hex << std::setw(8) << std::setfill('0') << v << "u";
	return oss.str();
}

inline std::string hex_u64(uint64_t v) {
	std::ostringstream oss;
	oss << "0x" << std::hex << std::setw(16) << std::setfill('0') << v << "ULL";
	return oss.str();
}

/// 生成供引擎静态编译的混合布尔算术掩码表、构建标识与分片验证公钥 C++ 头文件
inline bool generate_polymorphic_cpp_header(const ShieldKeyBundle &p_bundle, const std::string &p_out_header_path) {
	crypto::BuildPolymorphicMaterial mat = p_bundle.derive_polymorphic_material();
	WhiteboxTables wb = WhiteboxTables::derive(p_bundle);

	uint8_t const_masks[64];
	static constexpr uint8_t CM_INFO[] = "SHIELD_CONST_MBA_MASKS_V1";
	crypto::hkdf_sha256(p_bundle.build_seed, 32, p_bundle.root_seed, 32, CM_INFO, sizeof(CM_INFO) - 1, const_masks, sizeof(const_masks));

	uint64_t m_build = crypto::load_le64_unaligned(const_masks + 0);
	uint64_t m_magic = crypto::load_le64_unaligned(const_masks + 8);
	uint64_t m_sip0 = crypto::load_le64_unaligned(const_masks + 16);
	uint64_t m_sip1 = crypto::load_le64_unaligned(const_masks + 24);

	std::ostringstream out;
	out << "#pragma once\n\n";
	out << "#include <cstdint>\n";
	out << "#include <cstring>\n\n";
	out << "namespace shield::generated {\n\n";

	out << "// 用混合布尔算术恒等式替代裸位运算以干扰反编译器常量折叠与大模型代数化简\n";
	out << "inline uint32_t mba_xor32(uint32_t x, uint32_t y) {\n";
	out << "\treturn (x | y) - (x & y);\n";
	out << "}\n\n";

	out << "inline uint32_t mba_sub32(uint32_t x, uint32_t y) {\n";
	out << "\treturn (x ^ ~y) + 2u * (x & ~y) + 1u;\n";
	out << "}\n\n";

	out << "inline uint64_t mba_xor64(uint64_t x, uint64_t y) {\n";
	out << "\treturn (x + y) - 2ULL * (x & y);\n";
	out << "}\n\n";

	out << "inline uint64_t get_build_id() {\n";
	out << "\tvolatile uint64_t a = " << hex_u64(mat.build_id ^ m_build) << ";\n";
	out << "\tvolatile uint64_t b = " << hex_u64(m_build) << ";\n";
	out << "\treturn mba_xor64(a, b);\n";
	out << "}\n\n";

	out << "inline uint64_t get_magic_mask() {\n";
	out << "\tvolatile uint64_t a = " << hex_u64(mat.magic_mask ^ m_magic) << ";\n";
	out << "\tvolatile uint64_t b = " << hex_u64(m_magic) << ";\n";
	out << "\treturn mba_xor64(a, b);\n";
	out << "}\n\n";

	out << "inline void get_path_siphash_salt(uint64_t &r_k0, uint64_t &r_k1) {\n";
	out << "\tvolatile uint64_t a0 = " << hex_u64(mat.sip_k0 ^ m_sip0) << ";\n";
	out << "\tvolatile uint64_t a1 = " << hex_u64(mat.sip_k1 ^ m_sip1) << ";\n";
	out << "\tr_k0 = mba_xor64(a0, " << hex_u64(m_sip0) << ");\n";
	out << "\tr_k1 = mba_xor64(a1, " << hex_u64(m_sip1) << ");\n";
	out << "}\n\n";

	out << "inline void reconstruct_verify_pubkey(uint8_t r_pubkey[32]) {\n";
	// 将验证公钥打散为掩码算术恢复，消除只读数据段连续公钥特征以防二进制替换
	for (int i = 0; i < 8; ++i) {
		uint32_t pk_w = crypto::load_le32(p_bundle.ed25519_pubkey + i * 4);
		uint32_t mask_w = crypto::load_le32(const_masks + 32 + i * 4);
		uint32_t enc_w = (pk_w + mask_w) ^ 0xC3A5693Cu;
		out << "\t{\n";
		out << "\t\tvolatile uint32_t c = " << hex_u32(enc_w) << ";\n";
		out << "\t\tuint32_t w = mba_sub32(mba_xor32(c, 0xC3A5693Cu), " << hex_u32(mask_w) << ");\n";
		out << "\t\tr_pubkey[" << (i * 4 + 0) << "] = uint8_t(w);\n";
		out << "\t\tr_pubkey[" << (i * 4 + 1) << "] = uint8_t(w >> 8);\n";
		out << "\t\tr_pubkey[" << (i * 4 + 2) << "] = uint8_t(w >> 16);\n";
		out << "\t\tr_pubkey[" << (i * 4 + 3) << "] = uint8_t(w >> 24);\n";
		out << "\t}\n";
	}
	out << "}\n\n";

	// 查找表经加性与异或双重掩码盲化后输出以防只读段暴露原始置换真值
	out << "static constexpr uint32_t WB_MASKED_TABLE[4][256] = {\n";
	for (int t = 0; t < 4; ++t) {
		out << "\t{\n\t\t";
		for (int x = 0; x < 256; ++x) {
			uint32_t encoded = (wb.raw_sbox[t][x] + wb.add_mask[t]) ^ wb.xor_mask[t];
			out << hex_u32(encoded);
			if (x + 1 < 256) {
				out << ((x % 8 == 7) ? ",\n\t\t" : ", ");
			}
		}
		out << "\n\t}" << (t + 1 < 4 ? ",\n" : "\n");
	}
	out << "};\n\n";

	out << "inline uint32_t wb_rotl32(uint32_t x, int n) {\n";
	out << "\treturn (x << n) | (x >> (32 - n));\n";
	out << "}\n\n";

	out << "inline void evaluate_whitebox_root(const uint8_t p_context[16], uint8_t r_secret[32]) {\n";
	out << "\tstatic constexpr uint32_t XM[4] = { "
		<< hex_u32(wb.xor_mask[0]) << ", " << hex_u32(wb.xor_mask[1]) << ", "
		<< hex_u32(wb.xor_mask[2]) << ", " << hex_u32(wb.xor_mask[3]) << " };\n";
	out << "\tstatic constexpr uint32_t AM[4] = { "
		<< hex_u32(wb.add_mask[0]) << ", " << hex_u32(wb.add_mask[1]) << ", "
		<< hex_u32(wb.add_mask[2]) << ", " << hex_u32(wb.add_mask[3]) << " };\n";
	out << "\tfor (uint32_t i = 0; i < 8; ++i) {\n";
	out << "\t\tuint8_t b0 = p_context[(i * 2u + 0u) & 15u] ^ uint8_t(i * 0x1Du);\n";
	out << "\t\tuint8_t b1 = p_context[(i * 2u + 1u) & 15u] ^ uint8_t(i * 0x37u);\n";
	out << "\t\tuint8_t b2 = p_context[(i * 3u + 2u) & 15u] ^ uint8_t(i * 0x5Bu);\n";
	out << "\t\tuint8_t b3 = p_context[(i * 5u + 3u) & 15u] ^ uint8_t(i * 0x9Eu);\n";
	out << "\t\tuint32_t v0 = mba_sub32(mba_xor32(WB_MASKED_TABLE[0][b0], XM[0]), AM[0]);\n";
	out << "\t\tuint32_t v1 = mba_sub32(mba_xor32(WB_MASKED_TABLE[1][b1], XM[1]), AM[1]);\n";
	out << "\t\tuint32_t v2 = mba_sub32(mba_xor32(WB_MASKED_TABLE[2][b2], XM[2]), AM[2]);\n";
	out << "\t\tuint32_t v3 = mba_sub32(mba_xor32(WB_MASKED_TABLE[3][b3], XM[3]), AM[3]);\n";
	out << "\t\tuint32_t sum01 = (v0 ^ v1) + 2u * (v0 & v1);\n";
	out << "\t\tuint32_t mix = mba_xor32(sum01, wb_rotl32(v2, 11));\n";
	out << "\t\tuint32_t r23 = wb_rotl32(v3, 23);\n";
	out << "\t\tuint32_t acc = (mix ^ r23) + 2u * (mix & r23);\n";
	out << "\t\tr_secret[i * 4u + 0u] = uint8_t(acc);\n";
	out << "\t\tr_secret[i * 4u + 1u] = uint8_t(acc >> 8);\n";
	out << "\t\tr_secret[i * 4u + 2u] = uint8_t(acc >> 16);\n";
	out << "\t\tr_secret[i * 4u + 3u] = uint8_t(acc >> 24);\n";
	out << "\t}\n";
	out << "}\n\n";

	out << "} // namespace shield::generated\n";

	std::ofstream ofs(p_out_header_path, std::ios::out | std::ios::trunc);
	if (!ofs.is_open()) {
		return false;
	}
	ofs << out.str();
	return ofs.good();
}

} // namespace shield::cli
