#pragma once

#include "../../../godot-module/shield/crypto/chacha20_poly1305.h"
#include "../../../godot-module/shield/crypto/sha2.h"
#include "../config/key_store.h"
#include "../frontend/gdscript_lexer.h"
#include <cctype>
#include <cstdint>
#include <iomanip>
#include <sstream>
#include <string>
#include <string_view>
#include <vector>

namespace shield::cli {

/// 语法上下文感知的字面量装甲趟：运行期字符串异或解码池与整数 MBA 等价展开
class LiteralArmorPass {
	static int measure_indent(std::string_view p_ws) {
		int cols = 0;
		for (char c : p_ws) {
			cols += (c == '\t') ? 4 : 1;
		}
		return cols;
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

	static size_t next_non_trivia(const std::vector<GdToken> &p_tokens, size_t p_idx) {
		while (p_idx < p_tokens.size() &&
				(p_tokens[p_idx].kind == GdTokenKind::WHITESPACE ||
						p_tokens[p_idx].kind == GdTokenKind::COMMENT)) {
			++p_idx;
		}
		return p_idx;
	}

	static bool is_ascii_identifier(std::string_view p_s) {
		if (p_s.empty()) return false;
		unsigned char c0 = static_cast<unsigned char>(p_s[0]);
		if (!(std::isalpha(c0) || c0 == '_')) return false;
		for (size_t i = 1; i < p_s.size(); ++i) {
			unsigned char c = static_cast<unsigned char>(p_s[i]);
			if (!(std::isalnum(c) || c == '_')) return false;
		}
		return true;
	}

	static bool decode_simple_gd_string(std::string_view p_raw, std::string &r_utf8) {
		if (p_raw.size() < 6) {
			return false;
		}
		// 跳过 StringName &"..."、NodePath ^"..."、原始串 r"..." 与三引号多行串
		if (p_raw[0] != '"' && p_raw[0] != '\'') {
			return false;
		}
		char quote = p_raw[0];
		if (p_raw.back() != quote) {
			return false;
		}
		if (p_raw.size() >= 6 && p_raw[1] == quote && p_raw[2] == quote) {
			return false;
		}
		std::string_view inner = p_raw.substr(1, p_raw.size() - 2);
		// 豁免资源路径与纯标识符（避免破坏 StringName 隐式转换、字典键及依赖扫描）
		if (inner.rfind("res://", 0) == 0 || inner.rfind("user://", 0) == 0 || inner.rfind("uid://", 0) == 0) {
			return false;
		}
		if (is_ascii_identifier(inner)) {
			return false;
		}
		r_utf8.clear();
		r_utf8.reserve(inner.size());
		for (size_t i = 0; i < inner.size(); ++i) {
			char c = inner[i];
			if (c == '\\') {
				if (i + 1 >= inner.size()) return false;
				char n = inner[++i];
				if (n == 'n') r_utf8.push_back('\n');
				else if (n == 'r') r_utf8.push_back('\r');
				else if (n == 't') r_utf8.push_back('\t');
				else if (n == '\\') r_utf8.push_back('\\');
				else if (n == '"') r_utf8.push_back('"');
				else if (n == '\'') r_utf8.push_back('\'');
				else return false;
			} else {
				r_utf8.push_back(c);
			}
		}
		return r_utf8.size() >= 4u;
	}

	static bool parse_decimal_int(std::string_view p_text, int64_t &r_val) {
		if (p_text.empty() || p_text.size() > 7) {
			return false;
		}
		int64_t acc = 0;
		for (char c : p_text) {
			if (c < '0' || c > '9') {
				return false;
			}
			acc = acc * 10 + (c - '0');
		}
		if (acc < 2 || acc > 1000000) {
			return false;
		}
		r_val = acc;
		return true;
	}

	static bool line_contains_sensitive_type(const std::vector<GdToken> &p_tokens, size_t p_line_start) {
		for (size_t i = p_line_start; i < p_tokens.size() && p_tokens[i].kind != GdTokenKind::NEWLINE; ++i) {
			if (p_tokens[i].kind == GdTokenKind::IDENT) {
				const std::string &t = p_tokens[i].text;
				if (t == "StringName" || t == "NodePath" || t == "preload" || t == "const" || t == "enum") {
					return true;
				}
			}
		}
		return false;
	}

	static std::string mint_decoder_name(
			const ShieldKeyBundle &p_bundle,
			const std::string &p_vpath,
			const std::vector<std::string> &p_vocab) {
		std::string seed = p_vpath + "::str_dec";
		uint8_t mac[32];
		crypto::hmac_sha256(
				p_bundle.build_seed,
				32,
				reinterpret_cast<const uint8_t *>(seed.data()),
				seed.size(),
				mac);
		const uint16_t tag = uint16_t(mac[4]) | (uint16_t(mac[5]) << 8);
		std::ostringstream oss;
		if (!p_vocab.empty()) {
			const uint32_t idx = crypto::load_le32(mac) % uint32_t(p_vocab.size());
			oss << "_" << p_vocab[idx] << "_" << std::hex << std::setw(4) << std::setfill('0') << tag;
		} else {
			oss << "_dec_str_" << std::hex << std::setw(4) << std::setfill('0') << tag;
		}
		return oss.str();
	}

public:
	struct Stats {
		uint32_t strings_encrypted = 0u;
		uint32_t ints_obfuscated = 0u;
	};

	/// 对单个脚本顶层函数体内的运行期字符串与整数字面量执行安全混淆编码
	static Stats apply(
			const ShieldKeyBundle &p_bundle,
			const std::string &p_vpath,
			std::vector<GdToken> &r_tokens,
			const std::vector<std::string> &p_vocab,
			bool p_enable_strings,
			bool p_enable_int_mba) {
		Stats st{};
		if ((!p_enable_strings && !p_enable_int_mba) || r_tokens.empty()) {
			return st;
		}

		const std::string dec_fn = mint_decoder_name(p_bundle, p_vpath, p_vocab);
		bool at_line_start = true;
		int line_indent = 0;
		size_t cur_line_start = 0;
		bool in_nested_class = false;
		bool in_func_body = false;
		bool in_func_header = false;
		int func_header_paren = 0;
		bool in_match_block = false;
		int match_indent = 0;
		bool in_const_stmt = false;
		bool in_annotation = false;
		int annot_paren = 0;
		bool line_sensitive = false;

		for (size_t i = 0; i < r_tokens.size(); ++i) {
			GdToken &tok = r_tokens[i];
			if (tok.kind == GdTokenKind::NEWLINE) {
				at_line_start = true;
				line_indent = 0;
				cur_line_start = i + 1;
				in_const_stmt = false;
				if (annot_paren == 0) in_annotation = false;
				line_sensitive = line_contains_sensitive_type(r_tokens, cur_line_start);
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

			if (was_line_start) {
				if (in_nested_class && line_indent == 0) {
					in_nested_class = false;
				}
				if (in_func_body && !in_func_header && line_indent == 0) {
					in_func_body = false;
					in_match_block = false;
				}
				if (in_match_block && line_indent <= match_indent) {
					in_match_block = false;
				}
			}

			if (tok.kind == GdTokenKind::ANNOTATION) {
				in_annotation = true;
				annot_paren = 0;
				continue;
			}
			if (in_annotation) {
				if (tok.kind == GdTokenKind::SYMBOL) {
					if (tok.text == "(") ++annot_paren;
					else if (tok.text == ")" && annot_paren > 0) {
						--annot_paren;
						if (annot_paren == 0) in_annotation = false;
					}
				}
				continue;
			}

			if (was_line_start && line_indent == 0 && tok.kind == GdTokenKind::IDENT) {
				if (tok.text == "class") {
					in_nested_class = true;
					in_func_body = false;
					continue;
				}
				if (tok.text == "func") {
					in_func_header = true;
					in_func_body = false;
					func_header_paren = 0;
					continue;
				}
				if (tok.text == "static") {
					size_t nxt = next_non_trivia(r_tokens, i + 1);
					if (nxt < r_tokens.size() && r_tokens[nxt].kind == GdTokenKind::IDENT && r_tokens[nxt].text == "func") {
						in_func_header = true;
						in_func_body = false;
						func_header_paren = 0;
						continue;
					}
				}
			}

			if (in_func_header) {
				if (tok.kind == GdTokenKind::SYMBOL) {
					if (tok.text == "(") ++func_header_paren;
					else if (tok.text == ")" && func_header_paren > 0) --func_header_paren;
					else if (tok.text == ":" && func_header_paren == 0) {
						in_func_header = false;
						in_func_body = true;
					}
				}
				continue;
			}

			if (!in_func_body || in_nested_class) {
				continue;
			}

			if (tok.kind == GdTokenKind::IDENT) {
				if (tok.text == "const") {
					in_const_stmt = true;
				} else if (tok.text == "match" && was_line_start) {
					in_match_block = true;
					match_indent = line_indent;
				}
				continue;
			}

			if (in_const_stmt || in_match_block || line_sensitive) {
				continue;
			}

			// 运行期字符串异或编码
			if (p_enable_strings && tok.kind == GdTokenKind::STRING) {
				std::string utf8;
				if (decode_simple_gd_string(tok.text, utf8)) {
					std::string kseed = p_vpath + ":s:" + std::to_string(i);
					uint8_t mac[32];
					crypto::hmac_sha256(
							p_bundle.build_seed,
							32,
							reinterpret_cast<const uint8_t *>(kseed.data()),
							kseed.size(),
							mac);
					const uint8_t key_byte = uint8_t(mac[0] | 1u);
					std::ostringstream oss;
					oss << dec_fn << "(PackedByteArray([";
					for (size_t b = 0; b < utf8.size(); ++b) {
						if (b > 0) oss << ",";
						uint8_t enc = static_cast<uint8_t>(utf8[b]) ^ uint8_t((uint32_t(key_byte) + b * 31u) & 0xFFu);
						oss << uint32_t(enc);
					}
					oss << "])," << uint32_t(key_byte) << ")";
					tok.text = oss.str();
					++st.strings_encrypted;
				}
				continue;
			}

			// 运行期整数字面量 MBA 等价展开
			if (p_enable_int_mba && tok.kind == GdTokenKind::NUMBER) {
				int64_t val = 0;
				if (!parse_decimal_int(tok.text, val)) {
					continue;
				}
				size_t pv = prev_non_trivia(r_tokens, i);
				if (pv < r_tokens.size() && r_tokens[pv].kind == GdTokenKind::SYMBOL &&
						(r_tokens[pv].text == "." || r_tokens[pv].text == "-")) {
					continue;
				}
				size_t nx = next_non_trivia(r_tokens, i + 1);
				if (nx < r_tokens.size() && r_tokens[nx].kind == GdTokenKind::SYMBOL && r_tokens[nx].text == ".") {
					continue;
				}
				std::string mseed = p_vpath + ":n:" + std::to_string(i);
				uint8_t mac[32];
				crypto::hmac_sha256(
						p_bundle.build_seed,
						32,
						reinterpret_cast<const uint8_t *>(mseed.data()),
						mseed.size(),
						mac);
				const int64_t mask = int64_t((crypto::load_le32(mac) & 0x7FFFu) | 0x101u);
				std::ostringstream oss;
				if ((mac[4] & 1u) == 0u) {
					oss << "((" << (val ^ mask) << "^" << mask << "))";
				} else {
					oss << "((" << (val + mask) << "-" << mask << "))";
				}
				tok.text = oss.str();
				++st.ints_obfuscated;
			}
		}

		// 若本脚本加密了至少 1 个字符串，在文件末尾追加强类型零警告静态解码辅助函数
		if (st.strings_encrypted > 0u) {
			std::ostringstream helper;
			helper << "\nstatic func " << dec_fn << "(_d: PackedByteArray, _k: int) -> String:\n"
				   << "\tvar _o: PackedByteArray = PackedByteArray()\n"
				   << "\t_o.resize(_d.size())\n"
				   << "\tfor _i: int in range(_d.size()):\n"
				   << "\t\t_o[_i] = _d[_i] ^ ((_k + _i * 31) & 255)\n"
				   << "\treturn _o.get_string_from_utf8()\n";
			std::vector<GdToken> helper_toks = GdScriptLexer::tokenize(helper.str());
			r_tokens.insert(r_tokens.end(), helper_toks.begin(), helper_toks.end());
		}

		return st;
	}
};

} // namespace shield::cli
