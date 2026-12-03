#pragma once

#include "../../../godot-module/shield/crypto/sha2.h"
#include <fstream>
#include <sstream>
#include <string>
#include <string_view>
#include <unordered_set>
#include <vector>

namespace shield::cli {

/// 通用 Godot 固定混淆策略与网关路由配置对象，零框架耦合
struct ShieldPolicyConfig {
	bool enable_semantic_poison = true;
	bool enable_local_scope_poison = true;
	bool enable_string_encryption = true;
	bool enable_int_mba = true;
	bool enable_layout_compact = true;
	bool enable_api_gateway = true;
	bool enable_vm_lowering = true;
	bool strip_comments = true;
	std::string lexicon_domain = "mixed";

	std::unordered_set<std::string> keep_symbols = {
		"ShieldBridge", "ShieldRuntime",
		"commit_state", "mount_verified_patch", "is_native_active", "verify_payload_sha256"
	};
	std::vector<std::string> keep_path_prefixes = { "res://addons/" };
	std::vector<std::string> routed_methods = {
		"get_node_or_null", "has_node", "set_meta", "get_meta", "has_meta", "emit_signal", "is_inside_tree", "queue_free"
	};

	static std::string trim_ws(const std::string &s) {
		size_t b = 0;
		while (b < s.size() && (s[b] == ' ' || s[b] == '\t' || s[b] == '\r' || s[b] == '\n')) ++b;
		size_t e = s.size();
		while (e > b && (s[e - 1] == ' ' || s[e - 1] == '\t' || s[e - 1] == '\r' || s[e - 1] == '\n')) --e;
		return s.substr(b, e - b);
	}

	static void extract_quoted_items(const std::string &p_text, std::vector<std::string> &r_out) {
		size_t pos = 0;
		while (pos < p_text.size()) {
			size_t q1 = p_text.find('"', pos);
			if (q1 == std::string::npos) break;
			size_t q2 = p_text.find('"', q1 + 1);
			if (q2 == std::string::npos) break;
			r_out.push_back(p_text.substr(q1 + 1, q2 - q1 - 1));
			pos = q2 + 1;
		}
	}

	void apply_array_field(const std::string &p_key, std::vector<std::string> &&p_items) {
		if (p_key == "keep_symbols") {
			keep_symbols.clear();
			keep_symbols.insert(p_items.begin(), p_items.end());
		} else if (p_key == "keep_path_prefixes") {
			keep_path_prefixes = std::move(p_items);
		} else if (p_key == "routed_methods") {
			routed_methods = std::move(p_items);
		}
	}

	/// 解析策略配置文件覆盖混淆开关、豁免白名单与网关方法列表
	bool load_from_toml(const std::string &p_path) {
		std::ifstream ifs(p_path);
		if (!ifs.is_open()) {
			return false;
		}
		std::string line;
		std::string active_array_key;
		std::string array_accum;

		while (std::getline(ifs, line)) {
			size_t hash_pos = line.find('#');
			if (hash_pos != std::string::npos) {
				line = line.substr(0, hash_pos);
			}
			line = trim_ws(line);
			if (line.empty() || line[0] == '[') {
				continue;
			}

			if (!active_array_key.empty()) {
				array_accum += " " + line;
				if (line.find(']') != std::string::npos) {
					std::vector<std::string> items;
					extract_quoted_items(array_accum, items);
					apply_array_field(active_array_key, std::move(items));
					active_array_key.clear();
					array_accum.clear();
				}
				continue;
			}

			size_t eq = line.find('=');
			if (eq == std::string::npos) {
				continue;
			}
			std::string key = trim_ws(line.substr(0, eq));
			std::string val = trim_ws(line.substr(eq + 1));

			if (!val.empty() && val.front() == '[') {
				if (val.find(']') != std::string::npos) {
					std::vector<std::string> items;
					extract_quoted_items(val, items);
					apply_array_field(key, std::move(items));
				} else {
					active_array_key = key;
					array_accum = val;
				}
				continue;
			}

			if (key == "enable_semantic_poison") enable_semantic_poison = (val == "true");
			else if (key == "enable_local_scope_poison") enable_local_scope_poison = (val == "true");
			else if (key == "enable_string_encryption") enable_string_encryption = (val == "true");
			else if (key == "enable_int_mba") enable_int_mba = (val == "true");
			else if (key == "enable_layout_compact") enable_layout_compact = (val == "true");
			else if (key == "enable_api_gateway") enable_api_gateway = (val == "true");
			else if (key == "enable_vm_lowering") enable_vm_lowering = (val == "true");
			else if (key == "strip_comments") strip_comments = (val == "true");
			else if (key == "lexicon_domain" && val.size() >= 2 && val.front() == '"') {
				lexicon_domain = val.substr(1, val.size() - 2);
			}
		}
		return true;
	}

	/// 仅对耦合 C++ 引擎模板的策略项计算规范化指纹
	std::string compute_template_policy_fingerprint() const {
		std::ostringstream oss;
		oss << "template_policy_v2\n";
		oss << "enable_api_gateway=" << (enable_api_gateway ? "1" : "0") << "\n";
		oss << "enable_vm_lowering=" << (enable_vm_lowering ? "1" : "0") << "\n";
		oss << "routed_methods_count=" << routed_methods.size() << "\n";
		for (const std::string &m : routed_methods) {
			oss << m << "\n";
		}
		const std::string payload = oss.str();
		uint8_t digest[32];
		crypto::sha256(reinterpret_cast<const uint8_t *>(payload.data()), payload.size(), digest);
		static constexpr char HEX[] = "0123456789abcdef";
		std::string hex;
		hex.reserve(64);
		for (size_t i = 0; i < 32u; ++i) {
			hex.push_back(HEX[digest[i] >> 4]);
			hex.push_back(HEX[digest[i] & 0x0Fu]);
		}
		return hex;
	}

	bool is_path_exempt(std::string_view p_vpath) const {
		for (const std::string &prefix : keep_path_prefixes) {
			if (!prefix.empty() && p_vpath.rfind(prefix, 0) == 0) {
				return true;
			}
		}
		return false;
	}
};

} // namespace shield::cli
