#pragma once

#include "../config/policy_config.h"
#include "../frontend/gdscript_lexer.h"
#include "../frontend/godot_api_exempt.h"
#include <cctype>
#include <filesystem>
#include <fstream>
#include <sstream>
#include <string>
#include <string_view>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace shield::cli {

struct SymbolDeclInfo {
	std::string original_name;
	std::string virtual_path;
	uint32_t line = 1;
};

struct ScriptHeaderMeta {
	std::string class_name;
	std::string base_class;
	bool uses_property_reflection = false;
};

/// 跨文件用户自定义符号扫描与通用 Godot 引擎反射豁免分析趟
class ScanPass {
	static size_t next_non_trivia(const std::vector<GdToken> &p_tokens, size_t p_idx) {
		while (p_idx < p_tokens.size() &&
				(p_tokens[p_idx].kind == GdTokenKind::WHITESPACE ||
						p_tokens[p_idx].kind == GdTokenKind::COMMENT)) {
			++p_idx;
		}
		return p_idx;
	}

	static size_t next_non_blank(const std::vector<GdToken> &p_tokens, size_t p_idx) {
		while (p_idx < p_tokens.size() &&
				(p_tokens[p_idx].kind == GdTokenKind::WHITESPACE ||
						p_tokens[p_idx].kind == GdTokenKind::NEWLINE ||
						p_tokens[p_idx].kind == GdTokenKind::COMMENT)) {
			++p_idx;
		}
		return p_idx;
	}

	static bool is_ascii_identifier(std::string_view p_text) {
		if (p_text.empty() || p_text.size() > 80) {
			return false;
		}
		unsigned char c0 = static_cast<unsigned char>(p_text[0]);
		if (!(std::isalpha(c0) || c0 == '_')) {
			return false;
		}
		for (size_t i = 1; i < p_text.size(); ++i) {
			unsigned char c = static_cast<unsigned char>(p_text[i]);
			if (!(std::isalnum(c) || c == '_')) {
				return false;
			}
		}
		return true;
	}

	static void collect_colon_tail_identifiers(
			std::string_view p_path_text,
			std::unordered_set<std::string> &r_out) {
		size_t colon = p_path_text.find(':');
		if (colon == std::string_view::npos) {
			return;
		}
		size_t pos = colon + 1;
		while (pos < p_path_text.size()) {
			size_t next_colon = p_path_text.find(':', pos);
			std::string_view seg = (next_colon == std::string_view::npos)
					? p_path_text.substr(pos)
					: p_path_text.substr(pos, next_colon - pos);
			if (is_ascii_identifier(seg)) {
				r_out.emplace(seg);
			}
			if (next_colon == std::string_view::npos) {
				break;
			}
			pos = next_colon + 1;
		}
	}

	static void collect_string_reflection_keeps(
			std::string_view p_raw_lit,
			std::unordered_set<std::string> &r_explicit_keeps) {
		if (p_raw_lit.size() < 2) {
			return;
		}
		if (p_raw_lit[0] == '&' || p_raw_lit[0] == '^' || p_raw_lit[0] == 'r') {
			p_raw_lit.remove_prefix(1);
		}
		if (p_raw_lit.size() < 2) {
			return;
		}
		char q = p_raw_lit[0];
		if ((q != '"' && q != '\'') || p_raw_lit.back() != q) {
			return;
		}
		if (p_raw_lit.size() >= 6 && p_raw_lit[1] == q && p_raw_lit[2] == q) {
			return;
		}
		std::string_view inner = p_raw_lit.substr(1, p_raw_lit.size() - 2);
		if (is_ascii_identifier(inner)) {
			r_explicit_keeps.emplace(inner);
			return;
		}
		collect_colon_tail_identifiers(inner, r_explicit_keeps);
	}

	static void collect_quoted_attr_values(
			std::string_view p_line,
			std::string_view p_attr_prefix,
			std::unordered_set<std::string> &r_out) {
		size_t pos = 0;
		while (pos < p_line.size()) {
			size_t hit = p_line.find(p_attr_prefix, pos);
			if (hit == std::string_view::npos) {
				break;
			}
			size_t q_start = hit + p_attr_prefix.size();
			if (q_start < p_line.size() && p_line[q_start] == '&') {
				++q_start;
			}
			if (q_start >= p_line.size() || p_line[q_start] != '"') {
				pos = hit + p_attr_prefix.size();
				continue;
			}
			size_t q_end = p_line.find('"', q_start + 1);
			if (q_end == std::string_view::npos) {
				break;
			}
			std::string_view val = p_line.substr(q_start + 1, q_end - q_start - 1);
			if (is_ascii_identifier(val)) {
				r_out.emplace(val);
			}
			pos = q_end + 1;
		}
	}

	static int measure_indent(std::string_view p_ws) {
		int cols = 0;
		for (char c : p_ws) {
			cols += (c == '\t') ? 4 : 1;
		}
		return cols;
	}

public:
	/// 读取 Godot 工程 project.godot 的 [autoload] 段并自动保留全部单例名称
	static size_t collect_project_autoload_keeps(
			const std::filesystem::path &p_project_root,
			std::unordered_set<std::string> &r_explicit_keeps) {
		if (p_project_root.empty()) {
			return 0u;
		}
		std::ifstream ifs(p_project_root / "project.godot");
		if (!ifs.is_open()) {
			return 0u;
		}
		size_t added = 0u;
		std::string line;
		bool in_autoload = false;
		while (std::getline(ifs, line)) {
			std::string trimmed = ShieldPolicyConfig::trim_ws(line);
			if (trimmed.empty() || trimmed[0] == ';') {
				continue;
			}
			if (trimmed.front() == '[' && trimmed.back() == ']') {
				in_autoload = (trimmed == "[autoload]");
				continue;
			}
			if (!in_autoload) {
				continue;
			}
			size_t eq = trimmed.find('=');
			if (eq == std::string::npos) {
				continue;
			}
			std::string name = ShieldPolicyConfig::trim_ws(trimmed.substr(0, eq));
			if (is_ascii_identifier(name) && r_explicit_keeps.insert(name).second) {
				++added;
			}
		}
		return added;
	}

	/// 扫描 .tscn 与 .tres 文本资源中的信号连接、动画方法轨道与属性同步路径并自动保留目标符号
	static void collect_text_resource_reflection_keeps(
			std::string_view p_text,
			std::unordered_set<std::string> &r_explicit_keeps) {
		std::istringstream iss{ std::string(p_text) };
		std::string line;
		while (std::getline(iss, line)) {
			std::string trimmed = ShieldPolicyConfig::trim_ws(line);
			if (trimmed.empty() || trimmed[0] == ';') {
				continue;
			}
			if (trimmed.rfind("[connection ", 0) == 0) {
				collect_quoted_attr_values(trimmed, "signal=", r_explicit_keeps);
				collect_quoted_attr_values(trimmed, "method=", r_explicit_keeps);
				continue;
			}
			if (trimmed.find("method =") != std::string::npos) {
				collect_quoted_attr_values(trimmed, "method = ", r_explicit_keeps);
			}
			if (trimmed.find("NodePath(\"") != std::string::npos) {
				size_t pos = 0;
				while (pos < trimmed.size()) {
					size_t hit = trimmed.find("NodePath(\"", pos);
					if (hit == std::string::npos) {
						break;
					}
					size_t s = hit + 10;
					size_t e = trimmed.find('"', s);
					if (e == std::string::npos) {
						break;
					}
					collect_colon_tail_identifiers(std::string_view(trimmed).substr(s, e - s), r_explicit_keeps);
					pos = e + 1;
				}
			}
		}
	}

	/// 从脚本词法流中提取顶层 class_name 与 extends 基类名
	static ScriptHeaderMeta extract_script_header_meta(const std::vector<GdToken> &p_tokens) {
		ScriptHeaderMeta meta;
		int brace_depth = 0;
		int paren_depth = 0;
		bool at_line_start = true;
		int line_indent = 0;

		for (size_t i = 0; i < p_tokens.size(); ++i) {
			const GdToken &tok = p_tokens[i];
			if (tok.kind == GdTokenKind::NEWLINE) {
				at_line_start = true;
				line_indent = 0;
				continue;
			}
			if (tok.kind == GdTokenKind::WHITESPACE) {
				if (at_line_start) {
					line_indent += measure_indent(tok.text);
				}
				continue;
			}
			if (tok.kind == GdTokenKind::COMMENT ||
					tok.kind == GdTokenKind::DIRECTIVE_KEEP ||
					tok.kind == GdTokenKind::DIRECTIVE_VM) {
				continue;
			}
			at_line_start = false;

			if (tok.kind == GdTokenKind::SYMBOL) {
				if (tok.text == "{") ++brace_depth;
				else if (tok.text == "}" && brace_depth > 0) --brace_depth;
				else if (tok.text == "(" || tok.text == "[") ++paren_depth;
				else if ((tok.text == ")" || tok.text == "]") && paren_depth > 0) --paren_depth;
				continue;
			}
			if (tok.kind == GdTokenKind::IDENT && tok.text == "get_property_list") {
				meta.uses_property_reflection = true;
			}
			if (line_indent != 0 || brace_depth != 0 || paren_depth != 0 || tok.kind != GdTokenKind::IDENT) {
				continue;
			}
			if (tok.text == "class_name" && meta.class_name.empty()) {
				size_t idx = next_non_trivia(p_tokens, i + 1);
				if (idx < p_tokens.size() && p_tokens[idx].kind == GdTokenKind::IDENT) {
					meta.class_name = p_tokens[idx].text;
				}
			} else if (tok.text == "extends" && meta.base_class.empty()) {
				size_t idx = next_non_trivia(p_tokens, i + 1);
				if (idx < p_tokens.size() && p_tokens[idx].kind == GdTokenKind::IDENT) {
					meta.base_class = p_tokens[idx].text;
				}
			}
		}
		return meta;
	}

	/// 基于 Godot 原生 Resource 与调用 get_property_list 的反射基类传递继承链自动判定是否保留公开 var 属性名
	static bool should_preserve_class_vars(
			const ScriptHeaderMeta &p_meta,
			const std::unordered_map<std::string, std::string> &p_class_to_base,
			const std::unordered_set<std::string> &p_reflective_bases) {
		if (p_meta.uses_property_reflection) {
			return true;
		}
		if (!p_meta.class_name.empty() && p_reflective_bases.count(p_meta.class_name) > 0u) {
			return true;
		}
		std::string cur = p_meta.base_class;
		std::unordered_set<std::string> visited;
		while (!cur.empty() && visited.insert(cur).second) {
			if (p_reflective_bases.count(cur) > 0u) {
				return true;
			}
			auto it = p_class_to_base.find(cur);
			if (it == p_class_to_base.end()) {
				break;
			}
			cur = it->second;
		}
		return false;
	}

	/// 扫描单个脚本词法流提取可安全投毒的类级声明并收集反射豁免符号
	static void collect_script_declarations(
			const std::string &p_vpath,
			const std::vector<GdToken> &p_tokens,
			const ShieldPolicyConfig &p_policy,
			bool p_is_exempt_script,
			std::unordered_map<std::string, SymbolDeclInfo> &r_decls,
			std::unordered_set<std::string> &r_explicit_keeps,
			bool p_preserve_class_vars = false) {
		bool keep_next_decl = false;
		bool rpc_or_export_next = false;
		bool at_line_start = true;
		int line_indent = 0;
		int active_func_indent = -1;
		int brace_depth = 0;
		int paren_depth = 0;

		for (size_t i = 0; i < p_tokens.size(); ++i) {
			const GdToken &tok = p_tokens[i];
			if (tok.kind == GdTokenKind::NEWLINE) {
				at_line_start = true;
				line_indent = 0;
				continue;
			}
			if (tok.kind == GdTokenKind::WHITESPACE) {
				if (at_line_start) {
					line_indent += measure_indent(tok.text);
				}
				continue;
			}
			if (tok.kind == GdTokenKind::DIRECTIVE_KEEP) {
				keep_next_decl = true;
				continue;
			}
			if (tok.kind == GdTokenKind::COMMENT || tok.kind == GdTokenKind::DIRECTIVE_VM) {
				continue;
			}

			if (at_line_start && paren_depth == 0 && brace_depth == 0) {
				if (active_func_indent >= 0 && line_indent <= active_func_indent) {
					active_func_indent = -1;
				}
			}
			at_line_start = false;

			if (tok.kind == GdTokenKind::SYMBOL) {
				if (tok.text == "{") {
					++brace_depth;
				} else if (tok.text == "}" && brace_depth > 0) {
					--brace_depth;
				} else if (tok.text == "(" || tok.text == "[") {
					++paren_depth;
				} else if ((tok.text == ")" || tok.text == "]") && paren_depth > 0) {
					--paren_depth;
				}
				continue;
			}

			if (tok.kind == GdTokenKind::STRING) {
				collect_string_reflection_keeps(tok.text, r_explicit_keeps);
				continue;
			}

			if (tok.kind == GdTokenKind::ANNOTATION) {
				if (tok.text == "@rpc" || tok.text.rfind("@export", 0) == 0) {
					rpc_or_export_next = true;
				}
				continue;
			}

			if (tok.kind != GdTokenKind::IDENT) {
				continue;
			}

			if (brace_depth > 0) {
				size_t eq_idx = next_non_blank(p_tokens, i + 1);
				if (eq_idx < p_tokens.size() && p_tokens[eq_idx].kind == GdTokenKind::SYMBOL && p_tokens[eq_idx].text == "=") {
					r_explicit_keeps.insert(tok.text);
				}
			}

			if (tok.text == "class_name" || tok.text == "class" || tok.text == "enum") {
				size_t name_idx = next_non_trivia(p_tokens, i + 1);
				if (name_idx < p_tokens.size() && p_tokens[name_idx].kind == GdTokenKind::IDENT) {
					r_explicit_keeps.insert(p_tokens[name_idx].text);
				}
				continue;
			}

			if (tok.text == "func" || tok.text == "signal" || tok.text == "var" || tok.text == "const") {
				const bool is_func = (tok.text == "func");
				const bool is_var = (tok.text == "var");
				const bool in_class_scope = (active_func_indent < 0 && paren_depth == 0 && brace_depth == 0);
				if (is_func && in_class_scope) {
					active_func_indent = line_indent;
				}

				size_t name_idx = next_non_trivia(p_tokens, i + 1);
				if (name_idx < p_tokens.size() && p_tokens[name_idx].kind == GdTokenKind::IDENT) {
					const std::string &sym = p_tokens[name_idx].text;
					const bool is_public_member = !sym.empty() && sym[0] != '_';
					const bool auto_keep_var = p_preserve_class_vars && is_var && in_class_scope && is_public_member;
					if (p_is_exempt_script ||
							keep_next_decl ||
							rpc_or_export_next ||
							auto_keep_var ||
							is_godot_engine_api_symbol(sym) ||
							p_policy.keep_symbols.count(sym) > 0) {
						r_explicit_keeps.insert(sym);
					} else if ((is_func || in_class_scope) && sym.size() >= 3 && r_decls.find(sym) == r_decls.end()) {
						r_decls[sym] = SymbolDeclInfo{ sym, p_vpath, p_tokens[name_idx].line };
					}
				}
				keep_next_decl = false;
				rpc_or_export_next = false;
			}
		}

		for (const std::string &gw_m : p_policy.routed_methods) {
			r_explicit_keeps.insert(gw_m);
		}
		for (const std::string &kept : r_explicit_keeps) {
			r_decls.erase(kept);
		}
	}
};

} // namespace shield::cli
