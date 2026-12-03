#pragma once

#include "../../../godot-module/shield/crypto/ed25519_verify.h"
#include "../../../godot-module/shield/crypto/sha2.h"
#include "../template/thinlto_linker.h"
#include "signer.h"
#include <algorithm>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <map>
#include <set>
#include <sstream>
#include <string>
#include <string_view>
#include <vector>

namespace shield::cli {

struct SliceOptions {
	std::filesystem::path input_dir;
	std::filesystem::path out_dir;
	std::filesystem::path gen_dir;
	std::string ignore_file_path;
	std::string policy_file_path;
	std::filesystem::path lexicon_dir;
	std::string map_output_path;
	std::string platform = "macos";
	std::string build_id_override;
	std::string min_force_update_build;
	uint64_t release_seq = 1;
	bool run_code_passes = true;
	bool emit_base_archive = true;
	std::vector<std::string> cdn_mirrors;
	std::set<std::string> only_modules;
};

struct SlicedPackMeta {
	std::string id;
	std::string file;
	std::string sha256;
	uint64_t size = 0;
	uint64_t seq = 0;
	std::string stage = "boot";
	bool restart_required = true;
	std::vector<std::string> deps;
	uint32_t asset_count = 0;
	uint32_t page_count = 0;
};

struct SliceReleaseSummary {
	std::string build_id;
	uint64_t release_seq = 0;
	std::filesystem::path base_archive_path;
	std::filesystem::path manifest_path;
	std::filesystem::path signature_path;
	std::vector<SlicedPackMeta> packs;
	PipelineStats pass_stats{};
};

namespace detail {

inline std::string json_escape(std::string_view p_s) {
	std::string out;
	out.reserve(p_s.size() + 8u);
	for (char c : p_s) {
		switch (c) {
			case '\"': out += "\\\""; break;
			case '\\': out += "\\\\"; break;
			case '\n': out += "\\n"; break;
			case '\r': out += "\\r"; break;
			case '\t': out += "\\t"; break;
			default: out.push_back(c); break;
		}
	}
	return out;
}

inline bool read_file_raw(const std::filesystem::path &p_path, std::vector<uint8_t> &r_bytes) {
	std::ifstream ifs(p_path, std::ios::binary | std::ios::ate);
	if (!ifs.is_open()) {
		return false;
	}
	std::streamsize sz = ifs.tellg();
	if (sz < 0) {
		return false;
	}
	r_bytes.resize(size_t(sz));
	ifs.seekg(0, std::ios::beg);
	if (sz > 0 && !ifs.read(reinterpret_cast<char *>(r_bytes.data()), sz)) {
		return false;
	}
	return true;
}

inline bool write_file_raw(const std::filesystem::path &p_path, const void *p_data, size_t p_len) {
	if (p_path.has_parent_path()) {
		std::filesystem::create_directories(p_path.parent_path());
	}
	std::ofstream ofs(p_path, std::ios::binary | std::ios::trunc);
	if (!ofs.is_open()) {
		return false;
	}
	if (p_len > 0u) {
		ofs.write(reinterpret_cast<const char *>(p_data), std::streamsize(p_len));
	}
	return ofs.good();
}

inline std::string extract_json_string_field(const std::string &p_json, const std::string &p_key) {
	std::string needle = "\"" + p_key + "\"";
	size_t pos = p_json.find(needle);
	if (pos == std::string::npos) {
		return "";
	}
	pos = p_json.find(':', pos + needle.size());
	if (pos == std::string::npos) {
		return "";
	}
	size_t q1 = p_json.find('\"', pos + 1u);
	if (q1 == std::string::npos) {
		return "";
	}
	size_t q2 = q1 + 1u;
	std::string out;
	while (q2 < p_json.size()) {
		if (p_json[q2] == '\\' && q2 + 1u < p_json.size()) {
			out.push_back(p_json[q2 + 1u]);
			q2 += 2u;
			continue;
		}
		if (p_json[q2] == '\"') {
			return out;
		}
		out.push_back(p_json[q2]);
		++q2;
	}
	return "";
}

inline std::vector<std::string> extract_json_string_array(const std::string &p_json, const std::string &p_key) {
	std::vector<std::string> out;
	std::string needle = "\"" + p_key + "\"";
	size_t pos = p_json.find(needle);
	if (pos == std::string::npos) {
		return out;
	}
	size_t b1 = p_json.find('[', pos + needle.size());
	if (b1 == std::string::npos) {
		return out;
	}
	size_t b2 = p_json.find(']', b1 + 1u);
	if (b2 == std::string::npos) {
		return out;
	}
	size_t cur = b1 + 1u;
	while (cur < b2) {
		size_t q1 = p_json.find('\"', cur);
		if (q1 == std::string::npos || q1 >= b2) {
			break;
		}
		size_t q2 = p_json.find('\"', q1 + 1u);
		if (q2 == std::string::npos || q2 > b2) {
			break;
		}
		std::string item = p_json.substr(q1 + 1u, q2 - q1 - 1u);
		if (!item.empty()) {
			out.push_back(std::move(item));
		}
		cur = q2 + 1u;
	}
	return out;
}

inline std::string format_build_id_hex(uint64_t p_build_id) {
	std::ostringstream oss;
	oss << std::hex << std::setw(16) << std::setfill('0') << p_build_id;
	return oss.str();
}

inline bool extract_json_bool_field(const std::string &p_json, const std::string &p_key, bool p_default) {
	std::string needle = "\"" + p_key + "\"";
	size_t pos = p_json.find(needle);
	if (pos == std::string::npos) {
		return p_default;
	}
	pos = p_json.find(':', pos + needle.size());
	if (pos == std::string::npos) {
		return p_default;
	}
	++pos;
	while (pos < p_json.size() && (p_json[pos] == ' ' || p_json[pos] == '\t' || p_json[pos] == '\r' || p_json[pos] == '\n')) {
		++pos;
	}
	if (p_json.compare(pos, 4u, "true") == 0) {
		return true;
	}
	if (p_json.compare(pos, 5u, "false") == 0) {
		return false;
	}
	return p_default;
}

struct PackDefSpec {
	std::string id;
	std::string root_prefix;
	std::string stage = "on_demand";
	bool ship_in_base = false;
	bool restart_required = false;
	std::vector<std::string> dependencies;
};

inline bool is_pack_def_vpath(std::string_view p_vpath, std::string &r_root_prefix, std::string &r_dir_name) {
	static constexpr std::string_view PREFIX = "res://";
	static constexpr std::string_view SUFFIX = "/pack.json";
	if (p_vpath.size() <= PREFIX.size() + SUFFIX.size()) {
		return false;
	}
	if (p_vpath.substr(0, PREFIX.size()) != PREFIX) {
		return false;
	}
	if (p_vpath.substr(p_vpath.size() - SUFFIX.size()) != SUFFIX) {
		return false;
	}
	std::string_view dir_part = p_vpath.substr(0, p_vpath.size() - SUFFIX.size() + 1u);
	std::string_view without_trailing = dir_part.substr(0, dir_part.size() - 1u);
	size_t last_slash = without_trailing.rfind('/');
	if (last_slash == std::string_view::npos || last_slash + 1u >= without_trailing.size()) {
		return false;
	}
	r_root_prefix.assign(dir_part);
	r_dir_name.assign(without_trailing.substr(last_slash + 1u));
	return true;
}

inline std::string serialize_patch_manifest_json(
		const std::string &p_build_id,
		const std::string &p_platform,
		uint64_t p_release_seq,
		const std::string &p_min_force_update_build,
		const std::vector<std::string> &p_cdn_mirrors,
		const std::vector<SlicedPackMeta> &p_packs) {
	std::ostringstream oss;
	oss << "{\n";
	oss << "  \"schema_version\": 1,\n";
	oss << "  \"build_id\": \"" << json_escape(p_build_id) << "\",\n";
	oss << "  \"platform\": \"" << json_escape(p_platform) << "\",\n";
	oss << "  \"release_seq\": " << p_release_seq << ",\n";
	oss << "  \"min_force_update_build\": \"" << json_escape(p_min_force_update_build) << "\",\n";
	oss << "  \"cdn_mirrors\": [";
	for (size_t i = 0; i < p_cdn_mirrors.size(); ++i) {
		if (i > 0u) oss << ", ";
		oss << "\"" << json_escape(p_cdn_mirrors[i]) << "\"";
	}
	oss << "],\n";
	oss << "  \"packs\": [\n";
	for (size_t i = 0; i < p_packs.size(); ++i) {
		const auto &pk = p_packs[i];
		oss << "    {\n";
		oss << "      \"id\": \"" << json_escape(pk.id) << "\",\n";
		oss << "      \"file\": \"" << json_escape(pk.file) << "\",\n";
		oss << "      \"sha256\": \"" << json_escape(pk.sha256) << "\",\n";
		oss << "      \"size\": " << pk.size << ",\n";
		oss << "      \"seq\": " << pk.seq << ",\n";
		oss << "      \"stage\": \"" << json_escape(pk.stage) << "\",\n";
		oss << "      \"restart_required\": " << (pk.restart_required ? "true" : "false") << ",\n";
		oss << "      \"deps\": [";
		for (size_t d = 0; d < pk.deps.size(); ++d) {
			if (d > 0u) oss << ", ";
			oss << "\"" << json_escape(pk.deps[d]) << "\"";
		}
		oss << "]\n";
		oss << "    }" << (i + 1u < p_packs.size() ? "," : "") << "\n";
	}
	oss << "  ]\n";
	oss << "}\n";
	return oss.str();
}

} // namespace detail

/// 对已存在的 manifest.json 原始字节执行离线 Ed25519 签名并输出 64 字节 manifest.sig
inline bool sign_manifest_file(
		const ShieldKeyBundle &p_bundle,
		const std::filesystem::path &p_manifest_path,
		const std::filesystem::path &p_sig_path,
		std::string &r_error) {
	std::vector<uint8_t> raw;
	if (!detail::read_file_raw(p_manifest_path, raw) || raw.empty()) {
		r_error = "无法读取待签名清单: " + p_manifest_path.string();
		return false;
	}
	uint8_t sig[64] = {};
	crypto::ed25519_sign(p_bundle.ed25519_seed, p_bundle.ed25519_pubkey, raw.data(), raw.size(), sig);
	if (!detail::write_file_raw(p_sig_path, sig, sizeof(sig))) {
		r_error = "无法写出清单签名: " + p_sig_path.string();
		return false;
	}
	return true;
}

/// 离线校验 manifest.json 与 64 字节 manifest.sig 的 Ed25519 签名，并可选核验全部切片包的 SHA-256 与包头签名
inline bool verify_manifest_file(
		const ShieldKeyBundle &p_bundle,
		const std::filesystem::path &p_manifest_path,
		const std::filesystem::path &p_sig_path,
		const std::filesystem::path &p_optional_packs_dir,
		uint32_t &r_verified_packs,
		std::string &r_error) {
	r_verified_packs = 0u;
	std::vector<uint8_t> raw;
	if (!detail::read_file_raw(p_manifest_path, raw) || raw.empty()) {
		r_error = "无法读取清单文件: " + p_manifest_path.string();
		return false;
	}
	std::vector<uint8_t> sig;
	if (!detail::read_file_raw(p_sig_path, sig) || sig.size() != 64u) {
		r_error = "清单签名文件缺失或长度非 64 字节: " + p_sig_path.string();
		return false;
	}
	uint8_t diff[32] = {};
	if (crypto::ed25519_verify_digest(p_bundle.ed25519_pubkey, raw.data(), raw.size(), sig.data(), diff) != 0u) {
		r_error = "清单 Ed25519 签名校验失败";
		return false;
	}

	if (p_optional_packs_dir.empty()) {
		return true;
	}

	std::string text(raw.begin(), raw.end());
	auto mat = p_bundle.derive_polymorphic_material();
	size_t packs_pos = text.find("\"packs\"");
	if (packs_pos == std::string::npos) {
		r_error = "清单缺少 packs 字段";
		return false;
	}

	size_t cursor = packs_pos;
	while (true) {
		size_t obj_start = text.find('{', cursor);
		if (obj_start == std::string::npos) {
			break;
		}
		size_t obj_end = text.find('}', obj_start);
		if (obj_end == std::string::npos) {
			r_error = "清单 packs 条目 JSON 括号不闭合";
			return false;
		}
		std::string obj = text.substr(obj_start, obj_end - obj_start + 1u);
		std::string file_name = detail::extract_json_string_field(obj, "file");
		std::string want_sha = detail::extract_json_string_field(obj, "sha256");
		if (file_name.empty() || want_sha.size() != 64u) {
			r_error = "清单分包条目缺少 file 或合法 sha256";
			return false;
		}
		std::filesystem::path pack_path = p_optional_packs_dir / file_name;
		if (!std::filesystem::exists(pack_path)) {
			std::filesystem::path by_basename = p_optional_packs_dir / std::filesystem::path(file_name).filename();
			if (std::filesystem::exists(by_basename)) {
				pack_path = by_basename;
			} else if (p_optional_packs_dir.has_parent_path()) {
				std::filesystem::path by_parent = p_optional_packs_dir.parent_path() / file_name;
				if (std::filesystem::exists(by_parent)) {
					pack_path = by_parent;
				}
			}
		}
		std::vector<uint8_t> pack_bytes;
		if (!detail::read_file_raw(pack_path, pack_bytes)) {
			r_error = "缺失分包文件: " + pack_path.string();
			return false;
		}
		uint8_t digest[32];
		crypto::sha256(pack_bytes.data(), pack_bytes.size(), digest);
		std::string actual_sha = bytes_to_hex_lower(digest, sizeof(digest));
		if (actual_sha != want_sha) {
			r_error = "分包 SHA-256 不匹配: " + file_name;
			return false;
		}
		if (pack_bytes.size() < vfs::SHIELD_HEADER_TOTAL_BYTES) {
			r_error = "分包长度不足包头大小: " + file_name;
			return false;
		}
		auto hdr = vfs::ShieldArchiveHeader::deserialize(pack_bytes.data());
		uint8_t tamper[32] = {};
		bool is_base = (hdr.patch_sequence == 0u);
		auto st = vfs::ShieldPatchGuard::validate_header_policy(
				hdr, pack_bytes.data(), mat, p_bundle.ed25519_pubkey, is_base, 0u, tamper, true);
		if (st != vfs::ShieldMountStatus::OK) {
			r_error = "分包头部验签失败: " + file_name + " status=" + std::to_string(uint32_t(st));
			return false;
		}
		++r_verified_packs;
		cursor = obj_end + 1u;
	}
	return true;
}

/// 执行整工程单趟全局混淆、按 pack.json 自动分包、写出 base.spck 与内容寻址 packs/*.spck 并签发 manifest.json/sig
inline bool slice_and_sign_release(
		const ShieldKeyBundle &p_bundle,
		const SliceOptions &p_opts,
		SliceReleaseSummary &r_summary,
		std::string &r_error) {
	r_summary = SliceReleaseSummary{};
	crypto::BuildPolymorphicMaterial mat = p_bundle.derive_polymorphic_material();

	ShieldPolicyConfig policy;
	if (!p_opts.policy_file_path.empty()) {
		policy.load_from_toml(p_opts.policy_file_path);
	}
	if (!p_opts.gen_dir.empty()) {
		if (!ThinLtoTemplateLinker::emit_all_polymorphic_headers(p_bundle, policy, p_opts.gen_dir, r_error)) {
			return false;
		}
	}

	ExportIgnoreFilter ignore_filter;
	const ExportIgnoreFilter *filter_ptr = nullptr;
	if (!p_opts.ignore_file_path.empty()) {
		ignore_filter.load_file(p_opts.ignore_file_path);
		filter_ptr = &ignore_filter;
	} else if (std::filesystem::exists(p_opts.input_dir / ".exportignore")) {
		ignore_filter.load_file((p_opts.input_dir / ".exportignore").string());
		filter_ptr = &ignore_filter;
	}

	std::vector<StagedAsset> all_staged;
	if (!scan_directory_index(p_opts.input_dir, mat.sip_k0, mat.sip_k1, all_staged, r_error, filter_ptr)) {
		return false;
	}

	if (p_opts.run_code_passes) {
		if (!ShieldPassPipeline::run_on_staged_assets(
					p_bundle,
					policy,
					p_opts.lexicon_dir,
					p_opts.map_output_path,
					all_staged,
					r_summary.pass_stats,
					r_error,
					p_opts.input_dir)) {
			return false;
		}
	}

	// 1. 递归发现全工程任意目录下的 pack.json 分包定义，未标记目录默认归属基础 base 包
	std::map<std::string, detail::PackDefSpec> pack_specs;
	for (const StagedAsset &sa : all_staged) {
		std::string root_prefix;
		std::string dir_name;
		if (!detail::is_pack_def_vpath(sa.virtual_path, root_prefix, dir_name)) {
			continue;
		}
		std::string json_text;
		if (sa.override_bytes.has_value()) {
			json_text.assign(sa.override_bytes->begin(), sa.override_bytes->end());
		} else {
			std::vector<uint8_t> raw_json;
			if (detail::read_file_raw(sa.disk_path, raw_json)) {
				json_text.assign(raw_json.begin(), raw_json.end());
			}
		}
		detail::PackDefSpec spec{};
		spec.id = detail::extract_json_string_field(json_text, "id");
		if (spec.id.empty()) {
			spec.id = dir_name;
		}
		if (spec.id == "base") {
			r_error = "分包 ID 不能使用保留名 base";
			return false;
		}
		if (pack_specs.count(spec.id) > 0u) {
			r_error = "检测到重复分包 ID: " + spec.id;
			return false;
		}
		spec.root_prefix = std::move(root_prefix);
		spec.stage = detail::extract_json_string_field(json_text, "stage");
		if (spec.stage != "boot" && spec.stage != "on_demand") {
			spec.stage = "on_demand";
		}
		bool is_boot_stage = (spec.stage == "boot");
		spec.ship_in_base = detail::extract_json_bool_field(json_text, "ship_in_base", is_boot_stage);
		spec.restart_required = detail::extract_json_bool_field(json_text, "restart_required", is_boot_stage);
		spec.dependencies = detail::extract_json_string_array(json_text, "dependencies");
		pack_specs[spec.id] = std::move(spec);
	}

	// 按目录前缀长度降序排列，保证嵌套子分包资产优先归属内层 pack.json 不混入父包
	std::vector<const detail::PackDefSpec *> ordered_specs;
	ordered_specs.reserve(pack_specs.size());
	for (const auto &kv : pack_specs) {
		ordered_specs.push_back(&kv.second);
	}
	std::sort(ordered_specs.begin(), ordered_specs.end(),
			[](const detail::PackDefSpec *a, const detail::PackDefSpec *b) {
				if (a->root_prefix.size() != b->root_prefix.size()) {
					return a->root_prefix.size() > b->root_prefix.size();
				}
				return a->id < b->id;
			});

	// 2. 按最长 pack.json 前缀将全局混淆后的资产切入各独立分包，未命中全部归入 base
	std::vector<StagedAsset> base_ship_assets;
	std::vector<StagedAsset> base_slice;
	std::map<std::string, std::vector<StagedAsset>> custom_slices;

	for (const StagedAsset &sa : all_staged) {
		const detail::PackDefSpec *owner_spec = nullptr;
		for (const detail::PackDefSpec *cand : ordered_specs) {
			if (sa.virtual_path.rfind(cand->root_prefix, 0) == 0) {
				owner_spec = cand;
				break;
			}
		}
		if (owner_spec != nullptr) {
			custom_slices[owner_spec->id].push_back(sa);
			if (owner_spec->ship_in_base) {
				base_ship_assets.push_back(sa);
			}
		} else {
			base_slice.push_back(sa);
			base_ship_assets.push_back(sa);
		}
	}

	std::filesystem::create_directories(p_opts.out_dir);
	std::filesystem::path packs_dir = p_opts.out_dir / "packs";
	std::filesystem::create_directories(packs_dir);

	// 3. 写出完整冷启安装底包 base.spck
	if (p_opts.emit_base_archive) {
		r_summary.base_archive_path = p_opts.out_dir / "base.spck";
		uint32_t base_perms = vfs::SHIELD_PERM_ASSETS_ONLY |
				vfs::SHIELD_PERM_BASE_ARCHIVE |
				vfs::SHIELD_PERM_ALLOW_SCRIPTS |
				vfs::SHIELD_PERM_ALLOW_SCENES_WITH_INLINE_CODE;
		ArchiveWriteMeta base_meta{};
		if (!write_signed_archive_from_staged(
					p_bundle, base_ship_assets, 0u, base_perms, r_summary.base_archive_path, base_meta, r_error)) {
			return false;
		}
	}

	// 4. 按拓扑顺序写出基础底包切片与全部声明的独立分包切片
	uint64_t effective_seq = p_opts.release_seq > 0u ? p_opts.release_seq : 1u;
	uint32_t patch_perms = vfs::SHIELD_PERM_ASSETS_ONLY |
			vfs::SHIELD_PERM_ALLOW_SCRIPTS |
			vfs::SHIELD_PERM_ALLOW_SCENES_WITH_INLINE_CODE;

	std::set<std::string> emitted_ids;
	auto emit_slice = [&](
							  const std::string &p_pack_id,
							  const std::vector<StagedAsset> &p_assets,
							  const std::string &p_stage,
							  bool p_restart_required,
							  const std::vector<std::string> &p_raw_deps) -> bool {
		if (p_assets.empty()) {
			return true;
		}
		if (!p_opts.only_modules.empty() && p_opts.only_modules.count(p_pack_id) == 0u) {
			return true;
		}
		std::filesystem::path tmp_out = packs_dir / (p_pack_id + ".tmp.spck");
		ArchiveWriteMeta wmeta{};
		if (!write_signed_archive_from_staged(p_bundle, p_assets, effective_seq, patch_perms, tmp_out, wmeta, r_error)) {
			return false;
		}
		std::string ca_name = p_pack_id + "_" + wmeta.sha256_hex.substr(0, 8) + ".spck";
		std::filesystem::path final_out = packs_dir / ca_name;
		std::error_code ec;
		std::filesystem::remove(final_out, ec);
		std::filesystem::rename(tmp_out, final_out, ec);
		if (ec) {
			r_error = "重命名内容寻址分包失败: " + final_out.string();
			return false;
		}
		SlicedPackMeta pm{};
		pm.id = p_pack_id;
		pm.file = "packs/" + ca_name;
		pm.sha256 = wmeta.sha256_hex;
		pm.size = wmeta.byte_size;
		pm.seq = effective_seq;
		pm.stage = p_stage;
		pm.restart_required = p_restart_required;
		pm.deps = p_raw_deps;
		pm.asset_count = wmeta.asset_count;
		pm.page_count = wmeta.page_count;
		emitted_ids.insert(p_pack_id);
		r_summary.packs.push_back(std::move(pm));
		return true;
	};

	// 先输出启动期基础分包（按显式依赖拓扑序），再输出 base，最后输出按需分包
	std::vector<std::string> boot_pack_ids;
	std::vector<std::string> on_demand_pack_ids;
	for (const auto &kv : custom_slices) {
		const auto it = pack_specs.find(kv.first);
		if (it == pack_specs.end()) {
			continue;
		}
		if (it->second.stage == "boot") {
			boot_pack_ids.push_back(kv.first);
		} else {
			on_demand_pack_ids.push_back(kv.first);
		}
	}

	std::set<std::string> emitted_boot_set;
	std::vector<std::string> base_deps;
	bool progressed = true;
	while (emitted_boot_set.size() < boot_pack_ids.size() && progressed) {
		progressed = false;
		for (const std::string &pack_id : boot_pack_ids) {
			if (emitted_boot_set.count(pack_id) > 0u) {
				continue;
			}
			const auto &spec = pack_specs.at(pack_id);
			bool deps_ready = true;
			for (const std::string &d : spec.dependencies) {
				if (std::find(boot_pack_ids.begin(), boot_pack_ids.end(), d) != boot_pack_ids.end() &&
						emitted_boot_set.count(d) == 0u) {
					deps_ready = false;
					break;
				}
			}
			if (!deps_ready) {
				continue;
			}
			if (!emit_slice(pack_id, custom_slices.at(pack_id), spec.stage, spec.restart_required, spec.dependencies)) {
				return false;
			}
			emitted_boot_set.insert(pack_id);
			if (spec.ship_in_base && emitted_ids.count(pack_id) > 0u) {
				base_deps.push_back(pack_id);
			}
			progressed = true;
		}
	}
	for (const std::string &pack_id : boot_pack_ids) {
		if (emitted_boot_set.count(pack_id) == 0u) {
			const auto &spec = pack_specs.at(pack_id);
			if (!emit_slice(pack_id, custom_slices.at(pack_id), spec.stage, spec.restart_required, spec.dependencies)) {
				return false;
			}
			if (spec.ship_in_base && emitted_ids.count(pack_id) > 0u) {
				base_deps.push_back(pack_id);
			}
		}
	}

	if (!emit_slice("base", base_slice, "boot", true, base_deps)) {
		return false;
	}

	for (const std::string &pack_id : on_demand_pack_ids) {
		const auto &spec = pack_specs.at(pack_id);
		std::vector<std::string> deps;
		if (emitted_ids.count("base")) {
			deps.push_back("base");
		}
		for (const std::string &d : spec.dependencies) {
			if (std::find(deps.begin(), deps.end(), d) == deps.end()) {
				deps.push_back(d);
			}
		}
		if (!emit_slice(pack_id, custom_slices.at(pack_id), spec.stage, spec.restart_required, deps)) {
			return false;
		}
	}

	// 过滤掉未生成切片的依赖引用，确保 manifest 依赖图自洽
	for (auto &pk : r_summary.packs) {
		std::vector<std::string> valid_deps;
		for (const std::string &d : pk.deps) {
			if (emitted_ids.count(d) && d != pk.id) {
				valid_deps.push_back(d);
			}
		}
		pk.deps = std::move(valid_deps);
	}

	// 5. 生成并签名 manifest.json + manifest.sig
	r_summary.build_id = !p_opts.build_id_override.empty()
			? p_opts.build_id_override
			: detail::format_build_id_hex(mat.build_id);
	r_summary.release_seq = effective_seq;
	std::string min_force = !p_opts.min_force_update_build.empty()
			? p_opts.min_force_update_build
			: r_summary.build_id;

	std::string manifest_json = detail::serialize_patch_manifest_json(
			r_summary.build_id,
			p_opts.platform,
			effective_seq,
			min_force,
			p_opts.cdn_mirrors,
			r_summary.packs);

	r_summary.manifest_path = p_opts.out_dir / "manifest.json";
	r_summary.signature_path = p_opts.out_dir / "manifest.sig";
	if (!detail::write_file_raw(r_summary.manifest_path, manifest_json.data(), manifest_json.size())) {
		r_error = "写出 manifest.json 失败";
		return false;
	}
	if (!sign_manifest_file(p_bundle, r_summary.manifest_path, r_summary.signature_path, r_error)) {
		return false;
	}
	return true;
}

} // namespace shield::cli
