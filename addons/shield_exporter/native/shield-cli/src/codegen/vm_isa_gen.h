#pragma once

#include "../codegen/whitebox_gen.h"
#include "../config/key_store.h"
#include <array>
#include <fstream>
#include <sstream>
#include <string>

namespace shield::cli {

static constexpr size_t SHIELD_VM_LOGICAL_OP_COUNT = 20u;

/// 单次构建随机洗牌后的虚拟机操作码双向映射表与立即数掩码
struct VmIsaSpec {
	std::array<uint8_t, SHIELD_VM_LOGICAL_OP_COUNT> logical_to_wire{};
	std::array<uint8_t, 256> wire_to_logical{};
	uint64_t imm_xor_mask = 0;
	uint32_t decode_xor_key = 0;

	/// 基于构建种子执行确定性洗牌，为逻辑指令分配互不冲突的随机字节编码
	static VmIsaSpec derive(const ShieldKeyBundle &p_bundle) {
		VmIsaSpec spec{};
		spec.wire_to_logical.fill(0xFFu);

		uint8_t stream[544];
		static constexpr uint8_t INFO[] = "SHIELD_VM_ISA_SHUFFLE_V1";
		crypto::hkdf_sha256(p_bundle.build_seed, 32, p_bundle.root_seed, 32, INFO, sizeof(INFO) - 1, stream, sizeof(stream));

		spec.imm_xor_mask = crypto::load_le64_unaligned(stream + 0);
		spec.decode_xor_key = crypto::load_le32(stream + 8) | 1u;

		std::array<uint8_t, 256> perm{};
		for (int i = 0; i < 256; ++i) {
			perm[i] = uint8_t(i);
		}
		// 反向洗牌将逻辑指令打散至全 256 字节空间，其余 236 个编码留作非法陷阱指令
		for (int i = 255; i > 0; --i) {
			uint16_t rnd = uint16_t(stream[16 + (255 - i) * 2]) | (uint16_t(stream[17 + (255 - i) * 2]) << 8);
			int j = rnd % (i + 1);
			uint8_t tmp = perm[i];
			perm[i] = perm[j];
			perm[j] = tmp;
		}

		for (size_t op = 0; op < SHIELD_VM_LOGICAL_OP_COUNT; ++op) {
			uint8_t wire = perm[op];
			spec.logical_to_wire[op] = wire;
			spec.wire_to_logical[wire] = uint8_t(op);
		}
		crypto::secure_zero(stream, sizeof(stream));
		return spec;
	}
};

/// 输出多态虚拟机解码查表与立即数脱敏 C++ 头文件至引擎生成区
inline bool generate_vm_isa_cpp_header(const ShieldKeyBundle &p_bundle, const std::string &p_out_path) {
	VmIsaSpec spec = VmIsaSpec::derive(p_bundle);
	std::ostringstream out;
	out << "#pragma once\n\n";
	out << "#include <cstdint>\n\n";
	out << "namespace shield::generated {\n\n";
	out << "static constexpr uint8_t VM_MASKED_DECODE_TABLE[256] = {\n\t";
	uint8_t mask_b = uint8_t(spec.decode_xor_key & 0xFFu);
	for (int i = 0; i < 256; ++i) {
		uint8_t masked = spec.wire_to_logical[i] ^ mask_b ^ uint8_t(i * 0x3Du);
		out << "0x" << std::hex << std::setw(2) << std::setfill('0') << uint32_t(masked) << "u";
		if (i + 1 < 256) {
			out << ((i % 16 == 15) ? ",\n\t" : ", ");
		}
	}
	out << std::dec << "\n};\n\n";

	out << "/// 将密文流中的单次构建随机字节码还原为内部逻辑指令编号\n";
	out << "inline uint8_t decode_vm_opcode(uint8_t p_wire_op) {\n";
	out << "\tuint8_t m = VM_MASKED_DECODE_TABLE[p_wire_op];\n";
	out << "\treturn m ^ " << hex_u32(mask_b) << " ^ uint8_t(p_wire_op * 0x3Du);\n";
	out << "}\n\n";

	out << "/// 解开字节码指令中混淆存储的 64 位立即数常量\n";
	out << "inline uint64_t unmask_vm_imm64(uint64_t p_masked) {\n";
	out << "\tvolatile uint64_t k = " << hex_u64(spec.imm_xor_mask) << ";\n";
	out << "\tuint64_t kv = k;\n";
	out << "\treturn (p_masked + kv) - 2ULL * (p_masked & kv);\n";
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
