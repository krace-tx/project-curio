#pragma once

#include "../../../godot-module/shield/crypto/chacha20_poly1305.h"
#include "../../../godot-module/shield/crypto/siphash_salted.h"
#include "../../../godot-module/shield/runtime/shield_vm.h"
#include "../codegen/bridge_name_gen.h"
#include "../codegen/vm_isa_gen.h"
#include "../codegen/whitebox_gen.h"
#include "../frontend/gdscript_lexer.h"
#include <cstdlib>
#include <iomanip>
#include <sstream>
#include <string>
#include <unordered_map>
#include <vector>

namespace shield::cli {

struct VmCompiledFunction {
	uint32_t func_id = 0;
	std::string virtual_bytecode_path;
	std::string source_virtual_path;
	std::string original_func_name;
	uint32_t decl_line = 1;
	std::vector<uint8_t> encrypted_blob;
};

/// 将带 #@vm 保护标记的数值与校验函数降维编译为多态加密字节码
class VmLowerPass {
	struct ExprCompiler {
		const VmIsaSpec &isa;
		const std::vector<GdToken> &toks;
		size_t pos = 0;
		const std::unordered_map<std::string, uint32_t> &param_indices;
		const std::unordered_map<std::string, uint8_t> &local_regs;
		uint8_t temp_base = 0;
		std::vector<runtime::ShieldVmInsn> &insns;
		bool ok = true;

		void skip_ws() {
			while (pos < toks.size() && (toks[pos].kind == GdTokenKind::WHITESPACE || toks[pos].kind == GdTokenKind::COMMENT)) {
				++pos;
			}
		}

		void emit(runtime::VmLogicalOp p_op, uint8_t p_dst, uint8_t p_lhs, uint8_t p_rhs, uint32_t p_aux = 0, uint64_t p_imm = 0) {
			runtime::ShieldVmInsn insn{};
			insn.wire_opcode = isa.logical_to_wire[size_t(p_op)];
			insn.dst_reg = p_dst;
			insn.lhs_reg = p_lhs;
			insn.rhs_reg = p_rhs;
			insn.aux32 = p_aux;
			insn.masked_imm64 = p_imm ^ isa.imm_xor_mask;
			insns.push_back(insn);
		}

		bool parse_primary(uint8_t r_dst) {
			skip_ws();
			if (pos >= toks.size() || r_dst >= runtime::SHIELD_VM_REG_COUNT) {
				ok = false;
				return false;
			}
			if (toks[pos].text == "-") {
				++pos;
				if (!parse_primary(r_dst)) return false;
				uint8_t zero_r = uint8_t(r_dst + 1);
				if (zero_r >= runtime::SHIELD_VM_REG_COUNT) {
					ok = false;
					return false;
				}
				emit(runtime::VmLogicalOp::LOAD_IMM, zero_r, 0, 0, 0, 0ULL);
				emit(runtime::VmLogicalOp::SUB, r_dst, zero_r, r_dst);
				return true;
			}
			if (toks[pos].text == "(") {
				++pos;
				if (!parse_expr(r_dst)) return false;
				skip_ws();
				if (pos >= toks.size() || toks[pos].text != ")") {
					ok = false;
					return false;
				}
				++pos;
				return true;
			}
			if (toks[pos].kind == GdTokenKind::NUMBER) {
				std::string cleaned;
				for (char c : toks[pos].text) {
					if (c != '_') cleaned.push_back(c);
				}
				char *endp = nullptr;
				int64_t val = std::strtoll(cleaned.c_str(), &endp, 0);
				if (!endp || *endp != '\0') {
					ok = false;
					return false;
				}
				++pos;
				emit(runtime::VmLogicalOp::LOAD_IMM, r_dst, 0, 0, 0, uint64_t(val));
				return true;
			}
			if (toks[pos].kind == GdTokenKind::IDENT) {
				std::string name = toks[pos].text;
				++pos;
				if (name == "SHIELD_STATE") {
					emit(runtime::VmLogicalOp::LOAD_IMM, r_dst, 0, 0, 0, 0ULL);
					emit(runtime::VmLogicalOp::MIX_STATE, r_dst, r_dst, 0);
					return true;
				}
				auto loc_it = local_regs.find(name);
				if (loc_it != local_regs.end()) {
					emit(runtime::VmLogicalOp::MOV, r_dst, loc_it->second, 0);
					return true;
				}
				auto par_it = param_indices.find(name);
				if (par_it != param_indices.end()) {
					emit(runtime::VmLogicalOp::LOAD_ARG, r_dst, 0, 0, par_it->second, 0);
					return true;
				}
			}
			ok = false;
			return false;
		}

		bool parse_mul(uint8_t r_dst) {
			if (!parse_primary(r_dst)) return false;
			while (ok) {
				skip_ws();
				if (pos >= toks.size()) break;
				std::string_view op = toks[pos].text;
				if (op != "*" && op != "/" && op != "%") break;
				++pos;
				uint8_t rhs = uint8_t(r_dst + 1);
				if (!parse_primary(rhs)) return false;
				runtime::VmLogicalOp vop = (op == "*") ? runtime::VmLogicalOp::MUL
						: (op == "/")                  ? runtime::VmLogicalOp::DIV
													   : runtime::VmLogicalOp::MOD;
				emit(vop, r_dst, r_dst, rhs);
			}
			return ok;
		}

		bool parse_add(uint8_t r_dst) {
			if (!parse_mul(r_dst)) return false;
			while (ok) {
				skip_ws();
				if (pos >= toks.size()) break;
				std::string_view op = toks[pos].text;
				if (op != "+" && op != "-") break;
				++pos;
				uint8_t rhs = uint8_t(r_dst + 1);
				if (!parse_mul(rhs)) return false;
				emit(op == "+" ? runtime::VmLogicalOp::ADD : runtime::VmLogicalOp::SUB, r_dst, r_dst, rhs);
			}
			return ok;
		}

		bool parse_shift(uint8_t r_dst) {
			if (!parse_add(r_dst)) return false;
			while (ok) {
				skip_ws();
				if (pos >= toks.size()) break;
				std::string_view op = toks[pos].text;
				if (op != "<<" && op != ">>") break;
				++pos;
				uint8_t rhs = uint8_t(r_dst + 1);
				if (!parse_add(rhs)) return false;
				emit(op == "<<" ? runtime::VmLogicalOp::SHL : runtime::VmLogicalOp::SHR, r_dst, r_dst, rhs);
			}
			return ok;
		}

		bool parse_cmp(uint8_t r_dst) {
			if (!parse_shift(r_dst)) return false;
			while (ok) {
				skip_ws();
				if (pos >= toks.size()) break;
				std::string_view op = toks[pos].text;
				if (op != "<" && op != "==") break;
				++pos;
				uint8_t rhs = uint8_t(r_dst + 1);
				if (!parse_shift(rhs)) return false;
				emit(op == "<" ? runtime::VmLogicalOp::CMP_LT : runtime::VmLogicalOp::CMP_EQ, r_dst, r_dst, rhs);
			}
			return ok;
		}

		bool parse_expr(uint8_t r_dst) {
			if (!parse_cmp(r_dst)) return false;
			while (ok) {
				skip_ws();
				if (pos >= toks.size()) break;
				std::string_view op = toks[pos].text;
				if (op != "&" && op != "^" && op != "|") break;
				++pos;
				uint8_t rhs = uint8_t(r_dst + 1);
				if (!parse_cmp(rhs)) return false;
				runtime::VmLogicalOp vop = (op == "&") ? runtime::VmLogicalOp::AND
						: (op == "^")                  ? runtime::VmLogicalOp::XOR
													   : runtime::VmLogicalOp::OR;
				emit(vop, r_dst, r_dst, rhs);
			}
			return ok;
		}
	};

	static uint64_t parse_optional_state_tag(std::string_view p_directive) {
		size_t eq = p_directive.find("state=");
		if (eq == std::string_view::npos) {
			return 0ULL;
		}
		std::string tail(p_directive.substr(eq + 6));
		return std::strtoull(tail.c_str(), nullptr, 0);
	}

	static bool compile_body_lines(
			const std::vector<std::string> &p_lines,
			const VmIsaSpec &p_isa,
			const std::unordered_map<std::string, uint32_t> &p_params,
			std::vector<runtime::ShieldVmInsn> &r_insns) {
		std::unordered_map<std::string, uint8_t> locals;
		uint8_t next_local_reg = 0;

		for (const std::string &raw_line : p_lines) {
			std::vector<GdToken> line_toks = GdScriptLexer::tokenize(raw_line);
			size_t p = 0;
			while (p < line_toks.size() && (line_toks[p].kind == GdTokenKind::WHITESPACE || line_toks[p].kind == GdTokenKind::COMMENT)) {
				++p;
			}
			if (p >= line_toks.size()) {
				continue;
			}

			if (line_toks[p].text == "var") {
				++p;
				while (p < line_toks.size() && line_toks[p].kind == GdTokenKind::WHITESPACE) ++p;
				if (p >= line_toks.size() || line_toks[p].kind != GdTokenKind::IDENT || next_local_reg >= 8) {
					return false;
				}
				std::string var_name = line_toks[p].text;
				while (p < line_toks.size() && line_toks[p].text != "=" && line_toks[p].text != ":=") ++p;
				if (p >= line_toks.size()) return false;
				++p;

				uint8_t dst = next_local_reg++;
				ExprCompiler ec{ p_isa, line_toks, p, p_params, locals, uint8_t(dst + 1), r_insns, true };
				if (!ec.parse_expr(dst)) return false;
				locals[var_name] = dst;
				continue;
			}

			if (line_toks[p].text == "return") {
				++p;
				uint8_t dst = next_local_reg;
				ExprCompiler ec{ p_isa, line_toks, p, p_params, locals, dst, r_insns, true };
				if (!ec.parse_expr(dst)) return false;
				ec.emit(runtime::VmLogicalOp::RET, dst, 0, 0);
				continue;
			}

			if (line_toks[p].text == "if") {
				++p;
				size_t colon = p;
				while (colon < line_toks.size() && line_toks[colon].text != ":") ++colon;
				if (colon >= line_toks.size()) return false;

				std::vector<GdToken> cond_toks(line_toks.begin() + ptrdiff_t(p), line_toks.begin() + ptrdiff_t(colon));
				uint8_t cond_reg = next_local_reg;
				ExprCompiler cond_ec{ p_isa, cond_toks, 0, p_params, locals, cond_reg, r_insns, true };
				if (!cond_ec.parse_expr(cond_reg)) return false;

				size_t jz_idx = r_insns.size();
				cond_ec.emit(runtime::VmLogicalOp::JZ, cond_reg, 0, 0, 0);

				size_t ret_kw = colon + 1;
				while (ret_kw < line_toks.size() && line_toks[ret_kw].kind == GdTokenKind::WHITESPACE) ++ret_kw;
				if (ret_kw >= line_toks.size() || line_toks[ret_kw].text != "return") return false;
				++ret_kw;

				ExprCompiler br_ec{ p_isa, line_toks, ret_kw, p_params, locals, cond_reg, r_insns, true };
				if (!br_ec.parse_expr(cond_reg)) return false;
				br_ec.emit(runtime::VmLogicalOp::RET, cond_reg, 0, 0);

				r_insns[jz_idx].aux32 = uint32_t(r_insns.size());
				continue;
			}
			return false;
		}
		return !r_insns.empty();
	}

public:
	/// 加密打包虚拟指令流为独立字节码载荷块
	static bool encrypt_vm_program(
			const ShieldKeyBundle &p_bundle,
			uint32_t p_func_id,
			uint64_t p_required_state_tag,
			const std::vector<runtime::ShieldVmInsn> &p_insns,
			std::vector<uint8_t> &r_blob) {
		auto mat = p_bundle.derive_polymorphic_material();
		uint8_t master_material[32];
		evaluate_bundle_master_material(p_bundle, mat.build_id, 0ULL, master_material);

		runtime::ShieldVmProgramHeader hdr{};
		hdr.func_id = p_func_id;
		hdr.insn_count = uint32_t(p_insns.size());
		hdr.required_state_tag = p_required_state_tag;
		if (!os_random_bytes(hdr.program_salt, sizeof(hdr.program_salt))) {
			crypto::secure_zero(master_material, sizeof(master_material));
			return false;
		}

		size_t insn_bytes = p_insns.size() * runtime::SHIELD_VM_INSN_BYTES;
		std::vector<uint8_t> plain_bytes(insn_bytes);
		for (size_t i = 0; i < p_insns.size(); ++i) {
			p_insns[i].serialize(plain_bytes.data() + i * runtime::SHIELD_VM_INSN_BYTES);
		}

		uint8_t zero_tamper[32] = {};
		uint8_t vm_key[32], vm_nonce[12];
		runtime::derive_vm_program_key(master_material, p_func_id, hdr.program_salt, zero_tamper, vm_key, vm_nonce);

		r_blob.resize(runtime::SHIELD_VM_HEADER_BYTES + insn_bytes + 16u);
		hdr.serialize(r_blob.data());

		crypto::aead_chacha20_poly1305_encrypt(
				vm_key,
				vm_nonce,
				r_blob.data(), runtime::SHIELD_VM_HEADER_BYTES,
				plain_bytes.data(), insn_bytes,
				r_blob.data() + runtime::SHIELD_VM_HEADER_BYTES,
				r_blob.data() + runtime::SHIELD_VM_HEADER_BYTES + insn_bytes);

		crypto::secure_zero(master_material, sizeof(master_material));
		crypto::secure_zero(vm_key, sizeof(vm_key));
		crypto::secure_zero(vm_nonce, sizeof(vm_nonce));
		crypto::secure_zero(plain_bytes.data(), plain_bytes.size());
		return true;
	}

	/// 扫描源码中的 #@vm 标记函数，将其函数体抽离编译为加密字节码并改写原脚本为单行桥接调用
	static std::string lower_annotated_functions(
			const std::string &p_vpath,
			const std::string &p_source,
			const ShieldKeyBundle &p_bundle,
			const VmIsaSpec &p_isa,
			std::vector<VmCompiledFunction> &r_compiled,
			const BridgeNameTable &p_bridge = BridgeNameTable{}) {
		if (p_source.find("#@vm") == std::string::npos) {
			return p_source;
		}

		auto mat = p_bundle.derive_polymorphic_material();
		std::istringstream iss(p_source);
		std::vector<std::string> lines;
		std::string ln;
		while (std::getline(iss, ln)) {
			lines.push_back(ln);
		}

		std::ostringstream out;
		size_t i = 0;
		while (i < lines.size()) {
			std::string trimmed = ShieldPolicyConfig::trim_ws(lines[i]);
			if (trimmed.rfind("#@vm", 0) == 0 && i + 1 < lines.size()) {
				uint64_t state_tag = parse_optional_state_tag(trimmed);
				std::string sig_line = lines[i + 1];
				std::vector<GdToken> sig_toks = GdScriptLexer::tokenize(sig_line);

				std::string func_name;
				std::vector<std::string> param_list;
				std::unordered_map<std::string, uint32_t> param_map;

				size_t t = 0;
				while (t < sig_toks.size() && sig_toks[t].text != "func") ++t;
				if (t < sig_toks.size()) {
					++t;
					while (t < sig_toks.size() && sig_toks[t].kind == GdTokenKind::WHITESPACE) ++t;
					if (t < sig_toks.size() && sig_toks[t].kind == GdTokenKind::IDENT) {
						func_name = sig_toks[t].text;
					}
					while (t < sig_toks.size() && sig_toks[t].text != "(") ++t;
					if (t < sig_toks.size()) {
						++t;
						bool expect_param = true;
						while (t < sig_toks.size() && sig_toks[t].text != ")") {
							if (expect_param && sig_toks[t].kind == GdTokenKind::IDENT) {
								param_map[sig_toks[t].text] = uint32_t(param_list.size());
								param_list.push_back(sig_toks[t].text);
								expect_param = false;
							} else if (sig_toks[t].text == ",") {
								expect_param = true;
							}
							++t;
						}
					}
				}

				size_t body_start = i + 2;
				size_t body_end = body_start;
				std::vector<std::string> body_lines;
				while (body_end < lines.size()) {
					const std::string &bl = lines[body_end];
					std::string bt = ShieldPolicyConfig::trim_ws(bl);
					if (bt.empty()) {
						++body_end;
						continue;
					}
					if (bl[0] != '\t' && bl[0] != ' ') {
						break;
					}
					body_lines.push_back(bl);
					++body_end;
				}

				std::vector<runtime::ShieldVmInsn> insns;
				if (!func_name.empty() && compile_body_lines(body_lines, p_isa, param_map, insns)) {
					std::string id_key = p_vpath + "::" + func_name;
					uint32_t func_id = uint32_t(crypto::siphash24(
							reinterpret_cast<const uint8_t *>(id_key.data()),
							id_key.size(),
							mat.sip_k0,
							mat.sip_k1));

					VmCompiledFunction unit;
					unit.func_id = func_id;
					unit.source_virtual_path = p_vpath;
					unit.original_func_name = func_name;
					unit.decl_line = uint32_t(i + 2);

					std::ostringstream vbc_path;
					vbc_path << "res://.shield/vm/" << std::hex << std::setw(8) << std::setfill('0') << func_id << ".vbc";
					unit.virtual_bytecode_path = vbc_path.str();

					if (encrypt_vm_program(p_bundle, func_id, state_tag, insns, unit.encrypted_blob)) {
						out << sig_line << "\n\treturn " << p_bridge.class_name << "." << p_bridge.vm_exec_method << "(0x"
							<< std::hex << std::setw(8) << std::setfill('0') << func_id << std::dec << ", [";
						for (size_t p_i = 0; p_i < param_list.size(); ++p_i) {
							if (p_i > 0) out << ", ";
							out << param_list[p_i];
						}
						out << "])\n";
						r_compiled.push_back(std::move(unit));
						i = body_end;
						continue;
					}
				}
			}

			out << lines[i] << "\n";
			++i;
		}
		return out.str();
	}
};

} // namespace shield::cli
