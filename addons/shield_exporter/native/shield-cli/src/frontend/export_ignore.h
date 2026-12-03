#pragma once

#include <fstream>
#include <string>
#include <string_view>
#include <unordered_set>
#include <vector>

namespace shield::cli {

/// 兼容项目根目录 .exportignore 语法的打包过滤匹配器
class ExportIgnoreFilter {
	struct Rule {
		std::string pattern;
		bool negated = false;
		bool dir_only = false;
	};

	std::vector<Rule> rules;

	static bool glob_match(std::string_view p_pat, std::string_view p_text) {
		size_t pi = 0, ti = 0;
		size_t star_p = std::string_view::npos, star_t = 0;

		while (ti < p_text.size()) {
			if (pi + 1 < p_pat.size() && p_pat[pi] == '*' && p_pat[pi + 1] == '*') {
				pi += 2;
				if (pi < p_pat.size() && p_pat[pi] == '/') ++pi;
				star_p = pi;
				star_t = ti;
				continue;
			}
			if (pi < p_pat.size() && (p_pat[pi] == '?' || p_pat[pi] == p_text[ti])) {
				++pi;
				++ti;
			} else if (pi < p_pat.size() && p_pat[pi] == '*') {
				star_p = ++pi;
				star_t = ti;
			} else if (star_p != std::string_view::npos) {
				pi = star_p;
				ti = ++star_t;
			} else {
				return false;
			}
		}
		while (pi < p_pat.size() && p_pat[pi] == '*') {
			++pi;
		}
		return pi == p_pat.size();
	}

	static bool section_matches(std::string_view p_expr, const std::unordered_set<std::string> &p_features) {
		if (p_expr == "all" || p_expr.empty()) {
			return true;
		}
		size_t start = 0;
		while (start < p_expr.size()) {
			size_t comma = p_expr.find(',', start);
			std::string_view token = p_expr.substr(start, comma == std::string_view::npos ? std::string_view::npos : comma - start);
			while (!token.empty() && token.front() == ' ') token.remove_prefix(1);
			while (!token.empty() && token.back() == ' ') token.remove_suffix(1);
			if (!token.empty()) {
				bool neg = token.front() == '!';
				if (neg) token.remove_prefix(1);
				bool has = p_features.count(std::string(token)) > 0;
				if (neg ? !has : has) {
					return true;
				}
			}
			if (comma == std::string_view::npos) break;
			start = comma + 1;
		}
		return false;
	}

public:
	/// 初始化内置工程工具目录过滤规则，防止构建产物与版本库混入加密归档
	ExportIgnoreFilter() {
		rules.push_back(Rule{ ".git/", false, true });
		rules.push_back(Rule{ ".agents/", false, true });
		rules.push_back(Rule{ ".idea/", false, true });
		rules.push_back(Rule{ ".vscode/", false, true });
		rules.push_back(Rule{ "build/", false, true });
		rules.push_back(Rule{ "export/", false, true });
		rules.push_back(Rule{ "exports/", false, true });
		rules.push_back(Rule{ "docs/", false, true });
		rules.push_back(Rule{ "addons/shield_exporter/", false, true });
		rules.push_back(Rule{ "addons/shield_exporter/runtime/", true, true });
	}

	/// 加载并解析 .exportignore 规则文件，支持条件段落与取反白名单
	bool load_file(const std::string &p_path, const std::unordered_set<std::string> &p_features = {}) {
		std::ifstream ifs(p_path);
		if (!ifs.is_open()) {
			return false;
		}
		bool section_active = true;
		std::string line;
		while (std::getline(ifs, line)) {
			while (!line.empty() && (line.back() == '\r' || line.back() == '\n' || line.back() == ' ' || line.back() == '\t')) {
				line.pop_back();
			}
			size_t b = 0;
			while (b < line.size() && (line[b] == ' ' || line[b] == '\t')) ++b;
			line = line.substr(b);
			if (line.empty() || line[0] == '#') {
				continue;
			}
			if (line.front() == '[' && line.back() == ']') {
				section_active = section_matches(std::string_view(line).substr(1, line.size() - 2), p_features);
				continue;
			}
			if (!section_active) {
				continue;
			}

			Rule r{};
			if (line[0] == '!') {
				r.negated = true;
				line.erase(0, 1);
			}
			if (line.rfind("res://", 0) == 0) {
				line.erase(0, 6);
			}
			while (!line.empty() && line.front() == '/') {
				line.erase(0, 1);
			}
			if (!line.empty() && line.back() == '/') {
				r.dir_only = true;
			}
			r.pattern = std::move(line);
			if (!r.pattern.empty()) {
				rules.push_back(std::move(r));
			}
		}
		return true;
	}

	/// 按自上而下最后命中优先原则判定相对路径是否应在导出时物理剥离
	bool should_ignore(std::string_view p_rel_path) const {
		std::string_view clean = p_rel_path;
		if (clean.rfind("res://", 0) == 0) {
			clean.remove_prefix(6);
		}
		while (!clean.empty() && clean.front() == '/') {
			clean.remove_prefix(1);
		}
		// 始终放行 .godot/imported 与四项引擎运行态必需索引缓存
		if (clean.rfind(".godot/imported/", 0) == 0 ||
				clean == ".godot/uid_cache.bin" ||
				clean == ".godot/global_script_class_cache.cfg" ||
				clean == ".godot/extension_list.cfg" ||
				clean == ".godot/scene_groups_cache.cfg") {
			return false;
		}
		if (clean.rfind(".godot/", 0) == 0) {
			return true;
		}

		bool ignored = false;
		for (const Rule &r : rules) {
			bool matched = false;
			if (r.dir_only) {
				if (clean.rfind(r.pattern, 0) == 0) {
					matched = true;
				}
			} else if (r.pattern.find('/') == std::string::npos) {
				size_t slash = clean.rfind('/');
				std::string_view base = (slash == std::string_view::npos) ? clean : clean.substr(slash + 1);
				matched = glob_match(r.pattern, base) || glob_match(r.pattern, clean);
			} else {
				matched = glob_match(r.pattern, clean);
			}
			if (matched) {
				ignored = !r.negated;
			}
		}
		return ignored;
	}
};

} // namespace shield::cli
