#pragma once

#include "../archive/path_index.h"
#include "../codegen/bridge_name_gen.h"
#include "../codegen/gateway_gen.h"
#include "../codegen/vm_isa_gen.h"
#include "../config/key_store.h"
#include "../config/policy_config.h"
#include "../frontend/gdscript_lexer.h"
#include "../frontend/resource_rewriter.h"
#include "../symbolicate/map_vault.h"
#include "gateway_pass.h"
#include "layout_compact_pass.h"
#include "literal_armor_pass.h"
#include "local_scope_pass.h"
#include "pin_solver.h"
#include "poison_pass.h"
#include "scan_pass.h"
#include "vm_lower_pass.h"
#include <algorithm>
#include <fstream>
#include <string>
#include <unordered_map>
#include <vector>

namespace shield::cli {

struct PipelineStats {
	uint32_t poisoned_symbols = 0;
	uint32_t poisoned_locals = 0;
	uint32_t encrypted_strings = 0;
	uint32_t obfuscated_ints = 0;
	uint32_t gateway_rewrites = 0;
	uint32_t vm_functions = 0;
	uint32_t rewritten_resources = 0;
};

/// 内存态驱动四趟反 AI 代码变换并注入虚拟字节码资产
class ShieldPassPipeline {
	static bool read_disk_utf8(const std::filesystem::path &p_path, std::string &r_out) {
		std::ifstream ifs(p_path, std::ios::binary | std::ios::ate);
		if (!ifs.is_open()) {
			return false;
		}
		std::streamsize sz = ifs.tellg();
		if (sz < 0) {
			return false;
		}
		ifs.seekg(0, std::ios::beg);
		r_out.resize(size_t(sz));
		if (sz > 0 && !ifs.read(r_out.data(), sz)) {
			return false;
		}
		return true;
	}

	static void replace_all_literals(std::string &r_text, const std::string &p_from, const std::string &p_to) {
		if (p_from.empty() || p_from == p_to) {
			return;
		}
		size_t pos = 0;
		while ((pos = r_text.find(p_from, pos)) != std::string::npos) {
			r_text.replace(pos, p_from.size(), p_to);
			pos += p_to.size();
		}
	}

public:
	/// 按 VM 降维、全局扫描、异域语义投毒、数字网关改写顺序在内存中原地重写待打包资产
	static bool run_on_staged_assets(
			const ShieldKeyBundle &p_bundle,
			const ShieldPolicyConfig &p_policy,
			const std::filesystem::path &p_lexicon_dir,
			const std::string &p_optional_map_out,
			std::vector<StagedAsset> &r_staged,
			PipelineStats &r_stats,
			std::string &r_error,
			const std::filesystem::path &p_project_root = {},
			const std::string &p_optional_pin_map = {}) {
		r_stats = PipelineStats{};
		auto mat = p_bundle.derive_polymorphic_material();
		VmIsaSpec vm_isa = VmIsaSpec::derive(p_bundle);
		GatewaySlotTable gw_table = GatewaySlotTable::derive(p_bundle, p_policy.routed_methods);
		BridgeNameTable bridge = BridgeNameTable::derive(p_bundle);

		struct ScriptUnit {
			size_t staged_index = 0;
			std::string virtual_path;
			bool is_exempt = false;
			ScriptHeaderMeta meta;
			std::vector<GdToken> tokens;
		};
		std::vector<ScriptUnit> script_units;
		std::vector<VmCompiledFunction> vm_units;
		std::unordered_map<std::string, SymbolDeclInfo> decls;
		PinSolver pin_solver;
		pin_solver.pin(bridge.class_name, PinReason::BRIDGE_INTERNAL);
		pin_solver.pin(bridge.vm_exec_method, PinReason::BRIDGE_INTERNAL);
		pin_solver.pin(bridge.call_slot_method, PinReason::BRIDGE_INTERNAL);
		pin_solver.pin(bridge.commit_state_method, PinReason::BRIDGE_INTERNAL);
		pin_solver.pin(bridge.mount_patch_method, PinReason::BRIDGE_INTERNAL);
		pin_solver.pin(bridge.verify_sig_method, PinReason::BRIDGE_INTERNAL);
		for (const std::string &ks : p_policy.keep_symbols) {
			pin_solver.pin(ks, PinReason::POLICY_KEEP);
		}
		for (const std::string &gm : p_policy.routed_methods) {
			pin_solver.pin(gm, PinReason::GATEWAY_METHOD);
		}

		std::unordered_set<std::string> explicit_keeps;
		if (!p_project_root.empty()) {
			std::unordered_set<std::string> autoloads;
			ScanPass::collect_project_autoload_keeps(p_project_root, autoloads);
			for (const std::string &a : autoloads) {
				pin_solver.pin(a, PinReason::AUTOLOAD);
			}
		}

		std::unordered_map<std::string, std::string> class_to_base;
		std::unordered_set<std::string> reflective_bases = { "Resource" };
		for (size_t idx = 0; idx < r_staged.size(); ++idx) {
			StagedAsset &sa = r_staged[idx];
			if ((sa.asset_flags & vfs::SHIELD_ASSET_TEXT_RESOURCE) != 0 && !p_policy.is_path_exempt(sa.virtual_path)) {
				std::string res_text;
				if (read_disk_utf8(sa.disk_path, res_text)) {
					std::unordered_set<std::string> res_keeps;
					ScanPass::collect_text_resource_reflection_keeps(res_text, res_keeps);
					for (const std::string &rk : res_keeps) {
						pin_solver.pin(rk, PinReason::SCENE_REF);
					}
				}
			}
			if (!ends_with_ci(sa.virtual_path, ".gd")) {
				continue;
			}
			std::string src;
			if (!read_disk_utf8(sa.disk_path, src)) {
				r_error = "无法读取脚本源文件: " + sa.disk_path.string();
				return false;
			}
			if (sa.virtual_path == "res://addons/shield_exporter/runtime/shield_runtime.gd") {
				replace_all_literals(src, "\"ShieldBridge\"", "\"" + bridge.class_name + "\"");
				replace_all_literals(src, "\"commit_state\"", "\"" + bridge.commit_state_method + "\"");
				replace_all_literals(src, "\"mount_patch\"", "\"" + bridge.mount_patch_method + "\"");
				replace_all_literals(src, "\"verify_manifest_sig\"", "\"" + bridge.verify_sig_method + "\"");
				sa.override_bytes = std::vector<uint8_t>(src.begin(), src.end());
				continue;
			}
			const bool is_exempt = p_policy.is_path_exempt(sa.virtual_path);
			if (!is_exempt && p_policy.enable_vm_lowering) {
				src = VmLowerPass::lower_annotated_functions(sa.virtual_path, src, p_bundle, vm_isa, vm_units, bridge);
			}
			std::vector<GdToken> toks = GdScriptLexer::tokenize(src);
			ScriptHeaderMeta meta = ScanPass::extract_script_header_meta(toks);
			if (!meta.class_name.empty()) {
				pin_solver.pin(meta.class_name, PinReason::CLASS_OR_ENUM);
				if (!meta.base_class.empty()) {
					class_to_base[meta.class_name] = meta.base_class;
				}
				if (meta.uses_property_reflection) {
					reflective_bases.insert(meta.class_name);
				}
			}
			script_units.push_back(ScriptUnit{ idx, sa.virtual_path, is_exempt, std::move(meta), std::move(toks) });
		}

		pin_solver.export_to_set(explicit_keeps);
		for (const ScriptUnit &unit : script_units) {
			if (!p_policy.enable_semantic_poison) {
				continue;
			}
			const bool preserve_vars = ScanPass::should_preserve_class_vars(unit.meta, class_to_base, reflective_bases);
			ScanPass::collect_script_declarations(
					unit.virtual_path,
					unit.tokens,
					p_policy,
					unit.is_exempt,
					decls,
					explicit_keeps,
					preserve_vars);
		}
		for (const std::string &kept : explicit_keeps) {
			decls.erase(kept);
		}

		PoisonPass poisoner;
		poisoner.load_lexicons(p_lexicon_dir, p_policy.lexicon_domain);
		std::unordered_map<std::string, std::string> pinned_symbols;
		if (!p_optional_pin_map.empty() && std::filesystem::exists(p_optional_pin_map)) {
			if (!SymbolMapVault::load_pinned_symbols(p_bundle, p_optional_pin_map, pinned_symbols, r_error)) {
				return false;
			}
		}
		std::unordered_map<std::string, std::string> orig_to_poisoned;
		std::vector<PoisonedSymbolRecord> poison_records;
		if (p_policy.enable_semantic_poison && !decls.empty()) {
			poisoner.build_rename_table(
					p_bundle,
					decls,
					orig_to_poisoned,
					poison_records,
					pinned_symbols.empty() ? nullptr : &pinned_symbols);
			r_stats.poisoned_symbols = uint32_t(poison_records.size());
		}

		std::unordered_set<std::string> local_global_forbidden = explicit_keeps;
		for (const auto &kv : orig_to_poisoned) {
			local_global_forbidden.insert(kv.second);
		}

		for (ScriptUnit &unit : script_units) {
			if (unit.is_exempt) {
				continue;
			}
			if (p_policy.enable_semantic_poison && !orig_to_poisoned.empty()) {
				PoisonPass::apply_to_tokens(unit.tokens, orig_to_poisoned);
			}
			if (p_policy.enable_local_scope_poison) {
				r_stats.poisoned_locals += LocalScopePass::obfuscate_script_locals(
						p_bundle,
						unit.virtual_path,
						unit.tokens,
						poisoner.get_vocabulary(),
						local_global_forbidden);
			}
			if (p_policy.enable_api_gateway) {
				r_stats.gateway_rewrites += GatewayPass::rewrite_member_calls(unit.tokens, gw_table, bridge);
			}
			if (p_policy.enable_string_encryption || p_policy.enable_int_mba) {
				LiteralArmorPass::Stats lit_st = LiteralArmorPass::apply(
						p_bundle,
						unit.virtual_path,
						unit.tokens,
						poisoner.get_vocabulary(),
						p_policy.enable_string_encryption,
						p_policy.enable_int_mba);
				r_stats.encrypted_strings += lit_st.strings_encrypted;
				r_stats.obfuscated_ints += lit_st.ints_obfuscated;
			}
			std::string rewritten = GdScriptLexer::untokenize(unit.tokens, p_policy.strip_comments);
			if (p_policy.enable_layout_compact) {
				rewritten = LayoutCompactPass::compact(rewritten);
			}
			r_staged[unit.staged_index].override_bytes = std::vector<uint8_t>(rewritten.begin(), rewritten.end());
		}

		if (p_policy.enable_semantic_poison && !orig_to_poisoned.empty()) {
			for (StagedAsset &sa : r_staged) {
				if ((sa.asset_flags & vfs::SHIELD_ASSET_TEXT_RESOURCE) == 0 || p_policy.is_path_exempt(sa.virtual_path)) {
					continue;
				}
				std::string text;
				if (!read_disk_utf8(sa.disk_path, text)) {
					continue;
				}
				std::string updated = ResourceRewriter::rewrite_text_resource(text, orig_to_poisoned);
				if (updated != text) {
					sa.override_bytes = std::vector<uint8_t>(updated.begin(), updated.end());
					++r_stats.rewritten_resources;
				}
			}
		}

		r_stats.vm_functions = uint32_t(vm_units.size());
		for (const VmCompiledFunction &vf : vm_units) {
			StagedAsset vbc_asset;
			vbc_asset.virtual_path = vf.virtual_bytecode_path;
			vbc_asset.owner_source_path = vf.source_virtual_path;
			vbc_asset.path_hash = crypto::hash_virtual_path(vf.virtual_bytecode_path, mat.sip_k0, mat.sip_k1);
			vbc_asset.asset_flags = vfs::SHIELD_ASSET_PROTECTED_CODE;
			vbc_asset.override_bytes = vf.encrypted_blob;
			r_staged.push_back(std::move(vbc_asset));
		}

		std::sort(r_staged.begin(), r_staged.end(), [](const StagedAsset &a, const StagedAsset &b) {
			return a.path_hash < b.path_hash;
		});

		if (!p_optional_map_out.empty()) {
			if (!SymbolMapVault::save_encrypted_map(p_bundle, poison_records, gw_table, vm_units, p_optional_map_out)) {
				r_error = "写出加密符号映射文件失败: " + p_optional_map_out;
				return false;
			}
		}
		return true;
	}
};

} // namespace shield::cli
