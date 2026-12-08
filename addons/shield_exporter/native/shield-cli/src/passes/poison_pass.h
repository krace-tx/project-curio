#pragma once

#include "../config/key_store.h"
#include "../config/policy_config.h"
#include "../frontend/gdscript_lexer.h"
#include "scan_pass.h"
#include <algorithm>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <sstream>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace shield::cli {

struct PoisonedSymbolRecord {
	std::string poisoned_name;
	std::string original_name;
	std::string virtual_path;
	uint32_t decl_line = 1;
};

/// 反大模型异域词库语义投毒重命名趟
class PoisonPass {
	std::vector<std::string> vocabulary;

	void load_single_lexicon(const std::filesystem::path &p_file) {
		std::ifstream ifs(p_file);
		std::string line;
		while (std::getline(ifs, line)) {
			while (!line.empty() && (line.back() == '\r' || line.back() == '\n' || line.back() == ' ')) {
				line.pop_back();
			}
			if (!line.empty() && line[0] != '#') {
				vocabulary.push_back(line);
			}
		}
	}

public:
	const std::vector<std::string> &get_vocabulary() const {
		return vocabulary;
	}

	/// 加载伪装领域词库，磁盘词库缺失时回退内置混合工程术语池
	void load_lexicons(const std::filesystem::path &p_lexicon_dir, const std::string &p_domain) {
		vocabulary.clear();
		if (std::filesystem::exists(p_lexicon_dir)) {
			if (p_domain == "audio_dsp" || p_domain == "mixed") {
				load_single_lexicon(p_lexicon_dir / "audio_dsp.txt");
			}
			if (p_domain == "layout" || p_domain == "mixed") {
				load_single_lexicon(p_lexicon_dir / "layout.txt");
			}
			if (p_domain == "render" || p_domain == "mixed") {
				load_single_lexicon(p_lexicon_dir / "render.txt");
			}
		}
		if (vocabulary.empty()) {
			vocabulary = {
				"biquad_cascade", "fft_twiddle", "hilbert_phase", "polyphase_bank",
				"bezier_kerning", "glyph_advance", "ligature_subst", "viewport_safe_pad",
				"brdf_fresnel", "ggx_microfacet", "irradiance_sh9", "tonemap_aces"
			};
		}
	}

	/// 为全部候选符号分配无碰撞异域伪装标识符并输出双向映射清单，支持锁定历史版本已发布符号映射
	void build_rename_table(
			const ShieldKeyBundle &p_bundle,
			const std::unordered_map<std::string, SymbolDeclInfo> &p_decls,
			std::unordered_map<std::string, std::string> &r_orig_to_poisoned,
			std::vector<PoisonedSymbolRecord> &r_records,
			const std::unordered_map<std::string, std::string> *p_pinned_map = nullptr) const {
		r_orig_to_poisoned.clear();
		r_records.clear();
		if (vocabulary.empty() || p_decls.empty()) {
			return;
		}

		std::vector<std::string> sorted_keys;
		sorted_keys.reserve(p_decls.size());
		for (const auto &kv : p_decls) {
			sorted_keys.push_back(kv.first);
		}
		std::sort(sorted_keys.begin(), sorted_keys.end());

		std::unordered_set<std::string> used_names;
		if (p_pinned_map != nullptr) {
			for (const auto &pkv : *p_pinned_map) {
				if (!pkv.second.empty()) {
					used_names.insert(pkv.second);
				}
			}
			for (const std::string &orig : sorted_keys) {
				auto pit = p_pinned_map->find(orig);
				if (pit != p_pinned_map->end() && !pit->second.empty()) {
					const SymbolDeclInfo &info = p_decls.at(orig);
					r_orig_to_poisoned[orig] = pit->second;
					r_records.push_back(PoisonedSymbolRecord{ pit->second, orig, info.virtual_path, info.line });
				}
			}
		}

		for (const std::string &orig : sorted_keys) {
			if (r_orig_to_poisoned.find(orig) != r_orig_to_poisoned.end()) {
				continue;
			}
			const SymbolDeclInfo &info = p_decls.at(orig);
			uint8_t mac[32];
			crypto::hmac_sha256(
					p_bundle.build_seed, 32,
					reinterpret_cast<const uint8_t *>(orig.data()), orig.size(),
					mac);

			uint32_t idx = crypto::load_le32(mac) % uint32_t(vocabulary.size());
			uint16_t tag = uint16_t(mac[4]) | (uint16_t(mac[5]) << 8);

			std::string candidate;
			for (uint32_t attempt = 0; attempt < 1024; ++attempt) {
				std::ostringstream oss;
				oss << vocabulary[(idx + attempt) % vocabulary.size()]
					<< "_" << std::hex << std::setw(4) << std::setfill('0') << uint16_t(tag + attempt);
				candidate = oss.str();
				if (used_names.find(candidate) == used_names.end() && p_decls.find(candidate) == p_decls.end()) {
					used_names.insert(candidate);
					break;
				}
			}

			r_orig_to_poisoned[orig] = candidate;
			r_records.push_back(PoisonedSymbolRecord{ candidate, orig, info.virtual_path, info.line });
		}
	}

	/// 对脚本词法流原地执行异域标识符替换
	static void apply_to_tokens(
			std::vector<GdToken> &r_tokens,
			const std::unordered_map<std::string, std::string> &p_orig_to_poisoned) {
		if (p_orig_to_poisoned.empty()) {
			return;
		}
		for (GdToken &tok : r_tokens) {
			if (tok.kind == GdTokenKind::IDENT) {
				auto it = p_orig_to_poisoned.find(tok.text);
				if (it != p_orig_to_poisoned.end()) {
					tok.text = it->second;
				}
			}
		}
	}
};

} // namespace shield::cli
