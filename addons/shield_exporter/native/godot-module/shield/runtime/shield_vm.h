// ==============================================================================
// 文件职责：状态链耦合的 16 寄存器加密字节码虚拟机
//
// 核心组件：
// 1. VmLogicalOp / ShieldVmInsn / ShieldVmProgramHeader：定义 16 字节定长指令格式、
//    32 字节程序头结构及最大步数熔断上限 SHIELD_VM_MAX_STEPS，防恶意死循环。
// 2. derive_vm_program_key：融合白盒根材料、程序标识与反调试污染状态派生字节码流
//    解密密钥。
// 3. ShieldVirtualMachine：运行期经 shield_vm_isa.gen.h 解码当次构建专属混淆操作码
//    与 64 位立即数，按步更新状态链累加器并校验程序完整性，保护核心数值与判定逻辑。
// ==============================================================================
#pragma once

#include "../crypto/chacha20_poly1305.h"
#include "../crypto/obf_str.h"
#include "../crypto/sha2.h"
#include "../crypto/siphash_salted.h"
#include "../crypto/whitebox_kdf.h"
#include "shield_anti_debug.h"
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <vector>

#if __has_include("../generated/shield_vm_isa.gen.h")
#include "../generated/shield_vm_isa.gen.h"
#define SHIELD_HAS_GENERATED_VM_ISA 1
#endif

namespace shield::runtime {

enum class VmLogicalOp : uint8_t {
	NOP = 0,
	LOAD_IMM = 1,
	LOAD_ARG = 2,
	MOV = 3,
	ADD = 4,
	SUB = 5,
	MUL = 6,
	DIV = 7,
	MOD = 8,
	XOR = 9,
	AND = 10,
	OR = 11,
	SHL = 12,
	SHR = 13,
	CMP_LT = 14,
	CMP_EQ = 15,
	JZ = 16,
	JMP = 17,
	MIX_STATE = 18,
	RET = 19,
	INVALID = 0xFFu,
};

static constexpr size_t SHIELD_VM_INSN_BYTES = 16u;
static constexpr size_t SHIELD_VM_HEADER_BYTES = 32u;
static constexpr size_t SHIELD_VM_REG_COUNT = 16u;
static constexpr uint32_t SHIELD_VM_MAX_STEPS = 65536u;

/// 单条 16 字节定长虚拟指令结构
struct ShieldVmInsn {
	uint8_t wire_opcode;
	uint8_t dst_reg;
	uint8_t lhs_reg;
	uint8_t rhs_reg;
	uint32_t aux32;
	uint64_t masked_imm64;

	/// 序列化单条虚拟指令为小端 16 字节流
	void serialize(uint8_t r_buf[SHIELD_VM_INSN_BYTES]) const {
		r_buf[0] = wire_opcode;
		r_buf[1] = dst_reg;
		r_buf[2] = lhs_reg;
		r_buf[3] = rhs_reg;
		crypto::store_le32(r_buf + 4, aux32);
		crypto::store_le64(r_buf + 8, masked_imm64);
	}

	/// 从解密后的指令流还原单条虚拟指令字段
	static ShieldVmInsn deserialize(const uint8_t p_buf[SHIELD_VM_INSN_BYTES]) {
		ShieldVmInsn insn{};
		insn.wire_opcode = p_buf[0];
		insn.dst_reg = p_buf[1] & 0x0Fu;
		insn.lhs_reg = p_buf[2] & 0x0Fu;
		insn.rhs_reg = p_buf[3] & 0x0Fu;
		insn.aux32 = crypto::load_le32(p_buf + 4);
		insn.masked_imm64 = crypto::load_le64_unaligned(p_buf + 8);
		return insn;
	}
};

/// 加密字节码函数包 32 字节头部定义
struct ShieldVmProgramHeader {
	uint32_t func_id;
	uint32_t insn_count;
	uint64_t required_state_tag;
	uint8_t program_salt[16];

	/// 序列化字节码头部为 32 字节数组
	void serialize(uint8_t r_buf[SHIELD_VM_HEADER_BYTES]) const {
		crypto::store_le32(r_buf + 0, func_id);
		crypto::store_le32(r_buf + 4, insn_count);
		crypto::store_le64(r_buf + 8, required_state_tag);
		memcpy(r_buf + 16, program_salt, 16);
	}

	/// 反序列化还原字节码包头元数据
	static ShieldVmProgramHeader deserialize(const uint8_t p_buf[SHIELD_VM_HEADER_BYTES]) {
		ShieldVmProgramHeader h{};
		h.func_id = crypto::load_le32(p_buf + 0);
		h.insn_count = crypto::load_le32(p_buf + 4);
		h.required_state_tag = crypto::load_le64_unaligned(p_buf + 8);
		memcpy(h.program_salt, p_buf + 16, 16);
		return h;
	}
};

/// 派生单个虚拟化函数字节码块的专属认证加密密钥与随机数
inline void derive_vm_program_key(
		const uint8_t p_master_material[32],
		uint32_t p_func_id,
		const uint8_t p_program_salt[16],
		const uint8_t p_tamper_mask[32],
		uint8_t r_key[32],
		uint8_t r_nonce[12]) {
	uint8_t ikm[32];
	for (int i = 0; i < 32; ++i) {
		ikm[i] = p_master_material[i] ^ p_tamper_mask[i];
	}
	uint8_t info[12];
	static constexpr auto VM_TAG = SHIELD_OBF_STR("SHIELDVM", 0xA0761D6478BD642FULL);
	char vm_tag_buf[sizeof("SHIELDVM")];
	VM_TAG.decode(vm_tag_buf);
	memcpy(info, vm_tag_buf, VM_TAG.length());
	crypto::secure_zero(vm_tag_buf, sizeof(vm_tag_buf));
	crypto::store_le32(info + 8, p_func_id);

	uint8_t okm[44];
	crypto::hkdf_sha256(p_program_salt, 16, ikm, sizeof(ikm), info, sizeof(info), okm, sizeof(okm));
	memcpy(r_key, okm, 32);
	memcpy(r_nonce, okm + 32, 12);
	crypto::secure_zero(ikm, sizeof(ikm));
	crypto::secure_zero(okm, sizeof(okm));
}

/// 具备运行态轨迹哈希锁与多态指令解码的 16 寄存器微型虚拟机
class ShieldVirtualMachine {
	static constexpr uint64_t INITIAL_CHAIN = 0xCBF29CE484222325ULL;
	uint64_t state_chain = INITIAL_CHAIN;
	bool anti_debug_active = true;

	static uint8_t decode_op(uint8_t p_wire) {
#ifdef SHIELD_HAS_GENERATED_VM_ISA
		return shield::generated::decode_vm_opcode(p_wire);
#else
		return p_wire;
#endif
	}

	static uint64_t unmask_imm(uint64_t p_masked) {
#ifdef SHIELD_HAS_GENERATED_VM_ISA
		return shield::generated::unmask_vm_imm64(p_masked);
#else
		return p_masked;
#endif
	}

public:
	/// 设置是否将反调试探测状态耦合进虚拟机字节码解密流
	void set_anti_debug_enabled(bool p_enabled) { anti_debug_active = p_enabled; }

	/// 重置运行态轨迹累积哈希链至初始种子值
	void reset_state_chain() { state_chain = INITIAL_CHAIN; }

	/// 推进运行态状态链，必须在核心前置游戏流程节点按序调用以解锁受保护函数
	void commit_transition(uint64_t p_event_token) {
		state_chain = (state_chain ^ p_event_token) * 0x100000001B3ULL;
	}

	/// 获取当前累积状态摘要供离线构建期计算预期状态锁标签
	uint64_t get_state_chain() const { return state_chain; }

	/// 即时解密并解释执行受保护字节码包，退出前强制擦除全部寄存器与明文指令缓冲
	int64_t execute_program(
			const uint8_t *p_program_blob,
			size_t p_blob_len,
			const int64_t *p_args,
			size_t p_arg_count,
			uint32_t *r_tamper_diff = nullptr) const {
		if (!p_program_blob || p_blob_len < SHIELD_VM_HEADER_BYTES + 16u) {
			if (r_tamper_diff) *r_tamper_diff = 1u;
			return 0;
		}

		ShieldVmProgramHeader hdr = ShieldVmProgramHeader::deserialize(p_program_blob);
		size_t insn_bytes = size_t(hdr.insn_count) * SHIELD_VM_INSN_BYTES;
		if (hdr.insn_count == 0 || p_blob_len != SHIELD_VM_HEADER_BYTES + insn_bytes + 16u) {
			if (r_tamper_diff) *r_tamper_diff = 1u;
			return 0;
		}

		auto build_mat = crypto::BuildPolymorphicMaterial::load_embedded();
		uint8_t master_material[32];
		crypto::evaluate_embedded_whitebox(build_mat.build_id, 0ULL, master_material);

		uint8_t env_tamper[32];
		ShieldAntiDebug::sample_environment_poison_mask(anti_debug_active, env_tamper);

		// 若函数绑定了前置状态锁，未按合法轨迹到达时将状态差值无分支混入解密密钥流
		if (hdr.required_state_tag != 0ULL) {
			uint64_t state_diff = state_chain ^ hdr.required_state_tag;
			uint8_t state_bytes[8];
			crypto::store_le64(state_bytes, state_diff);
			for (int i = 0; i < 32; ++i) {
				env_tamper[i] ^= state_bytes[i & 7];
			}
		}

		uint8_t vm_key[32], vm_nonce[12];
		derive_vm_program_key(master_material, hdr.func_id, hdr.program_salt, env_tamper, vm_key, vm_nonce);

		std::vector<uint8_t> plain_insns(insn_bytes);
		uint32_t diff = crypto::aead_chacha20_poly1305_decrypt_branchless(
				vm_key,
				vm_nonce,
				p_program_blob, SHIELD_VM_HEADER_BYTES,
				p_program_blob + SHIELD_VM_HEADER_BYTES, insn_bytes,
				p_program_blob + SHIELD_VM_HEADER_BYTES + insn_bytes,
				plain_insns.data());

		for (int i = 0; i < 32; ++i) {
			diff |= uint32_t(env_tamper[i]);
		}
		if (r_tamper_diff) {
			*r_tamper_diff = diff;
		}

		crypto::secure_zero(master_material, sizeof(master_material));
		crypto::secure_zero(vm_key, sizeof(vm_key));
		crypto::secure_zero(vm_nonce, sizeof(vm_nonce));
		crypto::secure_zero(env_tamper, sizeof(env_tamper));

		int64_t regs[SHIELD_VM_REG_COUNT] = {};
		int64_t ret_val = 0;
		uint32_t pc = 0;
		uint32_t steps = 0;

		// 设置最大步数熔断上限防止被污染的密文触发死循环挂死主线程
		while (pc < hdr.insn_count && steps < SHIELD_VM_MAX_STEPS) {
			++steps;
			ShieldVmInsn insn = ShieldVmInsn::deserialize(plain_insns.data() + size_t(pc) * SHIELD_VM_INSN_BYTES);
			++pc;

			VmLogicalOp op = static_cast<VmLogicalOp>(decode_op(insn.wire_opcode));
			switch (op) {
				case VmLogicalOp::NOP:
					break;
				case VmLogicalOp::LOAD_IMM:
					regs[insn.dst_reg] = static_cast<int64_t>(unmask_imm(insn.masked_imm64));
					break;
				case VmLogicalOp::LOAD_ARG:
					regs[insn.dst_reg] = (insn.aux32 < p_arg_count && p_args) ? p_args[insn.aux32] : 0;
					break;
				case VmLogicalOp::MOV:
					regs[insn.dst_reg] = regs[insn.lhs_reg];
					break;
				case VmLogicalOp::ADD:
					regs[insn.dst_reg] = int64_t(uint64_t(regs[insn.lhs_reg]) + uint64_t(regs[insn.rhs_reg]));
					break;
				case VmLogicalOp::SUB:
					regs[insn.dst_reg] = int64_t(uint64_t(regs[insn.lhs_reg]) - uint64_t(regs[insn.rhs_reg]));
					break;
				case VmLogicalOp::MUL:
					regs[insn.dst_reg] = int64_t(uint64_t(regs[insn.lhs_reg]) * uint64_t(regs[insn.rhs_reg]));
					break;
				case VmLogicalOp::DIV:
					regs[insn.dst_reg] = (regs[insn.rhs_reg] != 0 && !(regs[insn.lhs_reg] == INT64_MIN && regs[insn.rhs_reg] == -1))
							? (regs[insn.lhs_reg] / regs[insn.rhs_reg])
							: 0;
					break;
				case VmLogicalOp::MOD:
					regs[insn.dst_reg] = (regs[insn.rhs_reg] != 0 && !(regs[insn.lhs_reg] == INT64_MIN && regs[insn.rhs_reg] == -1))
							? (regs[insn.lhs_reg] % regs[insn.rhs_reg])
							: 0;
					break;
				case VmLogicalOp::XOR:
					regs[insn.dst_reg] = regs[insn.lhs_reg] ^ regs[insn.rhs_reg];
					break;
				case VmLogicalOp::AND:
					regs[insn.dst_reg] = regs[insn.lhs_reg] & regs[insn.rhs_reg];
					break;
				case VmLogicalOp::OR:
					regs[insn.dst_reg] = regs[insn.lhs_reg] | regs[insn.rhs_reg];
					break;
				case VmLogicalOp::SHL:
					regs[insn.dst_reg] = int64_t(uint64_t(regs[insn.lhs_reg]) << (uint64_t(regs[insn.rhs_reg]) & 63ULL));
					break;
				case VmLogicalOp::SHR:
					regs[insn.dst_reg] = regs[insn.lhs_reg] >> (uint64_t(regs[insn.rhs_reg]) & 63ULL);
					break;
				case VmLogicalOp::CMP_LT:
					regs[insn.dst_reg] = (regs[insn.lhs_reg] < regs[insn.rhs_reg]) ? 1 : 0;
					break;
				case VmLogicalOp::CMP_EQ:
					regs[insn.dst_reg] = (regs[insn.lhs_reg] == regs[insn.rhs_reg]) ? 1 : 0;
					break;
				case VmLogicalOp::JZ:
					if (regs[insn.dst_reg] == 0 && insn.aux32 <= hdr.insn_count) {
						pc = insn.aux32;
					}
					break;
				case VmLogicalOp::JMP:
					if (insn.aux32 <= hdr.insn_count) {
						pc = insn.aux32;
					}
					break;
				case VmLogicalOp::MIX_STATE:
					regs[insn.dst_reg] = int64_t(uint64_t(regs[insn.lhs_reg]) ^ state_chain);
					break;
				case VmLogicalOp::RET:
					ret_val = regs[insn.dst_reg];
					pc = hdr.insn_count;
					break;
				default:
					ret_val ^= int64_t(0xDEAD0000ULL | steps);
					pc = hdr.insn_count;
					break;
			}
		}

		crypto::secure_zero(regs, sizeof(regs));
		crypto::secure_zero(plain_insns.data(), plain_insns.size());
		return ret_val;
	}
};

} // namespace shield::runtime
