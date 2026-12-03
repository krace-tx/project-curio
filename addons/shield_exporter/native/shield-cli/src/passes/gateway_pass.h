#pragma once

#include "../codegen/bridge_name_gen.h"
#include "../codegen/gateway_gen.h"
#include "../frontend/gdscript_lexer.h"
#include <iomanip>
#include <sstream>
#include <string>
#include <vector>

namespace shield::cli {

/// 剥离引擎原生方法调用名称并改写为数字网关调用趟
class GatewayPass {
	static size_t prev_non_ws(const std::vector<GdToken> &p_toks, size_t p_idx) {
		while (p_idx > 0) {
			--p_idx;
			if (p_toks[p_idx].kind != GdTokenKind::WHITESPACE) {
				return p_idx;
			}
		}
		return SIZE_MAX;
	}

	static size_t next_non_ws(const std::vector<GdToken> &p_toks, size_t p_idx) {
		while (p_idx < p_toks.size() && p_toks[p_idx].kind == GdTokenKind::WHITESPACE) {
			++p_idx;
		}
		return p_idx;
	}

public:
	/// 将受控引擎成员方法调用改写为数字网关槽位调用表达式
	static uint32_t rewrite_member_calls(
			std::vector<GdToken> &r_tokens,
			const GatewaySlotTable &p_gateway,
			const BridgeNameTable &p_bridge = BridgeNameTable{}) {
		if (p_gateway.method_to_token.empty()) {
			return 0;
		}
		bool has_candidate = false;
		for (const GdToken &tok : r_tokens) {
			if (tok.kind == GdTokenKind::IDENT && p_gateway.method_to_token.find(tok.text) != p_gateway.method_to_token.end()) {
				has_candidate = true;
				break;
			}
		}
		if (!has_candidate) {
			return 0;
		}
		uint32_t rewritten = 0;
		std::vector<GdToken> out;
		out.reserve(r_tokens.size());

		size_t i = 0;
		while (i < r_tokens.size()) {
			if (r_tokens[i].kind == GdTokenKind::IDENT &&
					r_tokens[i].text != "func" &&
					r_tokens[i].text != "super" &&
					r_tokens[i].text != "class" &&
					r_tokens[i].text != "extends") {
				size_t prev = prev_non_ws(r_tokens, i);
				bool invalid_prefix = (prev != SIZE_MAX &&
						(r_tokens[prev].text == "." ||
								(r_tokens[prev].kind == GdTokenKind::IDENT && r_tokens[prev].text == "func")));

				if (!invalid_prefix) {
					// 完整吞并 a.b.c 形态的连续属性链接收者，防止截断前置对象引用
					size_t recv_end = i;
					while (true) {
						size_t d1 = next_non_ws(r_tokens, recv_end + 1);
						if (d1 >= r_tokens.size() || r_tokens[d1].text != ".") {
							break;
						}
						size_t id1 = next_non_ws(r_tokens, d1 + 1);
						if (id1 >= r_tokens.size() || r_tokens[id1].kind != GdTokenKind::IDENT) {
							break;
						}
						size_t after_id1 = next_non_ws(r_tokens, id1 + 1);
						if (after_id1 < r_tokens.size() && r_tokens[after_id1].text == ".") {
							recv_end = id1;
						} else {
							break;
						}
					}

					size_t dot_idx = next_non_ws(r_tokens, recv_end + 1);
					size_t meth_idx = (dot_idx < r_tokens.size() && r_tokens[dot_idx].text == ".")
							? next_non_ws(r_tokens, dot_idx + 1)
							: SIZE_MAX;
					size_t lpar_idx = (meth_idx < r_tokens.size() && r_tokens[meth_idx].kind == GdTokenKind::IDENT)
							? next_non_ws(r_tokens, meth_idx + 1)
							: SIZE_MAX;

					if (lpar_idx < r_tokens.size() && r_tokens[lpar_idx].text == "(") {
						auto gw_it = p_gateway.method_to_token.find(r_tokens[meth_idx].text);
						if (gw_it != p_gateway.method_to_token.end()) {
							int depth = 1;
							size_t scan = lpar_idx + 1;
							while (scan < r_tokens.size() && depth > 0) {
								if (r_tokens[scan].text == "(") ++depth;
								else if (r_tokens[scan].text == ")") --depth;
								if (depth > 0) ++scan;
							}
							if (depth == 0) {
								std::string recv_src;
								for (size_t k = i; k <= recv_end; ++k) {
									recv_src += r_tokens[k].text;
								}
								std::vector<GdToken> arg_tokens(r_tokens.begin() + lpar_idx + 1, r_tokens.begin() + scan);
								rewritten += rewrite_member_calls(arg_tokens, p_gateway, p_bridge);
								std::string args_src = GdScriptLexer::untokenize(arg_tokens, false);

								std::ostringstream call_expr;
								call_expr << p_bridge.class_name << "." << p_bridge.call_slot_method << "(" << recv_src
										  << ", 0x" << std::hex << gw_it->second << std::dec
										  << ", [" << args_src << "])";
								out.push_back(GdToken{ GdTokenKind::IDENT, call_expr.str(), r_tokens[i].line });
								i = scan + 1;
								++rewritten;
								continue;
							}
						}
					}
				}
			}
			out.push_back(r_tokens[i]);
			++i;
		}
		r_tokens = std::move(out);
		return rewritten;
	}
};

} // namespace shield::cli
