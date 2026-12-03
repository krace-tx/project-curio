#pragma once

#include "../codegen/bridge_name_gen.h"
#include "../config/key_store.h"
#include "../config/policy_config.h"
#include "../frontend/godot_api_exempt.h"
#include "../passes/scan_pass.h"
#include "../../../godot-module/shield/crypto/sha2.h"
#include <algorithm>
#include <cctype>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <map>
#include <set>
#include <sstream>
#include <string>
#include <string_view>
#include <unordered_set>
#include <vector>

namespace shield::cli {

struct DoctorFingerprint {
	std::string build_id;
	std::string pubkey_sha256;
	std::string policy_sha256;
	std::string patches_sha256;
	std::string module_sha256;
	std::string bridge_class;
};

struct DoctorCheckResult {
	std::string id;
	std::string level;
	std::string message;
	std::string fix_cmd;
};

namespace doctor_detail {

inline std::string to_lower_hex(const uint8_t *p_data, size_t p_len) {
	return hex_encode(p_data, p_len);
}

inline std::string to_hex_u64(uint64_t p_v) {
	std::ostringstream oss;
	oss << std::hex << std::setw(16) << std::setfill('0') << p_v;
	return oss.str();
}

inline std::string json_escape(std::string_view p_s) {
	std::string out;
	out.reserve(p_s.size() + 8u);
	for (unsigned char c : p_s) {
		switch (c) {
			case '"': out += "\\\""; break;
			case '\\': out += "\\\\"; break;
			case '\b': out += "\\b"; break;
			case '\f': out += "\\f"; break;
			case '\n': out += "\\n"; break;
			case '\r': out += "\\r"; break;
			case '\t': out += "\\t"; break;
			default:
				if (c < 0x20u) {
					std::ostringstream u;
					u << "\\u" << std::hex << std::setw(4) << std::setfill('0') << int(c);
					out += u.str();
				} else {
					out.push_back(char(c));
				}
				break;
		}
	}
	return out;
}

inline bool read_file_raw(const std::filesystem::path &p_path, std::vector<uint8_t> &r_out) {
	std::ifstream ifs(p_path, std::ios::binary | std::ios::ate);
	if (!ifs.is_open()) {
		return false;
	}
	std::streamsize sz = ifs.tellg();
	if (sz < 0) {
		return false;
	}
	r_out.resize(size_t(sz));
	ifs.seekg(0, std::ios::beg);
	if (sz > 0 && !ifs.read(reinterpret_cast<char *>(r_out.data()), sz)) {
		return false;
	}
	return true;
}

inline bool read_file_text(const std::filesystem::path &p_path, std::string &r_out) {
	std::vector<uint8_t> bytes;
	if (!read_file_raw(p_path, bytes)) {
		return false;
	}
	r_out.assign(bytes.begin(), bytes.end());
	return true;
}

inline std::vector<uint8_t> normalize_lf(const std::vector<uint8_t> &p_in) {
	std::vector<uint8_t> out;
	out.reserve(p_in.size());
	for (size_t i = 0; i < p_in.size(); ++i) {
		if (p_in[i] == '\r' && i + 1u < p_in.size() && p_in[i + 1u] == '\n') {
			continue;
		}
		out.push_back(p_in[i]);
	}
	return out;
}

inline bool sha256_file_raw_hex(const std::filesystem::path &p_path, std::string &r_hex) {
	std::vector<uint8_t> data;
	if (!read_file_raw(p_path, data)) {
		return false;
	}
	uint8_t digest[32];
	crypto::sha256(data.data(), data.size(), digest);
	r_hex = to_lower_hex(digest, 32u);
	return true;
}

inline bool sha256_file_lf_hex(const std::filesystem::path &p_path, std::string &r_hex) {
	std::vector<uint8_t> data;
	if (!read_file_raw(p_path, data)) {
		return false;
	}
	std::vector<uint8_t> lf = normalize_lf(data);
	uint8_t digest[32];
	crypto::sha256(lf.data(), lf.size(), digest);
	r_hex = to_lower_hex(digest, 32u);
	return true;
}

struct JsonValue {
	enum Kind {
		J_NULL,
		J_BOOL,
		J_NUMBER,
		J_STRING,
		J_ARRAY,
		J_OBJECT,
	};
	Kind kind = J_NULL;
	bool bool_val = false;
	std::string str_val;
	std::vector<JsonValue> arr_val;
	std::map<std::string, JsonValue> obj_val;

	const JsonValue *find(const std::string &p_key) const {
		if (kind != J_OBJECT) {
			return nullptr;
		}
		auto it = obj_val.find(p_key);
		return it == obj_val.end() ? nullptr : &it->second;
	}

	std::string get_string(const std::string &p_key, const std::string &p_default = "") const {
		const JsonValue *v = find(p_key);
		return (v && v->kind == J_STRING) ? v->str_val : p_default;
	}
};

class JsonParser {
	std::string_view src;
	size_t pos = 0;

	void skip_ws() {
		while (pos < src.size() && (src[pos] == ' ' || src[pos] == '\t' || src[pos] == '\r' || src[pos] == '\n')) {
			++pos;
		}
	}

	bool parse_string(std::string &r_out) {
		if (pos >= src.size() || src[pos] != '"') {
			return false;
		}
		++pos;
		r_out.clear();
		while (pos < src.size()) {
			char c = src[pos++];
			if (c == '"') {
				return true;
			}
			if (c == '\\') {
				if (pos >= src.size()) return false;
				char esc = src[pos++];
				switch (esc) {
					case '"': r_out.push_back('"'); break;
					case '\\': r_out.push_back('\\'); break;
					case '/': r_out.push_back('/'); break;
					case 'b': r_out.push_back('\b'); break;
					case 'f': r_out.push_back('\f'); break;
					case 'n': r_out.push_back('\n'); break;
					case 'r': r_out.push_back('\r'); break;
					case 't': r_out.push_back('\t'); break;
					case 'u':
						if (pos + 4u > src.size()) return false;
						r_out.push_back('?');
						pos += 4u;
						break;
					default:
						return false;
				}
			} else {
				r_out.push_back(c);
			}
		}
		return false;
	}

public:
	explicit JsonParser(std::string_view p_src) : src(p_src) {}

	bool parse(JsonValue &r_val) {
		skip_ws();
		if (pos >= src.size()) return false;
		char c = src[pos];
		if (c == '"') {
			r_val = JsonValue{};
			r_val.kind = JsonValue::J_STRING;
			return parse_string(r_val.str_val);
		}
		if (c == '{') {
			++pos;
			r_val = JsonValue{};
			r_val.kind = JsonValue::J_OBJECT;
			skip_ws();
			if (pos < src.size() && src[pos] == '}') {
				++pos;
				return true;
			}
			while (pos < src.size()) {
				skip_ws();
				std::string k;
				if (!parse_string(k)) return false;
				skip_ws();
				if (pos >= src.size() || src[pos] != ':') return false;
				++pos;
				JsonValue v;
				if (!parse(v)) return false;
				r_val.obj_val[std::move(k)] = std::move(v);
				skip_ws();
				if (pos >= src.size()) return false;
				if (src[pos] == '}') {
					++pos;
					return true;
				}
				if (src[pos] != ',') return false;
				++pos;
			}
			return false;
		}
		if (c == '[') {
			++pos;
			r_val = JsonValue{};
			r_val.kind = JsonValue::J_ARRAY;
			skip_ws();
			if (pos < src.size() && src[pos] == ']') {
				++pos;
				return true;
			}
			while (pos < src.size()) {
				JsonValue elem;
				if (!parse(elem)) return false;
				r_val.arr_val.push_back(std::move(elem));
				skip_ws();
				if (pos >= src.size()) return false;
				if (src[pos] == ']') {
					++pos;
					return true;
				}
				if (src[pos] != ',') return false;
				++pos;
			}
			return false;
		}
		if (src.substr(pos, 4u) == "true") {
			pos += 4u;
			r_val = JsonValue{};
			r_val.kind = JsonValue::J_BOOL;
			r_val.bool_val = true;
			return true;
		}
		if (src.substr(pos, 5u) == "false") {
			pos += 5u;
			r_val = JsonValue{};
			r_val.kind = JsonValue::J_BOOL;
			r_val.bool_val = false;
			return true;
		}
		if (src.substr(pos, 4u) == "null") {
			pos += 4u;
			r_val = JsonValue{};
			r_val.kind = JsonValue::J_NULL;
			return true;
		}
		size_t start = pos;
		if (src[pos] == '-') ++pos;
		while (pos < src.size() && (std::isdigit(static_cast<unsigned char>(src[pos])) || src[pos] == '.' || src[pos] == 'e' || src[pos] == 'E' || src[pos] == '+' || src[pos] == '-')) {
			++pos;
		}
		if (pos == start) return false;
		r_val = JsonValue{};
		r_val.kind = JsonValue::J_NUMBER;
		r_val.str_val.assign(src.substr(start, pos - start));
		return true;
	}
};

inline bool parse_json(std::string_view p_text, JsonValue &r_out) {
	JsonParser parser(p_text);
	return parser.parse(r_out);
}

inline std::string strip_quotes(std::string_view p_val) {
	std::string s = ShieldPolicyConfig::trim_ws(std::string(p_val));
	if (s.size() >= 2u && s.front() == '"' && s.back() == '"') {
		return s.substr(1u, s.size() - 2u);
	}
	return s;
}

inline bool is_machine_absolute_path(std::string_view p_path) {
	if (p_path.empty()) return false;
	if (p_path.front() == '/' || p_path.front() == '~' || p_path.front() == '\\') {
		return true;
	}
	if (p_path.size() >= 3u && std::isalpha(static_cast<unsigned char>(p_path[0])) && p_path[1] == ':' && (p_path[2] == '/' || p_path[2] == '\\')) {
		return true;
	}
	return false;
}

inline std::string map_preset_platform_tag(std::string_view p_name) {
	if (p_name == "Windows Desktop") return "windows";
	if (p_name == "macOS") return "macos";
	if (p_name == "Linux" || p_name == "Linux/X11") return "linuxbsd";
	if (p_name == "Android") return "android";
	if (p_name == "iOS") return "ios";
	if (p_name == "Web") return "web";
	return "";
}

inline bool is_ident_char(char c) {
	unsigned char uc = static_cast<unsigned char>(c);
	return std::isalnum(uc) || c == '_';
}

inline void collect_regex_like_ident_after(
		const std::string &p_src,
		const std::string &p_prefix,
		std::unordered_set<std::string> &r_out) {
	size_t pos = 0u;
	while ((pos = p_src.find(p_prefix, pos)) != std::string::npos) {
		size_t q = pos + p_prefix.size();
		while (q < p_src.size() && (p_src[q] == ' ' || p_src[q] == '\t')) ++q;
		size_t b = q;
		while (q < p_src.size() && is_ident_char(p_src[q])) ++q;
		if (q > b && (q >= p_src.size() || !is_ident_char(p_src[q]))) {
			if (pos == 0u || !is_ident_char(p_src[pos - 1u])) {
				r_out.insert(p_src.substr(b, q - b));
			}
		}
		pos += p_prefix.size();
	}
}

inline void collect_quoted_call_arg(
		const std::string &p_src,
		const std::string &p_marker,
		std::unordered_set<std::string> &r_out) {
	size_t pos = 0u;
	while ((pos = p_src.find(p_marker, pos)) != std::string::npos) {
		if (pos > 0u && is_ident_char(p_src[pos - 1u])) {
			pos += p_marker.size();
			continue;
		}
		size_t q = pos + p_marker.size();
		while (q < p_src.size() && (p_src[q] == ' ' || p_src[q] == '\t')) ++q;
		if (q < p_src.size() && (p_src[q] == '"' || p_src[q] == '\'')) {
			char quote = p_src[q++];
			size_t b = q;
			while (q < p_src.size() && is_ident_char(p_src[q])) ++q;
			if (q > b && q < p_src.size() && p_src[q] == quote) {
				r_out.insert(p_src.substr(b, q - b));
			}
		}
		pos += p_marker.size();
	}
}

inline bool is_path_prefix_exempt(const std::string &p_rel_vpath, const ShieldPolicyConfig &p_policy) {
	return p_policy.is_path_exempt(p_rel_vpath);
}

} // namespace doctor_detail

/// 基于统一 LF 规范化口径计算当前密钥、策略、引擎补丁与安全模块的五维一致性指纹
inline bool compute_project_fingerprints(
		const ShieldKeyBundle &p_bundle,
		const std::filesystem::path &p_policy_path,
		const std::filesystem::path &p_native_dir,
		DoctorFingerprint &r_fp,
		std::string &r_error,
		const std::filesystem::path &p_project_root = {}) {
	auto mat = p_bundle.derive_polymorphic_material();
	r_fp.build_id = doctor_detail::to_hex_u64(mat.build_id);

	uint8_t pk_hash[32];
	crypto::sha256(p_bundle.ed25519_pubkey, 32u, pk_hash);
	r_fp.pubkey_sha256 = doctor_detail::to_lower_hex(pk_hash, 32u);

	ShieldPolicyConfig policy_for_fp;
	if (!policy_for_fp.load_from_toml(p_policy_path.string())) {
		r_error = "无法读取策略文件: " + p_policy_path.string();
		return false;
	}
	(void)p_project_root;
	r_fp.policy_sha256 = policy_for_fp.compute_template_policy_fingerprint();

	std::filesystem::path patch_dir = p_native_dir / "engine-patches";
	std::vector<std::filesystem::path> patches;
	std::error_code ec;
	if (std::filesystem::is_directory(patch_dir, ec)) {
		for (const auto &ent : std::filesystem::directory_iterator(patch_dir, ec)) {
			if (ent.is_regular_file() && ent.path().extension() == ".patch") {
				patches.push_back(ent.path());
			}
		}
	}
	std::sort(patches.begin(), patches.end(), [](const auto &a, const auto &b) {
		return a.filename().generic_string() < b.filename().generic_string();
	});
	crypto::Sha256Ctx pctx;
	pctx.init();
	for (const auto &pf : patches) {
		std::vector<uint8_t> raw;
		if (!doctor_detail::read_file_raw(pf, raw)) {
			r_error = "读取引擎补丁失败: " + pf.string();
			return false;
		}
		std::vector<uint8_t> lf = doctor_detail::normalize_lf(raw);
		std::string hdr = pf.filename().generic_string() + "\n";
		pctx.update(reinterpret_cast<const uint8_t *>(hdr.data()), hdr.size());
		pctx.update(lf.data(), lf.size());
		uint8_t sep = 0u;
		pctx.update(&sep, 1u);
	}
	uint8_t p_digest[32];
	pctx.finalize(p_digest);
	r_fp.patches_sha256 = doctor_detail::to_lower_hex(p_digest, 32u);

	std::filesystem::path mod_dir = p_native_dir / "godot-module" / "shield";
	if (!std::filesystem::is_directory(mod_dir, ec)) {
		r_error = "安全模块目录不存在: " + mod_dir.string();
		return false;
	}
	std::vector<std::pair<std::string, std::filesystem::path>> mod_files;
	for (const auto &ent : std::filesystem::recursive_directory_iterator(mod_dir, ec)) {
		if (!ent.is_regular_file()) {
			continue;
		}
		std::string fname = ent.path().filename().string();
		if (fname == ".DS_Store" || ent.path().extension() == ".md") {
			continue;
		}
		std::filesystem::path rel = std::filesystem::relative(ent.path(), mod_dir, ec);
		std::string rel_posix = rel.generic_string();
		if (rel_posix.rfind("generated/", 0u) == 0u || rel_posix.find("__pycache__") != std::string::npos) {
			continue;
		}
		mod_files.emplace_back(rel_posix, ent.path());
	}
	std::sort(mod_files.begin(), mod_files.end(), [](const auto &a, const auto &b) {
		return a.first < b.first;
	});
	crypto::Sha256Ctx mctx;
	mctx.init();
	for (const auto &kv : mod_files) {
		std::vector<uint8_t> raw;
		if (!doctor_detail::read_file_raw(kv.second, raw)) {
			r_error = "读取安全模块源码失败: " + kv.second.string();
			return false;
		}
		std::vector<uint8_t> lf = doctor_detail::normalize_lf(raw);
		std::string hdr = kv.first + "\n";
		mctx.update(reinterpret_cast<const uint8_t *>(hdr.data()), hdr.size());
		mctx.update(lf.data(), lf.size());
		uint8_t sep = 0u;
		mctx.update(&sep, 1u);
	}
	uint8_t m_digest[32];
	mctx.finalize(m_digest);
	r_fp.module_sha256 = doctor_detail::to_lower_hex(m_digest, 32u);

	BridgeNameTable bridge = BridgeNameTable::derive(p_bundle);
	r_fp.bridge_class = bridge.class_name;
	return true;
}

inline int cmd_doctor(const std::vector<std::string> &args) {
	bool fingerprint_only = false;
	bool json_output = false;
	bool strict_templates = false;
	std::string project_arg;
	std::string key_arg;
	std::string policy_arg;
	std::string native_arg;
	std::string templates_arg;
	std::string godot_tag_arg;
	std::string platform_arg;

	for (size_t i = 0; i < args.size(); ++i) {
		if (args[i] == "--fingerprint-json") fingerprint_only = true;
		else if (args[i] == "--json") json_output = true;
		else if (args[i] == "--strict-templates") strict_templates = true;
		else if (args[i] == "--project" && i + 1 < args.size()) project_arg = args[++i];
		else if (args[i] == "--key" && i + 1 < args.size()) key_arg = args[++i];
		else if (args[i] == "--policy" && i + 1 < args.size()) policy_arg = args[++i];
		else if (args[i] == "--native-dir" && i + 1 < args.size()) native_arg = args[++i];
		else if (args[i] == "--templates-dir" && i + 1 < args.size()) templates_arg = args[++i];
		else if (args[i] == "--godot-tag" && i + 1 < args.size()) godot_tag_arg = args[++i];
		else if (args[i] == "--platform" && i + 1 < args.size()) platform_arg = args[++i];
	}

	std::filesystem::path project_root = project_arg.empty() ? std::filesystem::current_path() : std::filesystem::path(project_arg);
	std::filesystem::path native_dir = native_arg.empty() ? (project_root / "addons/shield_exporter/native") : std::filesystem::path(native_arg);
	std::filesystem::path key_path = key_arg.empty() ? (project_root / "build/master.skey") : std::filesystem::path(key_arg);
	std::filesystem::path policy_path = policy_arg.empty() ? (native_dir / "profiles/default_policy.toml") : std::filesystem::path(policy_arg);

	if (fingerprint_only) {
		ShieldKeyBundle bundle;
		if (!bundle.load_from_file(key_path.string())) {
			std::cerr << "加载密钥文件失败: " << key_path.string() << "\n";
			return 1;
		}
		DoctorFingerprint fp;
		std::string err;
		if (!compute_project_fingerprints(bundle, policy_path, native_dir, fp, err, project_arg.empty() ? std::filesystem::path{} : project_root)) {
			std::cerr << err << "\n";
			return 1;
		}
		std::cout << "{"
				  << "\"schema_version\":1,"
				  << "\"build_id\":\"" << doctor_detail::json_escape(fp.build_id) << "\","
				  << "\"pubkey_sha256\":\"" << doctor_detail::json_escape(fp.pubkey_sha256) << "\","
				  << "\"policy_sha256\":\"" << doctor_detail::json_escape(fp.policy_sha256) << "\","
				  << "\"patches_sha256\":\"" << doctor_detail::json_escape(fp.patches_sha256) << "\","
				  << "\"module_sha256\":\"" << doctor_detail::json_escape(fp.module_sha256) << "\","
				  << "\"bridge_class\":\"" << doctor_detail::json_escape(fp.bridge_class) << "\""
				  << "}\n";
		return 0;
	}

	std::string godot_tag = godot_tag_arg;
	if (godot_tag.empty()) {
		std::string lock_text;
		doctor_detail::JsonValue lock_json;
		if (doctor_detail::read_file_text(project_root / ".godot/godot_env_lock.json", lock_text) &&
				doctor_detail::parse_json(lock_text, lock_json)) {
			godot_tag = lock_json.get_string("git_tag", "");
		}
		if (godot_tag.empty()) {
			godot_tag = "4.7.1-stable";
		}
	}

	std::filesystem::path templates_dir = templates_arg.empty()
			? (project_root / "build/templates" / godot_tag)
			: std::filesystem::path(templates_arg);
	std::filesystem::path gen_dir = native_dir / "godot-module/shield/generated";

	std::vector<DoctorCheckResult> checks;
	ShieldKeyBundle bundle;
	bool has_key = bundle.load_from_file(key_path.string());
	ShieldPolicyConfig policy;
	bool has_policy = policy.load_from_toml(policy_path.string());
	DoctorFingerprint fp{};
	bool has_fp = false;

	if (!has_key) {
		checks.push_back({
			"master_key",
			"FAIL",
			"离线主密钥缺失或格式非法: " + key_path.string(),
			"请同步团队离线主密钥至 " + key_path.string() + "；仅首次新建项目可执行 ./build/shield-cli/shield-cli keygen --out " + key_path.string()
		});
	} else if (!has_policy) {
		checks.push_back({
			"master_key",
			"FAIL",
			"策略配置文件无法读取: " + policy_path.string(),
			"检查文件是否存在: " + policy_path.string()
		});
	} else {
		std::string err;
		has_fp = compute_project_fingerprints(bundle, policy_path, native_dir, fp, err, project_root);
		if (!has_fp) {
			checks.push_back({ "master_key", "FAIL", err, "" });
		} else {
			checks.push_back({
				"master_key",
				"PASS",
				"build_id=" + fp.build_id + " bridge=" + fp.bridge_class,
				""
			});
		}
	}

	// 2. generated/*.gen.h 配对检查
	{
		static constexpr const char *REQ_HEADERS[] = {
			"shield_polymorphic.gen.h",
			"shield_vm_isa.gen.h",
			"shield_gateway_slots.gen.h",
			"shield_tokenizer_perm.gen.h",
			"shield_bridge_names.gen.h",
		};
		std::string codegen_fix = "./build/shield-cli/shield-cli codegen --key " + key_path.string() +
				" --policy " + policy_path.string() + " --out " + gen_dir.string();
		std::vector<std::string> header_issues;
		for (const char *hname : REQ_HEADERS) {
			if (!std::filesystem::is_regular_file(gen_dir / hname)) {
				header_issues.emplace_back(std::string("缺失 ") + hname);
			}
		}
		if (has_fp && std::filesystem::is_regular_file(gen_dir / "shield_bridge_names.gen.h")) {
			std::string br_text;
			doctor_detail::read_file_text(gen_dir / "shield_bridge_names.gen.h", br_text);
			std::string expect_def = "#define SHIELD_BRIDGE_CLASS_IDENT " + fp.bridge_class;
			if (br_text.find(expect_def) == std::string::npos) {
				header_issues.push_back("shield_bridge_names.gen.h 与当前密钥不匹配");
			}
		}
		if (has_key && std::filesystem::is_regular_file(gen_dir / "shield_polymorphic.gen.h")) {
			std::string poly_text;
			doctor_detail::read_file_text(gen_dir / "shield_polymorphic.gen.h", poly_text);
			uint8_t pk_xor = bundle.ed25519_pubkey[0];
			(void)pk_xor;
			if (poly_text.find("evaluate_whitebox_root") == std::string::npos) {
				header_issues.push_back("shield_polymorphic.gen.h 内容异常");
			}
		}
		if (has_policy && std::filesystem::is_regular_file(gen_dir / "shield_gateway_slots.gen.h")) {
			std::string gw_text;
			doctor_detail::read_file_text(gen_dir / "shield_gateway_slots.gen.h", gw_text);
			std::string expect_cnt = "GATEWAY_SLOT_COUNT = " + std::to_string(policy.routed_methods.size()) + "u;";
			if (gw_text.find(expect_cnt) == std::string::npos) {
				header_issues.push_back("shield_gateway_slots.gen.h 与当前 routed_methods 数量不匹配");
			}
		}
		if (!header_issues.empty()) {
			std::string joined;
			for (size_t i = 0; i < header_issues.size(); ++i) {
				if (i > 0) joined += "; ";
				joined += header_issues[i];
			}
			checks.push_back({ "generated_headers", "FAIL", joined, codegen_fix });
		} else {
			checks.push_back({ "generated_headers", "PASS", "5 个多态生成头与当前密钥和策略一致", "" });
		}
	}

	// 3. 定制模板指纹清单与制品完整性校验
	{
		std::filesystem::path manifest_path = templates_dir / "shield_template.manifest.json";
		std::string plat_hint = platform_arg.empty() ? "macos" : platform_arg;
		std::string tpl_fix = "python3 addons/shield_exporter/native/scripts/build_custom_templates.py --clone --branch " +
				godot_tag + " --platform " + plat_hint + " --key " + key_path.string();
		if (!std::filesystem::is_regular_file(manifest_path)) {
			bool require_fail = strict_templates || !platform_arg.empty();
			checks.push_back({
				"template_manifest",
				require_fail ? "FAIL" : "WARN",
				"缺少定制模板指纹清单: " + manifest_path.string(),
				tpl_fix
			});
		} else {
			std::string mtext;
			doctor_detail::JsonValue mjson;
			if (!doctor_detail::read_file_text(manifest_path, mtext) || !doctor_detail::parse_json(mtext, mjson)) {
				checks.push_back({ "template_manifest", "FAIL", "模板指纹清单 JSON 解析失败", tpl_fix });
			} else {
				std::vector<std::string> mismatches;
				if (mjson.get_string("godot_tag") != godot_tag) mismatches.push_back("godot_tag 漂移");
				if (has_fp) {
					if (mjson.get_string("build_id") != fp.build_id) mismatches.push_back("build_id 不匹配");
					if (mjson.get_string("pubkey_sha256") != fp.pubkey_sha256) mismatches.push_back("pubkey_sha256 不匹配");
					if (mjson.get_string("policy_sha256") != fp.policy_sha256) mismatches.push_back("policy_sha256 策略已变更");
					if (mjson.get_string("patches_sha256") != fp.patches_sha256) mismatches.push_back("patches_sha256 引擎补丁已变更");
					if (mjson.get_string("module_sha256") != fp.module_sha256) mismatches.push_back("module_sha256 安全模块源码已变更");
				}
				const doctor_detail::JsonValue *arts = mjson.find("artifacts");
				if (!arts || arts->kind != doctor_detail::JsonValue::J_OBJECT) {
					mismatches.push_back("清单缺少 artifacts 字段");
				} else {
					auto verify_platform_entry = [&](const std::string &p_plat) {
						const doctor_detail::JsonValue *pobj = arts->find(p_plat);
						if (!pobj || pobj->kind != doctor_detail::JsonValue::J_OBJECT) {
							mismatches.push_back("清单未记录平台产物: " + p_plat);
							return;
						}
						const doctor_detail::JsonValue *files = pobj->find("files");
						if (!files || files->kind != doctor_detail::JsonValue::J_OBJECT || files->obj_val.empty()) {
							mismatches.push_back("平台制品文件表为空: " + p_plat);
							return;
						}
						for (const auto &kv : files->obj_val) {
							if (kv.second.kind != doctor_detail::JsonValue::J_STRING) continue;
							std::string actual_hex;
							std::filesystem::path fpath = templates_dir / kv.first;
							if (!doctor_detail::sha256_file_raw_hex(fpath, actual_hex)) {
								mismatches.push_back("缺失模板制品: " + kv.first);
							} else if (actual_hex != kv.second.str_val) {
								mismatches.push_back("模板制品哈希篡改或过期: " + kv.first);
							}
						}
					};
					if (!platform_arg.empty()) {
						verify_platform_entry(platform_arg);
					} else {
						for (const auto &kv : arts->obj_val) {
							verify_platform_entry(kv.first);
						}
					}
				}
				if (!mismatches.empty()) {
					std::string joined;
					for (size_t i = 0; i < mismatches.size(); ++i) {
						if (i > 0) joined += "; ";
						joined += mismatches[i];
					}
					checks.push_back({ "template_manifest", "FAIL", joined, tpl_fix });
				} else {
					checks.push_back({
						"template_manifest",
						"PASS",
						"定制模板指纹与制品完整性校验通过: " + templates_dir.string(),
						""
					});
				}
			}
		}
	}

	// 4. export_presets.cfg 安全约束与跨机路径体检
	{
		std::filesystem::path cfg_path = project_root / "export_presets.cfg";
		std::string cfg_text;
		if (!doctor_detail::read_file_text(cfg_path, cfg_text)) {
			checks.push_back({ "export_presets", "WARN", "未找到 export_presets.cfg", "" });
		} else {
			struct PresetInfo {
				std::string name;
				std::string platform;
				std::string encrypt_pck = "false";
				std::string encrypt_directory = "false";
				std::string script_export_mode = "2";
				std::string shield_enable = "false";
				std::string custom_template_release;
				std::string custom_template_debug;
				std::string use_gradle = "false";
				std::string android_source_template;
			};
			std::vector<PresetInfo> presets;
			std::istringstream iss(cfg_text);
			std::string line;
			int cur_idx = -1;
			bool in_options = false;
			while (std::getline(iss, line)) {
				std::string trimmed = ShieldPolicyConfig::trim_ws(line);
				if (trimmed.empty() || trimmed[0] == ';') continue;
				if (trimmed.front() == '[' && trimmed.back() == ']') {
					std::string sec = trimmed.substr(1u, trimmed.size() - 2u);
					if (sec.rfind("preset.", 0u) == 0u) {
						std::string rest = sec.substr(7u);
						size_t dot = rest.find('.');
						if (dot == std::string::npos) {
							presets.emplace_back();
							cur_idx = int(presets.size()) - 1;
							in_options = false;
						} else if (rest.substr(dot) == ".options" && cur_idx >= 0) {
							in_options = true;
						}
					} else {
						cur_idx = -1;
						in_options = false;
					}
					continue;
				}
				if (cur_idx < 0) continue;
				size_t eq = trimmed.find('=');
				if (eq == std::string::npos) continue;
				std::string k = ShieldPolicyConfig::trim_ws(trimmed.substr(0u, eq));
				std::string v = doctor_detail::strip_quotes(trimmed.substr(eq + 1u));
				PresetInfo &p = presets[size_t(cur_idx)];
				if (!in_options) {
					if (k == "name") p.name = v;
					else if (k == "platform") p.platform = v;
					else if (k == "encrypt_pck") p.encrypt_pck = v;
					else if (k == "encrypt_directory") p.encrypt_directory = v;
					else if (k == "script_export_mode") p.script_export_mode = v;
				} else {
					if (k == "shield/enable") p.shield_enable = v;
					else if (k == "custom_template/release") p.custom_template_release = v;
					else if (k == "custom_template/debug") p.custom_template_debug = v;
					else if (k == "gradle_build/use_gradle_build") p.use_gradle = v;
					else if (k == "gradle_build/android_source_template") p.android_source_template = v;
				}
			}

			std::vector<std::string> fail_msgs;
			std::vector<std::string> warn_msgs;
			for (const PresetInfo &p : presets) {
				if (p.shield_enable != "true") continue;
				std::string ptag = doctor_detail::map_preset_platform_tag(p.platform);
				if (!platform_arg.empty() && ptag != platform_arg) continue;
				if (p.encrypt_pck == "true" || p.encrypt_directory == "true") {
					fail_msgs.push_back(p.name + " 同时开启官方加密，须设为 false");
				}
				if (p.custom_template_release.empty()) {
					fail_msgs.push_back(p.name + " 缺失 custom_template/release");
				} else if (doctor_detail::is_machine_absolute_path(p.custom_template_release)) {
					fail_msgs.push_back(p.name + " 使用了本机绝对路径: " + p.custom_template_release);
				} else if (!platform_arg.empty() || strict_templates) {
					std::filesystem::path resolved = (project_root / p.custom_template_release).lexically_normal();
					if (!std::filesystem::exists(resolved)) {
						fail_msgs.push_back(p.name + " 指向的模板不存在: " + p.custom_template_release);
					}
				}
				if (doctor_detail::is_machine_absolute_path(p.custom_template_debug)) {
					fail_msgs.push_back(p.name + " debug 模板使用了本机绝对路径: " + p.custom_template_debug);
				}
				if (ptag == "android" && p.use_gradle == "true" && p.android_source_template.empty()) {
					fail_msgs.push_back(p.name + " 启用 Gradle 构建但缺失 android_source_template");
				}
				if (p.script_export_mode != "2") {
					warn_msgs.push_back(p.name + " script_export_mode 建议保持为 2");
				}
			}

			if (!fail_msgs.empty()) {
				std::string joined;
				for (size_t i = 0; i < fail_msgs.size(); ++i) {
					if (i > 0) joined += "; ";
					joined += fail_msgs[i];
				}
				checks.push_back({
					"export_presets",
					"FAIL",
					joined,
					"请检查 export_presets.cfg 中 custom_template/release 相对路径及 build/templates/" + godot_tag + " 产物"
				});
			} else if (!warn_msgs.empty()) {
				checks.push_back({ "export_presets", "WARN", warn_msgs.front(), "" });
			} else {
				checks.push_back({ "export_presets", "PASS", "导出预设安全开关与跨机相对路径检查通过", "" });
			}
		}
	}

	// 5. 通用自动保留规则就绪检查
	{
		std::unordered_set<std::string> autoload_keeps;
		const size_t autoload_count = ScanPass::collect_project_autoload_keeps(project_root, autoload_keeps);
		std::ostringstream msg;
		msg << "通用自动保留规则就绪: autoload=" << autoload_count
			<< ", policy_keeps=" << (has_policy ? policy.keep_symbols.size() : 0u)
			<< ", auto_detect=Resource+get_property_list+scene_refs+strings";
		checks.push_back({ "whitelist_audit", "PASS", msg.str(), "" });
	}

	size_t fail_count = 0u;
	size_t warn_count = 0u;
	for (const DoctorCheckResult &c : checks) {
		if (c.level == "FAIL") ++fail_count;
		else if (c.level == "WARN") ++warn_count;
	}

	if (json_output) {
		std::cout << "{"
				  << "\"ok\":" << (fail_count == 0u ? "true" : "false") << ","
				  << "\"godot_tag\":\"" << doctor_detail::json_escape(godot_tag) << "\","
				  << "\"fail_count\":" << fail_count << ","
				  << "\"warn_count\":" << warn_count << ","
				  << "\"fingerprint\":{";
		if (has_fp) {
			std::cout << "\"build_id\":\"" << doctor_detail::json_escape(fp.build_id) << "\","
					  << "\"pubkey_sha256\":\"" << doctor_detail::json_escape(fp.pubkey_sha256) << "\","
					  << "\"policy_sha256\":\"" << doctor_detail::json_escape(fp.policy_sha256) << "\","
					  << "\"patches_sha256\":\"" << doctor_detail::json_escape(fp.patches_sha256) << "\","
					  << "\"module_sha256\":\"" << doctor_detail::json_escape(fp.module_sha256) << "\","
					  << "\"bridge_class\":\"" << doctor_detail::json_escape(fp.bridge_class) << "\"";
		}
		std::cout << "},\"checks\":[";
		for (size_t i = 0; i < checks.size(); ++i) {
			if (i > 0u) std::cout << ",";
			std::cout << "{"
					  << "\"id\":\"" << doctor_detail::json_escape(checks[i].id) << "\","
					  << "\"level\":\"" << doctor_detail::json_escape(checks[i].level) << "\","
					  << "\"message\":\"" << doctor_detail::json_escape(checks[i].message) << "\","
					  << "\"fix_cmd\":\"" << doctor_detail::json_escape(checks[i].fix_cmd) << "\""
					  << "}";
		}
		std::cout << "]}\n";
	} else {
		std::cout << "Shield Doctor godot_tag=" << godot_tag << " fail=" << fail_count << " warn=" << warn_count << "\n";
		for (const DoctorCheckResult &c : checks) {
			std::cout << "[" << c.level << "] " << c.id << ": " << c.message << "\n";
			if (!c.fix_cmd.empty()) {
				std::cout << "  -> fix: " << c.fix_cmd << "\n";
			}
		}
	}

	return fail_count == 0u ? 0 : 2;
}

} // namespace shield::cli
