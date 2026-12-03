#pragma once

#include "../config/key_store.h"
#include "whitebox_gen.h"
#include <array>
#include <fstream>
#include <iomanip>
#include <sstream>
#include <string>

namespace shield::cli {

/// 单次构建动态派生的无特征桥梁单例类名与桥接方法标识符集合
struct BridgeNameTable {
	std::string class_name = "NodeCacheHub_dev";
	std::string vm_exec_method = "eval_node_dev";
	std::string call_slot_method = "dispatch_op_dev";
	std::string commit_state_method = "step_tick_dev";
	std::string mount_patch_method = "attach_vol_dev";
	std::string verify_sig_method = "check_blob_dev";

	/// 由根种子与单次构建随机种子通过 HKDF-SHA256 派生唯一合法 GDScript/C++ 标识符
	static BridgeNameTable derive(const ShieldKeyBundle &p_bundle) {
		BridgeNameTable tbl{};
		uint8_t rnd[64];
		static constexpr uint8_t INFO[] = "SHIELD_BRIDGE_NAMES_V1";
		crypto::hkdf_sha256(p_bundle.build_seed, 32, p_bundle.root_seed, 32, INFO, sizeof(INFO) - 1, rnd, sizeof(rnd));

		static constexpr std::array<const char *, 4> CLASS_PREFIXES = {
			"CoreSyncPipe", "NodeCacheHub", "SceneTickGate", "StageFlowMux"
		};
		static constexpr std::array<const char *, 4> VM_PREFIXES = {
			"eval_node", "calc_step", "fold_state", "solve_expr"
		};
		static constexpr std::array<const char *, 4> SLOT_PREFIXES = {
			"dispatch_op", "route_call", "apply_slot", "bind_target"
		};
		static constexpr std::array<const char *, 4> COMMIT_PREFIXES = {
			"step_tick", "mark_phase", "advance_seq", "sync_epoch"
		};
		static constexpr std::array<const char *, 4> MOUNT_PREFIXES = {
			"attach_vol", "open_layer", "link_pack", "stage_slot"
		};
		static constexpr std::array<const char *, 4> VERIFY_PREFIXES = {
			"check_blob", "seal_match", "probe_tag", "guard_hash"
		};

		auto make_ident = [](const char *p_prefix, const uint8_t *p_bytes) -> std::string {
			uint32_t tag = crypto::load_le32(p_bytes) & 0xFFFFFFu;
			std::ostringstream oss;
			oss << p_prefix << "_" << std::hex << std::setw(6) << std::setfill('0') << tag;
			return oss.str();
		};

		tbl.class_name = make_ident(CLASS_PREFIXES[rnd[0] & 3u], rnd + 4);
		tbl.vm_exec_method = make_ident(VM_PREFIXES[rnd[1] & 3u], rnd + 8);
		tbl.call_slot_method = make_ident(SLOT_PREFIXES[rnd[2] & 3u], rnd + 12);
		tbl.commit_state_method = make_ident(COMMIT_PREFIXES[rnd[3] & 3u], rnd + 16);
		tbl.mount_patch_method = make_ident(MOUNT_PREFIXES[rnd[4] & 3u], rnd + 20);
		tbl.verify_sig_method = make_ident(VERIFY_PREFIXES[rnd[5] & 3u], rnd + 24);

		crypto::secure_zero(rnd, sizeof(rnd));
		return tbl;
	}
};

inline void emit_obf_decoder(
		std::ostringstream &r_out,
		const char *p_fn_name,
		const std::string &p_value,
		uint64_t p_key) {
	r_out << "inline void " << p_fn_name << "(char r_out[48]) {\n";
	r_out << "\tstatic constexpr auto S = ::shield::crypto::ObfStr<sizeof(\"" << p_value << "\"), " << hex_u64(p_key) << ">(\"" << p_value << "\");\n";
	r_out << "\tstatic_assert(sizeof(\"" << p_value << "\") <= 48, \"bridge ident exceeds 48 bytes\");\n";
	r_out << "\tS.decode(r_out);\n";
	r_out << "}\n\n";
}

/// 生成引擎端单次构建多态桥接类与栈解码方法名头文件，消除明文反射靶点
inline bool generate_bridge_names_cpp_header(const ShieldKeyBundle &p_bundle, const std::string &p_out_path) {
	BridgeNameTable tbl = BridgeNameTable::derive(p_bundle);
	uint8_t key_bytes[48];
	static constexpr uint8_t K_INFO[] = "SHIELD_BRIDGE_STR_KEYS_V1";
	crypto::hkdf_sha256(p_bundle.build_seed, 32, p_bundle.root_seed, 32, K_INFO, sizeof(K_INFO) - 1, key_bytes, sizeof(key_bytes));

	std::ostringstream out;
	out << "#pragma once\n\n";
	out << "#include \"../crypto/obf_str.h\"\n\n";
	out << "#ifndef SHIELD_BRIDGE_CLASS_IDENT\n";
	out << "#define SHIELD_BRIDGE_CLASS_IDENT " << tbl.class_name << "\n";
	out << "#endif\n\n";
	out << "namespace shield::generated {\n\n";

	emit_obf_decoder(out, "decode_bridge_class", tbl.class_name, crypto::load_le64_unaligned(key_bytes + 0) | 1ULL);
	emit_obf_decoder(out, "decode_bridge_vm_exec", tbl.vm_exec_method, crypto::load_le64_unaligned(key_bytes + 8) | 1ULL);
	emit_obf_decoder(out, "decode_bridge_call_slot", tbl.call_slot_method, crypto::load_le64_unaligned(key_bytes + 16) | 1ULL);
	emit_obf_decoder(out, "decode_bridge_commit_state", tbl.commit_state_method, crypto::load_le64_unaligned(key_bytes + 24) | 1ULL);
	emit_obf_decoder(out, "decode_bridge_mount_patch", tbl.mount_patch_method, crypto::load_le64_unaligned(key_bytes + 32) | 1ULL);
	emit_obf_decoder(out, "decode_bridge_verify_sig", tbl.verify_sig_method, crypto::load_le64_unaligned(key_bytes + 40) | 1ULL);

	out << "} // namespace shield::generated\n";
	crypto::secure_zero(key_bytes, sizeof(key_bytes));

	std::ofstream ofs(p_out_path, std::ios::out | std::ios::trunc);
	if (!ofs.is_open()) {
		return false;
	}
	ofs << out.str();
	return ofs.good();
}

} // namespace shield::cli
