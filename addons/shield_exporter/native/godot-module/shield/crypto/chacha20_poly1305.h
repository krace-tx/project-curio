// ==============================================================================
// 文件职责：RFC 8439 ChaCha20-Poly1305 认证加解密与无分支污染原语
//
// 核心组件：
// 1. chacha20_block / chacha20_xor：纯头文件内联流密码实现，支持按页随机偏移加解密。
// 2. Poly1305State / compute_poly1305_aead_tag：基于 130 位有限域的消息认证码计算。
// 3. aead_chacha20_poly1305_encrypt：加密数据页并生成 16 字节认证标签。
// 4. aead_chacha20_poly1305_decrypt_branchless：恒定时间校验标签，标签失配时不早
//    退报错，而是将失配掩码无分支混入输出流，消除可被 Patch 绕过的显式校验分支。
//
// 设计边界：零第三方密码库依赖，配合 LTO 内联打散进调用点机器码，防止交叉引用定位。
// ==============================================================================
#pragma once

#include "sha2.h"
#include <cstddef>
#include <cstdint>
#include <cstring>

namespace shield::crypto {

inline uint32_t load_le32(const uint8_t *p) {
	return uint32_t(p[0]) | (uint32_t(p[1]) << 8) | (uint32_t(p[2]) << 16) | (uint32_t(p[3]) << 24);
}

inline void store_le32(uint8_t *p, uint32_t v) {
	p[0] = uint8_t(v);
	p[1] = uint8_t(v >> 8);
	p[2] = uint8_t(v >> 16);
	p[3] = uint8_t(v >> 24);
}

inline void store_le64(uint8_t *p, uint64_t v) {
	store_le32(p, uint32_t(v));
	store_le32(p + 4, uint32_t(v >> 32));
}

inline uint32_t rotl32(uint32_t x, int n) {
	return (x << n) | (x >> (32 - n));
}

inline void chacha_quarter(uint32_t &a, uint32_t &b, uint32_t &c, uint32_t &d) {
	a += b; d ^= a; d = rotl32(d, 16);
	c += d; b ^= c; b = rotl32(b, 12);
	a += b; d ^= a; d = rotl32(d, 8);
	c += d; b ^= c; b = rotl32(b, 7);
}

inline void chacha20_block(const uint8_t p_key[32], uint32_t p_counter, const uint8_t p_nonce[12], uint8_t r_out[64]) {
	uint32_t state[16] = {
		0x61707865u, 0x3320646eu, 0x79622d32u, 0x6b206574u,
		load_le32(p_key + 0), load_le32(p_key + 4), load_le32(p_key + 8), load_le32(p_key + 12),
		load_le32(p_key + 16), load_le32(p_key + 20), load_le32(p_key + 24), load_le32(p_key + 28),
		p_counter,
		load_le32(p_nonce + 0), load_le32(p_nonce + 4), load_le32(p_nonce + 8)
	};
	uint32_t working[16];
	memcpy(working, state, sizeof(state));

	for (int i = 0; i < 10; ++i) {
		chacha_quarter(working[0], working[4], working[8], working[12]);
		chacha_quarter(working[1], working[5], working[9], working[13]);
		chacha_quarter(working[2], working[6], working[10], working[14]);
		chacha_quarter(working[3], working[7], working[11], working[15]);

		chacha_quarter(working[0], working[5], working[10], working[15]);
		chacha_quarter(working[1], working[6], working[11], working[12]);
		chacha_quarter(working[2], working[7], working[8], working[13]);
		chacha_quarter(working[3], working[4], working[9], working[14]);
	}

	for (int i = 0; i < 16; ++i) {
		store_le32(r_out + i * 4, working[i] + state[i]);
	}
	secure_zero(state, sizeof(state));
	secure_zero(working, sizeof(working));
}

inline void chacha20_xor(const uint8_t p_key[32], uint32_t p_initial_counter, const uint8_t p_nonce[12], const uint8_t *p_in, uint8_t *r_out, size_t p_len) {
	uint8_t block[64];
	uint32_t counter = p_initial_counter;
	size_t offset = 0;
	while (offset < p_len) {
		chacha20_block(p_key, counter++, p_nonce, block);
		size_t chunk = p_len - offset;
		if (chunk > 64) {
			chunk = 64;
		}
		for (size_t i = 0; i < chunk; ++i) {
			r_out[offset + i] = p_in[offset + i] ^ block[i];
		}
		offset += chunk;
	}
	secure_zero(block, sizeof(block));
}

struct Poly1305State {
	uint32_t r[5];
	uint32_t h[5];
	uint32_t pad[4];

	void init(const uint8_t p_key[32]) {
		// 按 RFC 8439 掩码清零特定高位比特以防累加器乘加溢出
		r[0] = (load_le32(p_key + 0)) & 0x3ffffffu;
		r[1] = (load_le32(p_key + 3) >> 2) & 0x3ffff03u;
		r[2] = (load_le32(p_key + 6) >> 4) & 0x3ffc0ffu;
		r[3] = (load_le32(p_key + 9) >> 6) & 0x3f03fffu;
		r[4] = (load_le32(p_key + 12) >> 8) & 0x00fffffu;

		h[0] = h[1] = h[2] = h[3] = h[4] = 0;

		pad[0] = load_le32(p_key + 16);
		pad[1] = load_le32(p_key + 20);
		pad[2] = load_le32(p_key + 24);
		pad[3] = load_le32(p_key + 28);
	}

	void blocks(const uint8_t *p_m, size_t p_bytes, uint32_t p_hibit) {
		uint32_t r0 = r[0], r1 = r[1], r2 = r[2], r3 = r[3], r4 = r[4];
		uint32_t s1 = r1 * 5, s2 = r2 * 5, s3 = r3 * 5, s4 = r4 * 5;
		uint32_t h0 = h[0], h1 = h[1], h2 = h[2], h3 = h[3], h4 = h[4];

		while (p_bytes >= 16) {
			h0 += (load_le32(p_m + 0)) & 0x3ffffffu;
			h1 += (load_le32(p_m + 3) >> 2) & 0x3ffffffu;
			h2 += (load_le32(p_m + 6) >> 4) & 0x3ffffffu;
			h3 += (load_le32(p_m + 9) >> 6) & 0x3ffffffu;
			h4 += (load_le32(p_m + 12) >> 8) | p_hibit;

			uint64_t d0 = uint64_t(h0) * r0 + uint64_t(h1) * s4 + uint64_t(h2) * s3 + uint64_t(h3) * s2 + uint64_t(h4) * s1;
			uint64_t d1 = uint64_t(h0) * r1 + uint64_t(h1) * r0 + uint64_t(h2) * s4 + uint64_t(h3) * s3 + uint64_t(h4) * s2;
			uint64_t d2 = uint64_t(h0) * r2 + uint64_t(h1) * r1 + uint64_t(h2) * r0 + uint64_t(h3) * s4 + uint64_t(h4) * s3;
			uint64_t d3 = uint64_t(h0) * r3 + uint64_t(h1) * r2 + uint64_t(h2) * r1 + uint64_t(h3) * r0 + uint64_t(h4) * s4;
			uint64_t d4 = uint64_t(h0) * r4 + uint64_t(h1) * r3 + uint64_t(h2) * r2 + uint64_t(h3) * r1 + uint64_t(h4) * r0;

			uint32_t c;
			c = uint32_t(d0 >> 26); h0 = uint32_t(d0) & 0x3ffffffu; d1 += c;
			c = uint32_t(d1 >> 26); h1 = uint32_t(d1) & 0x3ffffffu; d2 += c;
			c = uint32_t(d2 >> 26); h2 = uint32_t(d2) & 0x3ffffffu; d3 += c;
			c = uint32_t(d3 >> 26); h3 = uint32_t(d3) & 0x3ffffffu; d4 += c;
			c = uint32_t(d4 >> 26); h4 = uint32_t(d4) & 0x3ffffffu; h0 += c * 5;
			c = h0 >> 26; h0 &= 0x3ffffffu; h1 += c;

			p_m += 16;
			p_bytes -= 16;
		}
		h[0] = h0; h[1] = h1; h[2] = h2; h[3] = h3; h[4] = h4;
	}

	void update_padded(const uint8_t *p_data, size_t p_len) {
		if (!p_data || p_len == 0) {
			return;
		}
		size_t full = p_len & ~size_t(15);
		if (full > 0) {
			blocks(p_data, full, 1u << 24);
		}
		size_t rem = p_len - full;
		if (rem > 0) {
			uint8_t tail[16] = {};
			memcpy(tail, p_data + full, rem);
			blocks(tail, 16, 1u << 24);
		}
	}

	void finalize(uint8_t r_tag[16]) {
		uint32_t h0 = h[0], h1 = h[1], h2 = h[2], h3 = h[3], h4 = h[4];
		uint32_t c;
		c = h1 >> 26; h1 &= 0x3ffffffu; h2 += c;
		c = h2 >> 26; h2 &= 0x3ffffffu; h3 += c;
		c = h3 >> 26; h3 &= 0x3ffffffu; h4 += c;
		c = h4 >> 26; h4 &= 0x3ffffffu; h0 += c * 5;
		c = h0 >> 26; h0 &= 0x3ffffffu; h1 += c;

		uint32_t g0 = h0 + 5; c = g0 >> 26; g0 &= 0x3ffffffu;
		uint32_t g1 = h1 + c; c = g1 >> 26; g1 &= 0x3ffffffu;
		uint32_t g2 = h2 + c; c = g2 >> 26; g2 &= 0x3ffffffu;
		uint32_t g3 = h3 + c; c = g3 >> 26; g3 &= 0x3ffffffu;
		uint32_t g4 = h4 + c - (1u << 26);

		// 通过算术借位掩码恒定时间选择模规约结果以消除时序侧信道
		uint32_t mask = (g4 >> 31) - 1;
		g0 &= mask; g1 &= mask; g2 &= mask; g3 &= mask; g4 &= mask;
		mask = ~mask;
		h0 = (h0 & mask) | g0;
		h1 = (h1 & mask) | g1;
		h2 = (h2 & mask) | g2;
		h3 = (h3 & mask) | g3;
		h4 = (h4 & mask) | g4;

		uint64_t f0 = uint64_t(h0 | (h1 << 26)) + pad[0];
		uint64_t f1 = uint64_t((h1 >> 6) | (h2 << 20)) + pad[1] + (f0 >> 32);
		uint64_t f2 = uint64_t((h2 >> 12) | (h3 << 14)) + pad[2] + (f1 >> 32);
		uint64_t f3 = uint64_t((h3 >> 18) | (h4 << 8)) + pad[3] + (f2 >> 32);

		store_le32(r_tag + 0, uint32_t(f0));
		store_le32(r_tag + 4, uint32_t(f1));
		store_le32(r_tag + 8, uint32_t(f2));
		store_le32(r_tag + 12, uint32_t(f3));
		secure_zero(this, sizeof(*this));
	}
};

inline void compute_poly1305_aead_tag(
		const uint8_t p_otk[32],
		const uint8_t *p_aad, size_t p_aad_len,
		const uint8_t *p_cipher, size_t p_cipher_len,
		uint8_t r_tag[16]) {
	Poly1305State poly;
	poly.init(p_otk);
	poly.update_padded(p_aad, p_aad_len);
	poly.update_padded(p_cipher, p_cipher_len);

	uint8_t lengths[16];
	store_le64(lengths + 0, uint64_t(p_aad_len));
	store_le64(lengths + 8, uint64_t(p_cipher_len));
	poly.blocks(lengths, 16, 1u << 24);
	poly.finalize(r_tag);
}

/// 执行 RFC 8439 标准流式加密并输出 16 字节认证标签
inline void aead_chacha20_poly1305_encrypt(
		const uint8_t p_key[32],
		const uint8_t p_nonce[12],
		const uint8_t *p_aad, size_t p_aad_len,
		const uint8_t *p_plain, size_t p_len,
		uint8_t *r_cipher,
		uint8_t r_tag[16]) {
	// 第 0 号块专用于生成一次性认证密钥，正文加密必须从第 1 号块起算以防密钥流重用
	uint8_t otk_block[64];
	chacha20_block(p_key, 0, p_nonce, otk_block);
	chacha20_xor(p_key, 1, p_nonce, p_plain, r_cipher, p_len);
	compute_poly1305_aead_tag(otk_block, p_aad, p_aad_len, r_cipher, p_len, r_tag);
	secure_zero(otk_block, sizeof(otk_block));
}

/// 恒定时间验证认证标签并在失配时通过算术掩码无分支损毁解密输出
inline uint32_t aead_chacha20_poly1305_decrypt_branchless(
		const uint8_t p_key[32],
		const uint8_t p_nonce[12],
		const uint8_t *p_aad, size_t p_aad_len,
		const uint8_t *p_cipher, size_t p_len,
		const uint8_t p_expected_tag[16],
		uint8_t *r_plain) {
	uint8_t otk_block[64];
	chacha20_block(p_key, 0, p_nonce, otk_block);

	uint8_t actual_tag[16];
	compute_poly1305_aead_tag(otk_block, p_aad, p_aad_len, p_cipher, p_len, actual_tag);

	uint32_t diff = 0;
	for (int i = 0; i < 16; ++i) {
		diff |= uint32_t(actual_tag[i] ^ p_expected_tag[i]);
	}
	// 标签失配时不提前跳转返回，而是以无分支掩码静默污染密钥流破坏解密输出
	uint32_t tamper_mask = 0u - ((diff | (0u - diff)) >> 31);
	uint8_t effective_key[32];
	for (int i = 0; i < 32; ++i) {
		effective_key[i] = p_key[i] ^ uint8_t(tamper_mask & (actual_tag[i & 15] ^ 0xA5u));
	}

	chacha20_xor(effective_key, 1, p_nonce, p_cipher, r_plain, p_len);

	secure_zero(otk_block, sizeof(otk_block));
	secure_zero(actual_tag, sizeof(actual_tag));
	secure_zero(effective_key, sizeof(effective_key));
	return diff;
}

} // namespace shield::crypto
