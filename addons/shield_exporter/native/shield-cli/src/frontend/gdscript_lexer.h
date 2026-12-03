#pragma once

#include <cctype>
#include <cstddef>
#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

namespace shield::cli {

enum class GdTokenKind : uint8_t {
	WHITESPACE = 0,
	NEWLINE = 1,
	COMMENT = 2,
	DIRECTIVE_VM = 3,
	DIRECTIVE_KEEP = 4,
	STRING = 5,
	NUMBER = 6,
	IDENT = 7,
	ANNOTATION = 8,
	SYMBOL = 9,
};

/// 保留原始文本切片与行号的 GDScript 无损词法单元
struct GdToken {
	GdTokenKind kind = GdTokenKind::WHITESPACE;
	std::string text;
	uint32_t line = 1;
};

/// 无损 GDScript 词法分词器，支持保护注解识别与精确源码拼回
class GdScriptLexer {
	static bool is_ident_start(char c) {
		unsigned char uc = static_cast<unsigned char>(c);
		return std::isalpha(uc) || c == '_' || uc >= 0x80;
	}

	static bool is_ident_char(char c) {
		unsigned char uc = static_cast<unsigned char>(c);
		return std::isalnum(uc) || c == '_' || uc >= 0x80;
	}

public:
	/// 将 GDScript 源码切分为无损词法流，严格区分字符串字面量、保护指令与普通注释
	static std::vector<GdToken> tokenize(std::string_view p_src) {
		std::vector<GdToken> tokens;
		tokens.reserve(p_src.size() / 4 + 8);
		size_t i = 0;
		const size_t n = p_src.size();
		uint32_t line = 1;

		while (i < n) {
			char c = p_src[i];

			if (c == '\n') {
				tokens.push_back(GdToken{ GdTokenKind::NEWLINE, "\n", line });
				++line;
				++i;
				continue;
			}
			if (c == '\r') {
				if (i + 1 < n && p_src[i + 1] == '\n') {
					tokens.push_back(GdToken{ GdTokenKind::NEWLINE, "\r\n", line });
					++line;
					i += 2;
				} else {
					tokens.push_back(GdToken{ GdTokenKind::NEWLINE, "\r", line });
					++line;
					++i;
				}
				continue;
			}

			if (c == ' ' || c == '\t') {
				size_t start = i;
				while (i < n && (p_src[i] == ' ' || p_src[i] == '\t')) ++i;
				tokens.push_back(GdToken{ GdTokenKind::WHITESPACE, std::string(p_src.substr(start, i - start)), line });
				continue;
			}

			if (c == '#') {
				size_t start = i;
				while (i < n && p_src[i] != '\n' && p_src[i] != '\r') ++i;
				std::string_view slice = p_src.substr(start, i - start);
				std::string_view body = slice.substr(1);
				while (!body.empty() && (body.front() == ' ' || body.front() == '\t')) {
					body.remove_prefix(1);
				}
				GdTokenKind kind = GdTokenKind::COMMENT;
				if (body.rfind("@vm", 0) == 0 || body.rfind("@shield:vm", 0) == 0) {
					kind = GdTokenKind::DIRECTIVE_VM;
				} else if (body.rfind("@keep", 0) == 0 || body.rfind("@shield:keep", 0) == 0) {
					kind = GdTokenKind::DIRECTIVE_KEEP;
				}
				tokens.push_back(GdToken{ kind, std::string(slice), line });
				continue;
			}

			// 识别普通字符串、三引号多行字符串以及 &"StringName" 与 ^"NodePath" 字面量以免误改内部文本
			if (c == '"' || c == '\'' || ((c == '&' || c == '^' || c == 'r') && i + 1 < n && (p_src[i + 1] == '"' || p_src[i + 1] == '\''))) {
				size_t start = i;
				uint32_t start_line = line;
				bool raw_str = (c == 'r');
				if (c == '&' || c == '^' || c == 'r') ++i;
				char quote = p_src[i];
				bool triple = (i + 2 < n && p_src[i + 1] == quote && p_src[i + 2] == quote);
				i += triple ? 3 : 1;

				while (i < n) {
					if (p_src[i] == '\n') ++line;
					if (!raw_str && p_src[i] == '\\' && i + 1 < n) {
						if (p_src[i + 1] == '\n') ++line;
						i += 2;
						continue;
					}
					if (triple) {
						if (i + 2 < n && p_src[i] == quote && p_src[i + 1] == quote && p_src[i + 2] == quote) {
							i += 3;
							break;
						}
					} else if (p_src[i] == quote) {
						++i;
						break;
					}
					++i;
				}
				tokens.push_back(GdToken{ GdTokenKind::STRING, std::string(p_src.substr(start, i - start)), start_line });
				continue;
			}

			if (c == '@' && i + 1 < n && is_ident_start(p_src[i + 1])) {
				size_t start = i++;
				while (i < n && is_ident_char(p_src[i])) ++i;
				tokens.push_back(GdToken{ GdTokenKind::ANNOTATION, std::string(p_src.substr(start, i - start)), line });
				continue;
			}

			if (std::isdigit(static_cast<unsigned char>(c))) {
				size_t start = i++;
				while (i < n && (std::isalnum(static_cast<unsigned char>(p_src[i])) || p_src[i] == '_' || p_src[i] == '.')) ++i;
				tokens.push_back(GdToken{ GdTokenKind::NUMBER, std::string(p_src.substr(start, i - start)), line });
				continue;
			}

			if (is_ident_start(c)) {
				size_t start = i++;
				while (i < n && is_ident_char(p_src[i])) ++i;
				tokens.push_back(GdToken{ GdTokenKind::IDENT, std::string(p_src.substr(start, i - start)), line });
				continue;
			}

			size_t start = i++;
			if (i < n) {
				std::string_view two = p_src.substr(start, 2);
				if (two == "->" || two == ":=" || two == "==" || two == "!=" || two == "<=" || two == ">=" ||
						two == "<<" || two == ">>" || two == "&&" || two == "||" || two == "+=" || two == "-=" ||
						two == "*=" || two == "/=") {
					++i;
				}
			}
			tokens.push_back(GdToken{ GdTokenKind::SYMBOL, std::string(p_src.substr(start, i - start)), line });
		}
		return tokens;
	}

	/// 将变换后的词法流重新拼装为合法 GDScript 文本，支持按策略剥离注释
	static std::string untokenize(const std::vector<GdToken> &p_tokens, bool p_strip_comments) {
		size_t est_bytes = 0;
		for (const GdToken &tok : p_tokens) {
			est_bytes += tok.text.size();
		}
		std::string out;
		out.reserve(est_bytes);
		for (const GdToken &tok : p_tokens) {
			if (p_strip_comments && (tok.kind == GdTokenKind::COMMENT ||
											tok.kind == GdTokenKind::DIRECTIVE_VM ||
											tok.kind == GdTokenKind::DIRECTIVE_KEEP)) {
				continue;
			}
			out += tok.text;
		}
		return out;
	}
};

} // namespace shield::cli
