#pragma once

#include "../../../godot-module/shield/crypto/chacha20_poly1305.h"
#include "../../../godot-module/shield/crypto/ed25519_verify.h"
#include "../../../godot-module/shield/crypto/sha2.h"
#include "../../../godot-module/shield/crypto/siphash_salted.h"
#include "../../../godot-module/shield/crypto/whitebox_kdf.h"
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <sstream>
#include <string>

#if defined(__APPLE__) || defined(__FreeBSD__) || defined(__OpenBSD__)
#include <stdlib.h>
#elif defined(_WIN32)
#include <windows.h>
#include <bcrypt.h>
#endif

namespace shield::cli {

/// 从操作系统内核熵池提取密码学安全随机字节流
inline bool os_random_bytes(uint8_t *r_buf, size_t p_len) {
	// 强制调用系统内核密码学熵源以杜绝伪随机种子可预测风险
	if (p_len == 0) {
		return true;
	}
#if defined(__APPLE__) || defined(__FreeBSD__) || defined(__OpenBSD__)
	arc4random_buf(r_buf, p_len);
	return true;
#elif defined(_WIN32)
	return BCryptGenRandom(nullptr, r_buf, static_cast<ULONG>(p_len), BCRYPT_USE_SYSTEM_PREFERRED_RNG) == 0;
#else
	FILE *fp = fopen("/dev/urandom", "rb");
	if (!fp) {
		return false;
	}
	bool ok = fread(r_buf, 1, p_len, fp) == p_len;
	fclose(fp);
	return ok;
#endif
}

/// 字节缓冲区编码为小写十六进制字符串用于离线密钥持久化
inline std::string hex_encode(const uint8_t *p_data, size_t p_len) {
	static constexpr char HEX[] = "0123456789abcdef";
	std::string out;
	out.reserve(p_len * 2);
	for (size_t i = 0; i < p_len; ++i) {
		out.push_back(HEX[p_data[i] >> 4]);
		out.push_back(HEX[p_data[i] & 0x0Fu]);
	}
	return out;
}

inline int hex_nibble(char c) {
	if (c >= '0' && c <= '9') return c - '0';
	if (c >= 'a' && c <= 'f') return c - 'a' + 10;
	if (c >= 'A' && c <= 'F') return c - 'A' + 10;
	return -1;
}

/// 校验定长十六进制文本并解码还原为原始字节序列
inline bool hex_decode(const std::string &p_hex, uint8_t *r_out, size_t p_expected_bytes) {
	if (p_hex.size() != p_expected_bytes * 2) {
		return false;
	}
	for (size_t i = 0; i < p_expected_bytes; ++i) {
		int hi = hex_nibble(p_hex[i * 2]);
		int lo = hex_nibble(p_hex[i * 2 + 1]);
		if (hi < 0 || lo < 0) {
			return false;
		}
		r_out[i] = uint8_t((hi << 4) | lo);
	}
	return true;
}

/// 离线构建根种子、非对称签名密钥对与单次构建随机种子聚合体
struct ShieldKeyBundle {
	uint8_t root_seed[32] = {};
	uint8_t ed25519_seed[32] = {};
	uint8_t ed25519_pubkey[32] = {};
	uint8_t build_seed[32] = {};

	~ShieldKeyBundle() {
		crypto::secure_zero(root_seed, sizeof(root_seed));
		crypto::secure_zero(ed25519_seed, sizeof(ed25519_seed));
		crypto::secure_zero(build_seed, sizeof(build_seed));
	}

	/// 抽取全新硬件随机熵初始化全套种子并推导对应验证公钥
	bool generate_fresh() {
		if (!os_random_bytes(root_seed, 32) ||
				!os_random_bytes(ed25519_seed, 32) ||
				!os_random_bytes(build_seed, 32)) {
			return false;
		}
		crypto::ed25519_public_from_seed(ed25519_seed, ed25519_pubkey);
		return true;
	}

	/// 保持根种子与签名私钥不变，仅轮换单次构建多态随机种子
	bool rotate_build_seed() {
		return os_random_bytes(build_seed, 32);
	}

	/// 基于根种子与构建种子确定性派生构建标识、魔数掩码及路径散列盐值
	crypto::BuildPolymorphicMaterial derive_polymorphic_material() const {
		uint8_t okm[32];
		static constexpr uint8_t INFO[] = "SHIELD_BUILD_POLYMORPHIC_V1";
		crypto::hkdf_sha256(build_seed, 32, root_seed, 32, INFO, sizeof(INFO) - 1, okm, sizeof(okm));

		crypto::BuildPolymorphicMaterial mat{};
		mat.build_id = crypto::load_le64_unaligned(okm + 0);
		mat.magic_mask = crypto::load_le64_unaligned(okm + 8);
		mat.sip_k0 = crypto::load_le64_unaligned(okm + 16);
		mat.sip_k1 = crypto::load_le64_unaligned(okm + 24);
		crypto::secure_zero(okm, sizeof(okm));
		return mat;
	}

	/// 将四组密钥材料序列化写入离线密钥文件
	bool save_to_file(const std::string &p_path) const {
		std::ofstream ofs(p_path, std::ios::out | std::ios::trunc);
		if (!ofs.is_open()) {
			return false;
		}
		ofs << "root_seed=" << hex_encode(root_seed, 32) << "\n";
		ofs << "ed25519_seed=" << hex_encode(ed25519_seed, 32) << "\n";
		ofs << "ed25519_pubkey=" << hex_encode(ed25519_pubkey, 32) << "\n";
		ofs << "build_seed=" << hex_encode(build_seed, 32) << "\n";
		return ofs.good();
	}

	/// 从离线密钥文件解析恢复材料并校验公私钥配对完整性
	bool load_from_file(const std::string &p_path) {
		std::ifstream ifs(p_path);
		if (!ifs.is_open()) {
			return false;
		}
		bool got_root = false, got_ed_sk = false, got_ed_pk = false, got_build = false;
		std::string line;
		while (std::getline(ifs, line)) {
			if (line.empty() || line[0] == '#') {
				continue;
			}
			size_t eq = line.find('=');
			if (eq == std::string::npos) {
				continue;
			}
			std::string key = line.substr(0, eq);
			std::string val = line.substr(eq + 1);
			while (!val.empty() && (val.back() == '\r' || val.back() == '\n' || val.back() == ' ')) {
				val.pop_back();
			}
			if (key == "root_seed") got_root = hex_decode(val, root_seed, 32);
			else if (key == "ed25519_seed") got_ed_sk = hex_decode(val, ed25519_seed, 32);
			else if (key == "ed25519_pubkey") got_ed_pk = hex_decode(val, ed25519_pubkey, 32);
			else if (key == "build_seed") got_build = hex_decode(val, build_seed, 32);
		}
		if (!got_root || !got_ed_sk || !got_ed_pk || !got_build) {
			return false;
		}
		// 反算公钥校验密钥对自洽性以防损坏配置打出无法验签的死包
		uint8_t expected_pk[32];
		crypto::ed25519_public_from_seed(ed25519_seed, expected_pk);
		return memcmp(expected_pk, ed25519_pubkey, 32) == 0;
	}
};

} // namespace shield::cli
