#pragma once

#include "../../../godot-module/shield/crypto/chacha20_poly1305.h"
#include "../../../godot-module/shield/crypto/sha2.h"
#include "../codegen/gateway_gen.h"
#include "../config/key_store.h"
#include "../passes/poison_pass.h"
#include "../passes/vm_lower_pass.h"
#include <cctype>
#include <fstream>
#include <iomanip>
#include <sstream>
#include <string>
#include <unordered_map>
#include <vector>

namespace shield::cli {

/// 离线加密归档符号双向映射表与线上混淆报错堆栈还原器
class SymbolMapVault {
	static constexpr uint8_t MAP_MAGIC[8] = { 'S', 'M', 'A', 'P', 'V', '0', '0', '1' };

	static void derive_vault_key(const ShieldKeyBundle &p_bundle, uint8_t r_key[32]) {
		static constexpr uint8_t INFO[] = "SHIELD_MAP_VAULT_AEAD_V1";
		crypto::hkdf_sha256(p_bundle.build_seed, 32, p_bundle.root_seed, 32, INFO, sizeof(INFO) - 1, r_key, 32);
	}

	static bool is_word_char(char c) {
		unsigned char uc = static_cast<unsigned char>(c);
		return std::isalnum(uc) || c == '_';
	}

public:
	/// 将投毒符号表、网关令牌表与虚拟化函数定位信息认证加密写出为 shield.map
	static bool save_encrypted_map(
			const ShieldKeyBundle &p_bundle,
			const std::vector<PoisonedSymbolRecord> &p_symbols,
			const GatewaySlotTable &p_gateway,
			const std::vector<VmCompiledFunction> &p_vm_funcs,
			const std::string &p_out_path) {
		auto mat = p_bundle.derive_polymorphic_material();
		std::ostringstream plain;
		plain << "BUILD\t" << std::hex << mat.build_id << std::dec << "\n";

		for (const auto &s : p_symbols) {
			plain << "SYM\t" << s.poisoned_name << "\t" << s.original_name
				  << "\t" << s.virtual_path << "\t" << s.decl_line << "\n";
		}
		for (size_t i = 0; i < p_gateway.slot_methods.size(); ++i) {
			std::ostringstream tok_hex;
			tok_hex << "0x" << std::hex << p_gateway.slot_tokens[i];
			plain << "GW\t" << tok_hex.str() << "\t" << p_gateway.slot_methods[i] << "\n";
		}
		for (const auto &vf : p_vm_funcs) {
			std::ostringstream fid_hex;
			fid_hex << std::hex << std::setw(8) << std::setfill('0') << vf.func_id;
			plain << "VM\t0x" << fid_hex.str() << "\t" << vf.original_func_name
				  << "\t" << vf.source_virtual_path << "\t" << vf.decl_line << "\n";
			plain << "VM\t" << fid_hex.str() << ".vbc\t" << vf.original_func_name
				  << "\t" << vf.source_virtual_path << "\t" << vf.decl_line << "\n";
		}

		std::string plain_str = plain.str();
		uint8_t key[32], nonce[12], header[28];
		derive_vault_key(p_bundle, key);
		if (!os_random_bytes(nonce, sizeof(nonce))) {
			crypto::secure_zero(key, sizeof(key));
			return false;
		}
		memcpy(header, MAP_MAGIC, 8);
		crypto::store_le64(header + 8, mat.build_id);
		memcpy(header + 16, nonce, 12);

		std::vector<uint8_t> cipher(plain_str.size());
		uint8_t tag[16];
		crypto::aead_chacha20_poly1305_encrypt(
				key,
				nonce,
				header, sizeof(header),
				reinterpret_cast<const uint8_t *>(plain_str.data()), plain_str.size(),
				cipher.data(),
				tag);
		crypto::secure_zero(key, sizeof(key));

		std::filesystem::path out_p(p_out_path);
		if (out_p.has_parent_path()) {
			std::filesystem::create_directories(out_p.parent_path());
		}
		std::ofstream ofs(p_out_path, std::ios::binary | std::ios::trunc);
		if (!ofs.is_open()) {
			return false;
		}
		ofs.write(reinterpret_cast<const char *>(header), sizeof(header));
		if (!cipher.empty()) {
			ofs.write(reinterpret_cast<const char *>(cipher.data()), std::streamsize(cipher.size()));
		}
		ofs.write(reinterpret_cast<const char *>(tag), sizeof(tag));
		return ofs.good();
	}

	/// 解密历史 shield.map 提取已发布的原始符号到伪装符号双向锁表，供跨版本热更锚定符号防漂移
	static bool load_pinned_symbols(
			const ShieldKeyBundle &p_bundle,
			const std::string &p_map_path,
			std::unordered_map<std::string, std::string> &r_orig_to_poisoned,
			std::string &r_error) {
		r_orig_to_poisoned.clear();
		std::ifstream ifs(p_map_path, std::ios::binary | std::ios::ate);
		if (!ifs.is_open()) {
			r_error = "无法打开历史符号映射文件: " + p_map_path;
			return false;
		}
		std::streamsize total = ifs.tellg();
		if (total < 44) {
			r_error = "历史符号映射文件长度非法";
			return false;
		}
		ifs.seekg(0, std::ios::beg);
		std::vector<uint8_t> blob(static_cast<size_t>(total));
		ifs.read(reinterpret_cast<char *>(blob.data()), total);
		if (memcmp(blob.data(), MAP_MAGIC, 8) != 0) {
			r_error = "历史符号映射文件魔数不匹配";
			return false;
		}
		uint8_t key[32];
		derive_vault_key(p_bundle, key);
		const uint8_t *nonce = blob.data() + 16;
		size_t cipher_len = blob.size() - 28 - 16;
		std::vector<uint8_t> plain(cipher_len);
		uint32_t diff = crypto::aead_chacha20_poly1305_decrypt_branchless(
				key, nonce, blob.data(), 28, blob.data() + 28, cipher_len, blob.data() + 28 + cipher_len, plain.data());
		crypto::secure_zero(key, sizeof(key));
		if (diff != 0) {
			r_error = "历史符号映射文件解密失败，密钥不匹配";
			return false;
		}
		std::istringstream map_iss(std::string(reinterpret_cast<const char *>(plain.data()), plain.size()));
		crypto::secure_zero(plain.data(), plain.size());
		std::string line;
		while (std::getline(map_iss, line)) {
			std::vector<std::string> cols;
			std::istringstream ls(line);
			std::string col;
			while (std::getline(ls, col, '\t')) {
				cols.push_back(col);
			}
			if (cols.size() >= 3 && cols[0] == "SYM" && !cols[1].empty() && !cols[2].empty()) {
				r_orig_to_poisoned[cols[2]] = cols[1];
			}
		}
		return true;
	}

	/// 解密验证 shield.map 并将输入混淆崩溃日志中的所有伪装符号与字节码编号还原为源码真名
	static bool symbolicate_text(
			const ShieldKeyBundle &p_bundle,
			const std::string &p_map_path,
			const std::string &p_crash_text,
			std::string &r_restored_text,
			std::string &r_error) {
		std::ifstream ifs(p_map_path, std::ios::binary | std::ios::ate);
		if (!ifs.is_open()) {
			r_error = "无法打开符号映射文件";
			return false;
		}
		std::streamsize total = ifs.tellg();
		if (total < 44) {
			r_error = "符号映射文件长度非法";
			return false;
		}
		ifs.seekg(0, std::ios::beg);
		std::vector<uint8_t> blob(static_cast<size_t>(total));
		ifs.read(reinterpret_cast<char *>(blob.data()), total);

		if (memcmp(blob.data(), MAP_MAGIC, 8) != 0) {
			r_error = "符号映射文件魔数不匹配";
			return false;
		}

		uint8_t key[32];
		derive_vault_key(p_bundle, key);
		const uint8_t *nonce = blob.data() + 16;
		size_t cipher_len = blob.size() - 28 - 16;
		std::vector<uint8_t> plain(cipher_len);

		uint32_t diff = crypto::aead_chacha20_poly1305_decrypt_branchless(
				key,
				nonce,
				blob.data(), 28,
				blob.data() + 28, cipher_len,
				blob.data() + 28 + cipher_len,
				plain.data());
		crypto::secure_zero(key, sizeof(key));

		if (diff != 0) {
			r_error = "符号映射文件认证解密失败，密钥或构建种子不匹配";
			return false;
		}

		std::unordered_map<std::string, std::string> token_replacements;
		std::istringstream map_iss(std::string(reinterpret_cast<const char *>(plain.data()), plain.size()));
		crypto::secure_zero(plain.data(), plain.size());

		std::string line;
		while (std::getline(map_iss, line)) {
			std::vector<std::string> cols;
			std::istringstream ls(line);
			std::string col;
			while (std::getline(ls, col, '\t')) {
				cols.push_back(col);
			}
			if (cols.size() >= 5 && (cols[0] == "SYM" || cols[0] == "VM")) {
				token_replacements[cols[1]] = cols[2] + "@" + cols[3] + ":" + cols[4];
			} else if (cols.size() >= 3 && cols[0] == "GW") {
				token_replacements[cols[1]] = cols[2];
			}
		}

		std::string out;
		out.reserve(p_crash_text.size() * 2);
		size_t i = 0;
		while (i < p_crash_text.size()) {
			if (is_word_char(p_crash_text[i])) {
				size_t start = i++;
				while (i < p_crash_text.size() && (is_word_char(p_crash_text[i]) || p_crash_text[i] == '.')) {
					++i;
				}
				std::string word = p_crash_text.substr(start, i - start);
				auto it = token_replacements.find(word);
				if (it != token_replacements.end()) {
					out += it->second;
					continue;
				}
				// 若整体未命中（非 .vbc 文件名），按点号分段还原链式调用如 SettingsStore.poisoned_fn
				if (word.find('.') != std::string::npos) {
					size_t seg_start = 0;
					while (seg_start <= word.size()) {
						size_t dot = word.find('.', seg_start);
						std::string seg = (dot == std::string::npos)
								? word.substr(seg_start)
								: word.substr(seg_start, dot - seg_start);
						auto seg_it = token_replacements.find(seg);
						out += (seg_it != token_replacements.end()) ? seg_it->second : seg;
						if (dot == std::string::npos) {
							break;
						}
						out.push_back('.');
						seg_start = dot + 1;
					}
					continue;
				}
				out += word;
			} else {
				out.push_back(p_crash_text[i]);
				++i;
			}
		}
		r_restored_text = std::move(out);
		return true;
	}
};

} // namespace shield::cli
