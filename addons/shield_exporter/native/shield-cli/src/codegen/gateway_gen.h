#pragma once

#include "../codegen/whitebox_gen.h"
#include "../config/key_store.h"
#include <algorithm>
#include <fstream>
#include <sstream>
#include <string>
#include <unordered_map>
#include <vector>

namespace shield::cli {

/// 引擎原生方法名与随机化无符号整数调用令牌的双向注册表
struct GatewaySlotTable {
	std::vector<std::string> slot_methods;
	std::vector<uint32_t> slot_tokens;
	std::unordered_map<std::string, uint32_t> method_to_token;
	uint32_t token_xor_mask = 0;

	/// 对配置的引擎网关方法列表执行随机洗牌并分配唯一 32 位掩码令牌
	static GatewaySlotTable derive(const ShieldKeyBundle &p_bundle, const std::vector<std::string> &p_methods) {
		GatewaySlotTable tbl{};
		tbl.slot_methods = p_methods;
		if (tbl.slot_methods.empty()) {
			return tbl;
		}

		uint8_t rnd_buf[256];
		static constexpr uint8_t INFO[] = "SHIELD_GATEWAY_SLOTS_V1";
		crypto::hkdf_sha256(p_bundle.build_seed, 32, p_bundle.root_seed, 32, INFO, sizeof(INFO) - 1, rnd_buf, sizeof(rnd_buf));
		tbl.token_xor_mask = crypto::load_le32(rnd_buf) | 0x10204081u;

		for (size_t i = tbl.slot_methods.size() - 1; i > 0; --i) {
			uint32_t r = crypto::load_le32(rnd_buf + 4 + ((i * 4) % 240));
			size_t j = r % (i + 1);
			std::swap(tbl.slot_methods[i], tbl.slot_methods[j]);
		}

		tbl.slot_tokens.resize(tbl.slot_methods.size());
		for (size_t slot = 0; slot < tbl.slot_methods.size(); ++slot) {
			uint8_t slot_msg[12];
			memcpy(slot_msg, "GWSLOT01", 8);
			crypto::store_le32(slot_msg + 8, uint32_t(slot));
			uint8_t digest[32];
			crypto::hmac_sha256(p_bundle.build_seed, 32, slot_msg, sizeof(slot_msg), digest);
			// 高 24 位取伪随机指纹、低 8 位异或嵌入槽位序号以兼顾混淆度与常数级无冲突寻址
			uint32_t token = (crypto::load_le32(digest) & 0xFFFFFF00u) | uint8_t(slot ^ (tbl.token_xor_mask & 0xFFu));
			tbl.slot_tokens[slot] = token;
			tbl.method_to_token[tbl.slot_methods[slot]] = token;
		}
		crypto::secure_zero(rnd_buf, sizeof(rnd_buf));
		return tbl;
	}
};

/// 输出引擎侧无明文字符串锚点的数字网关槽位解析 C++ 头文件
inline bool generate_gateway_cpp_header(
		const ShieldKeyBundle &p_bundle,
		const std::vector<std::string> &p_methods,
		const std::string &p_out_path) {
	GatewaySlotTable tbl = GatewaySlotTable::derive(p_bundle, p_methods);
	crypto::BuildPolymorphicMaterial mat = p_bundle.derive_polymorphic_material();

	std::ostringstream out;
	out << "#pragma once\n\n";
	out << "#include <cstddef>\n";
	out << "#include <cstdint>\n\n";
	out << "namespace shield::generated {\n\n";
	out << "static constexpr size_t GATEWAY_SLOT_COUNT = " << tbl.slot_methods.size() << "u;\n\n";

	out << "static constexpr uint32_t GATEWAY_EXPECTED_TOKENS[GATEWAY_SLOT_COUNT > 0 ? GATEWAY_SLOT_COUNT : 1] = {\n\t";
	if (tbl.slot_tokens.empty()) {
		out << "0u";
	} else {
		for (size_t i = 0; i < tbl.slot_tokens.size(); ++i) {
			out << hex_u32(tbl.slot_tokens[i] ^ tbl.token_xor_mask);
			if (i + 1 < tbl.slot_tokens.size()) {
				out << ", ";
			}
		}
	}
	out << "\n};\n\n";

	out << "static constexpr uint64_t GATEWAY_METHOD_HASHES[GATEWAY_SLOT_COUNT > 0 ? GATEWAY_SLOT_COUNT : 1] = {\n\t";
	if (tbl.slot_methods.empty()) {
		out << "0ULL";
	} else {
		for (size_t i = 0; i < tbl.slot_methods.size(); ++i) {
			uint64_t mh = crypto::siphash24(
					reinterpret_cast<const uint8_t *>(tbl.slot_methods[i].data()),
					tbl.slot_methods[i].size(),
					mat.sip_k0,
					mat.sip_k1);
			out << hex_u64(mh);
			if (i + 1 < tbl.slot_methods.size()) {
				out << ", ";
			}
		}
	}
	out << "\n};\n\n";

	out << "/// 校验脚本传入的混淆调用令牌并还原为内部连续槽位下标\n";
	out << "inline int32_t resolve_gateway_slot(uint32_t p_call_token) {\n";
	out << "\tif constexpr (GATEWAY_SLOT_COUNT == 0) return -1;\n";
	out << "\tuint32_t mask = " << hex_u32(tbl.token_xor_mask) << ";\n";
	out << "\tuint32_t slot = (p_call_token ^ mask) & 0xFFu;\n";
	out << "\tif (slot >= GATEWAY_SLOT_COUNT) return -1;\n";
	out << "\tuint32_t expected = GATEWAY_EXPECTED_TOKENS[slot] ^ mask;\n";
	out << "\treturn (expected == p_call_token) ? int32_t(slot) : -1;\n";
	out << "}\n\n";
	out << "} // namespace shield::generated\n";

	std::ofstream ofs(p_out_path, std::ios::out | std::ios::trunc);
	if (!ofs.is_open()) {
		return false;
	}
	ofs << out.str();
	return ofs.good();
}

} // namespace shield::cli
