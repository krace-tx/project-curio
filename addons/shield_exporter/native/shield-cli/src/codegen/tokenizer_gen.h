#pragma once

#include "../codegen/whitebox_gen.h"
#include "../config/key_store.h"
#include <array>
#include <fstream>
#include <sstream>
#include <string>

namespace shield::cli {

/// 生成单次构建随机洗牌的词法标记与二进制序列化类型双向置换表头文件
inline bool generate_tokenizer_perm_cpp_header(const ShieldKeyBundle &p_bundle, const std::string &p_out_path) {
	uint8_t rnd[640];
	static constexpr uint8_t INFO[] = "SHIELD_TOKENIZER_SHUFFLE_V1";
	crypto::hkdf_sha256(p_bundle.build_seed, 32, p_bundle.root_seed, 32, INFO, sizeof(INFO) - 1, rnd, sizeof(rnd));

	std::array<uint8_t, 256> tok_enc{}, tok_dec{};
	for (int i = 0; i < 256; ++i) {
		tok_enc[i] = uint8_t(i);
	}
	for (int i = 255; i > 0; --i) {
		uint16_t r = uint16_t(rnd[(255 - i) * 2]) | (uint16_t(rnd[(255 - i) * 2 + 1]) << 8);
		int j = r % (i + 1);
		std::swap(tok_enc[i], tok_enc[j]);
	}
	for (int i = 0; i < 256; ++i) {
		tok_dec[tok_enc[i]] = uint8_t(i);
	}

	std::array<uint8_t, 64> var_enc{}, var_dec{};
	for (int i = 0; i < 64; ++i) {
		var_enc[i] = uint8_t(i);
	}
	// 保留 0 号 NIL 标签不动，将其余 Variant 序列化编号全部打乱以瘫痪外部二进制场景转存器
	for (int i = 63; i > 1; --i) {
		uint8_t r = rnd[512 + (63 - i)];
		int j = 1 + (r % i);
		std::swap(var_enc[i], var_enc[j]);
	}
	for (int i = 0; i < 64; ++i) {
		var_dec[var_enc[i]] = uint8_t(i);
	}
	crypto::secure_zero(rnd, sizeof(rnd));

	std::ostringstream out;
	out << "#pragma once\n\n";
	out << "#include <cstdint>\n\n";
	out << "namespace shield::generated {\n\n";

	auto emit_array = [&](const char *name, const uint8_t *arr, size_t count) {
		out << "static constexpr uint8_t " << name << "[" << count << "] = {\n\t";
		for (size_t i = 0; i < count; ++i) {
			out << "0x" << std::hex << std::setw(2) << std::setfill('0') << uint32_t(arr[i]) << "u";
			if (i + 1 < count) {
				out << ((i % 16 == 15) ? ",\n\t" : ", ");
			}
		}
		out << std::dec << "\n};\n\n";
	};

	emit_array("GDSCRIPT_TOKEN_ENCODE", tok_enc.data(), 256);
	emit_array("GDSCRIPT_TOKEN_DECODE", tok_dec.data(), 256);
	emit_array("VARIANT_BIN_TAG_ENCODE", var_enc.data(), 64);
	emit_array("VARIANT_BIN_TAG_DECODE", var_dec.data(), 64);

	out << "} // namespace shield::generated\n";

	std::ofstream ofs(p_out_path, std::ios::out | std::ios::trunc);
	if (!ofs.is_open()) {
		return false;
	}
	ofs << out.str();
	return ofs.good();
}

} // namespace shield::cli
