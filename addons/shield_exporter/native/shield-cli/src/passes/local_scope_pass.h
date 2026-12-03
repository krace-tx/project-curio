#pragma once

#include "../../../godot-module/shield/crypto/chacha20_poly1305.h"
#include "../../../godot-module/shield/crypto/sha2.h"
#include "../config/key_store.h"
#include "../frontend/gdscript_lexer.h"
#include "../frontend/godot_api_exempt.h"
#include <iomanip>
#include <sstream>
#include <string>
#include <string_view>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace shield::cli {

/// 函数局部作用域形参与局部变量异域语义投毒趟，严格隔离在单函数内部，零跨文件风险
class LocalScopePass {
	static int measure_indent(std::string_view p_ws) {
		int cols = 0;
		for (char c : p_ws) {
			cols += (c == '\t') ? 4 : 1;
		}
		return cols;
	}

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

	static size_t prev_non_trivia(const std::vector<GdToken> &p_tokens, size_t p_idx) {
		size_t cur = p_idx;
		while (cur > 0) {
			--cur;
			if (p_tokens[cur].kind != GdTokenKind::WHITESPACE &&
					p_tokens[cur].kind != GdTokenKind::COMMENT) {
				return cur;
			}
		}
		return p_tokens.size();
	}

	static bool is_reserved_or_builtin(const std::string &p_name) {
		static const std::unordered_set<std::string> RESERVED = {
			"_", "self", "super", "true", "false", "null", "PI", "TAU", "INF", "NAN",
			"if", "elif", "else", "for", "while", "match", "break", "continue", "pass",
			"return", "class", "class_name", "extends", "is", "in", "as", "and", "or",
			"not", "func", "signal", "var", "const", "enum", "static", "await", "yield",
			"breakpoint", "preload", "assert", "void", "bool", "int", "float", "String",
			"Vector2", "Vector2i", "Vector3", "Vector3i", "Vector4", "Vector4i", "Color",
			"Rect2", "Rect2i", "Transform2D", "Transform3D", "Basis", "Quaternion", "AABB",
			"Plane", "Projection", "NodePath", "StringName", "RID", "Object", "Callable",
			"Signal", "Dictionary", "Array", "PackedByteArray", "PackedInt32Array",
			"PackedInt64Array", "PackedFloat32Array", "PackedFloat64Array", "PackedStringArray",
			"PackedVector2Array", "PackedVector3Array", "PackedColorArray", "Variant",
			"Error", "Node", "Resource", "RefCounted"
		};
		return RESERVED.count(p_name) > 0u || is_godot_engine_api_symbol(p_name);
	}

	static std::string mint_local_name(
			const ShieldKeyBundle &p_bundle,
			const std::string &p_vpath,
			const std::string &p_func_name,
			const std::string &p_orig,
			const std::vector<std::string> &p_vocab,
			std::unordered_set<std::string> &r_used) {
		const bool keep_underscore = !p_orig.empty() && p_orig[0] == '_';
		const std::string seed_key = p_vpath + ":" + p_func_name + ":" + p_orig;
		uint8_t mac[32];
		crypto::hmac_sha256(
				p_bundle.build_seed,
				32,
				reinterpret_cast<const uint8_t *>(seed_key.data()),
				seed_key.size(),
				mac);
		const uint32_t idx = crypto::load_le32(mac) % uint32_t(p_vocab.size());
		const uint16_t tag = uint16_t(mac[4]) | (uint16_t(mac[5]) << 8);

		for (uint32_t attempt = 0; attempt < 512; ++attempt) {
			std::ostringstream oss;
			if (keep_underscore) {
				oss << "_";
			}
			oss << p_vocab[(idx + attempt) % p_vocab.size()]
				<< "_" << std::hex << std::setw(4) << std::setfill('0') << uint16_t(tag + attempt);
			std::string cand = oss.str();
			if (r_used.insert(cand).second) {
				return cand;
			}
		}
		return p_orig;
	}

	static bool is_safe_local_candidate(
			const std::string &p_name,
			const std::unordered_set<std::string> &p_script_forbidden) {
		if (p_name.empty() || p_name == "_") {
			return false;
		}
		if (is_reserved_or_builtin(p_name)) {
			return false;
		}
		if (p_script_forbidden.count(p_name) > 0u) {
			return false;
		}
		return true;
	}

public:
	/// 对单个脚本中全部函数的形参与局部变量执行作用域隔离的异域投毒重命名
	static uint32_t obfuscate_script_locals(
			const ShieldKeyBundle &p_bundle,
			const std::string &p_vpath,
			std::vector<GdToken> &r_tokens,
			const std::vector<std::string> &p_vocab,
			const std::unordered_set<std::string> &p_global_forbidden) {
		if (p_vocab.empty() || r_tokens.empty()) {
			return 0u;
		}

		// 预先收集脚本中所有类级声明名、类名、枚举名与常量名，避免局部重命名覆盖类成员访问
		std::unordered_set<std::string> script_forbidden = p_global_forbidden;
		std::unordered_set<std::string> all_existing_idents;
		{
			bool at_start = true;
			int indent = 0;
			for (size_t i = 0; i < r_tokens.size(); ++i) {
				const GdToken &t = r_tokens[i];
				if (t.kind == GdTokenKind::NEWLINE) {
					at_start = true;
					indent = 0;
					continue;
				}
				if (t.kind == GdTokenKind::WHITESPACE) {
					if (at_start) indent += measure_indent(t.text);
					continue;
				}
				at_start = false;
				if (t.kind == GdTokenKind::IDENT) {
					all_existing_idents.insert(t.text);
					if (indent == 0 && (t.text == "class_name" || t.text == "class" || t.text == "enum" ||
											   t.text == "var" || t.text == "const" || t.text == "signal" || t.text == "func")) {
						size_t nxt = next_non_trivia(r_tokens, i + 1);
						if (nxt < r_tokens.size() && r_tokens[nxt].kind == GdTokenKind::IDENT) {
							script_forbidden.insert(r_tokens[nxt].text);
						}
					}
				}
			}
		}

		struct FuncSpan {
			std::string name;
			size_t header_lparen = 0;
			size_t header_rparen = 0;
			size_t body_start = 0;
			size_t body_end = 0;
			int func_indent = 0;
		};
		std::vector<FuncSpan> funcs;

		// 阶段 1：扫描顶层函数跨度（跳过嵌套 class 与 @abstract 声明）
		bool at_line_start = true;
		int line_indent = 0;
		bool in_nested_class = false;
		int nested_class_indent = 0;
		for (size_t i = 0; i < r_tokens.size(); ++i) {
			const GdToken &tok = r_tokens[i];
			if (tok.kind == GdTokenKind::NEWLINE) {
				at_line_start = true;
				line_indent = 0;
				continue;
			}
			if (tok.kind == GdTokenKind::WHITESPACE) {
				if (at_line_start) line_indent += measure_indent(tok.text);
				continue;
			}
			if (tok.kind == GdTokenKind::COMMENT || tok.kind == GdTokenKind::DIRECTIVE_KEEP || tok.kind == GdTokenKind::DIRECTIVE_VM) {
				continue;
			}
			const bool was_line_start = at_line_start;
			at_line_start = false;

			if (in_nested_class && was_line_start && line_indent <= nested_class_indent) {
				in_nested_class = false;
			}
			if (was_line_start && tok.kind == GdTokenKind::IDENT && tok.text == "class") {
				in_nested_class = true;
				nested_class_indent = line_indent;
				continue;
			}
			if (in_nested_class || line_indent != 0) {
				continue;
			}
			if (tok.kind != GdTokenKind::IDENT || tok.text != "func") {
				continue;
			}

			size_t name_idx = next_non_trivia(r_tokens, i + 1);
			if (name_idx >= r_tokens.size() || r_tokens[name_idx].kind != GdTokenKind::IDENT) {
				continue;
			}
			size_t lparen = next_non_trivia(r_tokens, name_idx + 1);
			if (lparen >= r_tokens.size() || r_tokens[lparen].kind != GdTokenKind::SYMBOL || r_tokens[lparen].text != "(") {
				continue;
			}
			// 匹配参数列表右括号
			int depth = 0;
			size_t rparen = lparen;
			for (; rparen < r_tokens.size(); ++rparen) {
				if (r_tokens[rparen].kind == GdTokenKind::SYMBOL) {
					if (r_tokens[rparen].text == "(") ++depth;
					else if (r_tokens[rparen].text == ")") {
						--depth;
						if (depth == 0) break;
					}
				}
			}
			if (rparen >= r_tokens.size()) {
				continue;
			}
			// 寻找函数头结尾冒号，跳过 @abstract 无函数体声明
			size_t colon = rparen + 1;
			bool found_colon = false;
			while (colon < r_tokens.size() && r_tokens[colon].kind != GdTokenKind::NEWLINE) {
				if (r_tokens[colon].kind == GdTokenKind::SYMBOL && r_tokens[colon].text == ":") {
					found_colon = true;
					break;
				}
				++colon;
			}
			if (!found_colon) {
				continue;
			}
			// 寻找函数体结束位置
			size_t end = colon + 1;
			bool b_start = false;
			int b_indent = 0;
			int b_paren = 0;
			int b_brace = 0;
			for (; end < r_tokens.size(); ++end) {
				const GdToken &bt = r_tokens[end];
				if (bt.kind == GdTokenKind::NEWLINE) {
					b_start = true;
					b_indent = 0;
					continue;
				}
				if (bt.kind == GdTokenKind::WHITESPACE) {
					if (b_start) b_indent += measure_indent(bt.text);
					continue;
				}
				if (bt.kind == GdTokenKind::COMMENT || bt.kind == GdTokenKind::DIRECTIVE_KEEP || bt.kind == GdTokenKind::DIRECTIVE_VM) {
					continue;
				}
				if (b_start && b_paren == 0 && b_brace == 0 && b_indent <= 0) {
					break;
				}
				b_start = false;
				if (bt.kind == GdTokenKind::SYMBOL) {
					if (bt.text == "(" || bt.text == "[") ++b_paren;
					else if ((bt.text == ")" || bt.text == "]") && b_paren > 0) --b_paren;
					else if (bt.text == "{") ++b_brace;
					else if (bt.text == "}" && b_brace > 0) --b_brace;
				}
			}
			funcs.push_back(FuncSpan{ r_tokens[name_idx].text, lparen, rparen, colon + 1, end, 0 });
			i = end > 0 ? end - 1 : i;
		}

		uint32_t total_renamed = 0u;
		std::unordered_set<std::string> used_names = all_existing_idents;

		// 阶段 2：逐函数收集形参与局部变量，仅在该函数跨度内安全替换
		for (const FuncSpan &fn : funcs) {
			std::vector<std::string> locals_ordered;
			std::unordered_set<std::string> locals_seen;
			auto add_local = [&](const std::string &p_name) {
				if (is_safe_local_candidate(p_name, script_forbidden) && locals_seen.insert(p_name).second) {
					locals_ordered.push_back(p_name);
				}
			};

			// 提取函数形参（位于第一层括号内、紧跟 '(' 或 ',' 的标识符）
			int pdepth = 0;
			bool expect_param_ident = false;
			for (size_t k = fn.header_lparen; k <= fn.header_rparen; ++k) {
				const GdToken &tk = r_tokens[k];
				if (tk.kind == GdTokenKind::WHITESPACE || tk.kind == GdTokenKind::NEWLINE || tk.kind == GdTokenKind::COMMENT) {
					continue;
				}
				if (tk.kind == GdTokenKind::SYMBOL) {
					if (tk.text == "(" || tk.text == "[" || tk.text == "{") {
						++pdepth;
						if (k == fn.header_lparen) expect_param_ident = true;
					} else if (tk.text == ")" || tk.text == "]" || tk.text == "}") {
						--pdepth;
						expect_param_ident = false;
					} else if (tk.text == "," && pdepth == 1) {
						expect_param_ident = true;
					} else if (pdepth == 1 && (tk.text == ":" || tk.text == "=" || tk.text == ":=")) {
						expect_param_ident = false;
					}
					continue;
				}
				if (expect_param_ident && pdepth == 1 && tk.kind == GdTokenKind::IDENT) {
					add_local(tk.text);
					expect_param_ident = false;
				}
			}

			// 提取函数体内的局部 var 与 for 循环变量（避开嵌套 lambda 参数与 #@keep 声明）
			bool keep_next = false;
			int b_paren = 0;
			int b_brace = 0;
			for (size_t k = fn.body_start; k < fn.body_end; ++k) {
				const GdToken &tk = r_tokens[k];
				if (tk.kind == GdTokenKind::DIRECTIVE_KEEP) {
					keep_next = true;
					continue;
				}
				if (tk.kind == GdTokenKind::SYMBOL) {
					if (tk.text == "(" || tk.text == "[") ++b_paren;
					else if ((tk.text == ")" || tk.text == "]") && b_paren > 0) --b_paren;
					else if (tk.text == "{") ++b_brace;
					else if (tk.text == "}" && b_brace > 0) --b_brace;
					continue;
				}
				if (b_paren == 0 && b_brace == 0 && tk.kind == GdTokenKind::IDENT) {
					if (tk.text == "var" || tk.text == "for") {
						size_t nxt = next_non_trivia(r_tokens, k + 1);
						if (nxt < fn.body_end && r_tokens[nxt].kind == GdTokenKind::IDENT) {
							if (!keep_next) {
								add_local(r_tokens[nxt].text);
							}
						}
						keep_next = false;
					}
				}
			}

			if (locals_ordered.empty()) {
				continue;
			}

			std::unordered_map<std::string, std::string> local_map;
			for (const std::string &orig : locals_ordered) {
				local_map[orig] = mint_local_name(p_bundle, p_vpath, fn.name, orig, p_vocab, used_names);
				++total_renamed;
			}

			// 在函数头参数列表与函数体内精确替换局部变量引用
			int r_brace = 0;
			for (size_t k = fn.header_lparen; k < fn.body_end; ++k) {
				GdToken &tk = r_tokens[k];
				if (tk.kind == GdTokenKind::SYMBOL) {
					if (tk.text == "{") ++r_brace;
					else if (tk.text == "}" && r_brace > 0) --r_brace;
					continue;
				}
				if (tk.kind != GdTokenKind::IDENT) {
					continue;
				}
				auto it = local_map.find(tk.text);
				if (it == local_map.end()) {
					continue;
				}
				size_t pv = prev_non_trivia(r_tokens, k);
				if (pv < r_tokens.size()) {
					const GdToken &pt = r_tokens[pv];
					if (pt.kind == GdTokenKind::SYMBOL) {
						if (pt.text == "." || pt.text == "$") {
							continue;
						}
						// 区分 %UniqueNode 节点速记与二元取模/格式化运算符 %
						if (pt.text == "%") {
							size_t ppv = prev_non_trivia(r_tokens, pv);
							bool is_binary_op = false;
							if (ppv < r_tokens.size()) {
								const GdToken &ppt = r_tokens[ppv];
								if (ppt.kind == GdTokenKind::STRING || ppt.kind == GdTokenKind::IDENT ||
										ppt.kind == GdTokenKind::NUMBER ||
										(ppt.kind == GdTokenKind::SYMBOL && (ppt.text == ")" || ppt.text == "]"))) {
									is_binary_op = true;
								}
							}
							if (!is_binary_op) {
								continue;
							}
						}
						// 区分 $Parent/Child 节点路径与二元除法运算符 /
						if (pt.text == "/") {
							size_t walk = pv;
							bool in_node_path = false;
							while (walk > 0) {
								size_t p1 = prev_non_trivia(r_tokens, walk);
								if (p1 >= r_tokens.size()) break;
								if (r_tokens[p1].kind == GdTokenKind::SYMBOL && (r_tokens[p1].text == "$" || r_tokens[p1].text == "%")) {
									in_node_path = true;
									break;
								}
								if (r_tokens[p1].kind == GdTokenKind::IDENT ||
										(r_tokens[p1].kind == GdTokenKind::SYMBOL && r_tokens[p1].text == "/")) {
									walk = p1;
									continue;
								}
								break;
							}
							if (in_node_path) {
								continue;
							}
						}
					}
					if (pt.kind == GdTokenKind::IDENT &&
							(pt.text == "class_name" || pt.text == "extends" || pt.text == "func" ||
									pt.text == "signal" || pt.text == "enum" || pt.text == "const" ||
									pt.text == "is" || pt.text == "as")) {
						continue;
					}
				}
				if (r_brace > 0) {
					size_t nx = next_non_blank(r_tokens, k + 1);
					if (nx < fn.body_end && r_tokens[nx].kind == GdTokenKind::SYMBOL && r_tokens[nx].text == "=") {
						continue;
					}
				}
				tk.text = it->second;
			}
		}

		return total_renamed;
	}
};

} // namespace shield::cli
