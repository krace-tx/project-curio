// ==============================================================================
// 文件职责：SHA-2 哈希族、密钥派生基础原语与防优化敏感内存擦除
//
// 核心组件：
// 1. secure_zero：结合 volatile 写入与 std::atomic_signal_fence 内存栅栏，跨平台
//    阻断编译器死存储消除优化，确保明文页缓冲、密钥材料与解码串退出作用域即清零。
// 2. Sha256Ctx / sha256 与 Sha512Ctx / sha512：纯头文件自包含哈希上下文，服务于
//    Merkle 树校验、Ed25519 运算及代码页基线指纹。
// 3. hmac_sha256 / hkdf_sha256：标准消息认证与密钥扩展原语，支撑索引密钥与单页
//    解密密钥的分层派生。
// ==============================================================================
#pragma once

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <cstring>

namespace shield::crypto {

/// 防编译器优化的敏感内存区强制清零原语
inline void secure_zero(void *p_ptr, size_t p_len) {
	if (!p_ptr || p_len == 0) {
		return;
	}
	volatile uint8_t *vp = static_cast<volatile uint8_t *>(p_ptr);
	for (size_t i = 0; i < p_len; ++i) {
		vp[i] = 0;
	}
	// 标准原子信号栅栏跨 MSVC、Clang、NDK 与 WebAssembly 阻止死存储消除优化
	std::atomic_signal_fence(std::memory_order_seq_cst);
}

inline uint32_t load_be32(const uint8_t *p) {
	return (uint32_t(p[0]) << 24) | (uint32_t(p[1]) << 16) | (uint32_t(p[2]) << 8) | uint32_t(p[3]);
}

inline uint64_t load_be64(const uint8_t *p) {
	return (uint64_t(load_be32(p)) << 32) | uint64_t(load_be32(p + 4));
}

inline void store_be32(uint8_t *p, uint32_t v) {
	p[0] = uint8_t(v >> 24);
	p[1] = uint8_t(v >> 16);
	p[2] = uint8_t(v >> 8);
	p[3] = uint8_t(v);
}

inline void store_be64(uint8_t *p, uint64_t v) {
	store_be32(p, uint32_t(v >> 32));
	store_be32(p + 4, uint32_t(v));
}

inline uint32_t rotr32(uint32_t x, uint32_t n) {
	return (x >> n) | (x << (32 - n));
}

inline uint64_t rotr64(uint64_t x, uint32_t n) {
	return (x >> n) | (x << (64 - n));
}

struct Sha256Ctx {
	uint32_t state[8];
	uint64_t total_len;
	uint8_t buffer[64];
	size_t buffer_len;

	void init() {
		state[0] = 0x6a09e667u;
		state[1] = 0xbb67ae85u;
		state[2] = 0x3c6ef372u;
		state[3] = 0xa54ff53au;
		state[4] = 0x510e527fu;
		state[5] = 0x9b05688cu;
		state[6] = 0x1f83d9abu;
		state[7] = 0x5be0cd19u;
		total_len = 0;
		buffer_len = 0;
	}

	void compress(const uint8_t block[64]) {
		static constexpr uint32_t K[64] = {
			0x428a2f98u, 0x71374491u, 0xb5c0fbcfu, 0xe9b5dba5u, 0x3956c25bu, 0x59f111f1u, 0x923f82a4u, 0xab1c5ed5u,
			0xd807aa98u, 0x12835b01u, 0x243185beu, 0x550c7dc3u, 0x72be5d74u, 0x80deb1feu, 0x9bdc06a7u, 0xc19bf174u,
			0xe49b69c1u, 0xefbe4786u, 0x0fc19dc6u, 0x240ca1ccu, 0x2de92c6fu, 0x4a7484aau, 0x5cb0a9dcu, 0x76f988dau,
			0x983e5152u, 0xa831c66du, 0xb00327c8u, 0xbf597fc7u, 0xc6e00bf3u, 0xd5a79147u, 0x06ca6351u, 0x14292967u,
			0x27b70a85u, 0x2e1b2138u, 0x4d2c6dfcu, 0x53380d13u, 0x650a7354u, 0x766a0abbu, 0x81c2c92eu, 0x92722c85u,
			0xa2bfe8a1u, 0xa81a664bu, 0xc24b8b70u, 0xc76c51a3u, 0xd192e819u, 0xd6990624u, 0xf40e3585u, 0x106aa070u,
			0x19a4c116u, 0x1e376c08u, 0x2748774cu, 0x34b0bcb5u, 0x391c0cb3u, 0x4ed8aa4au, 0x5b9cca4fu, 0x682e6ff3u,
			0x748f82eeu, 0x78a5636fu, 0x84c87814u, 0x8cc70208u, 0x90befffau, 0xa4506cebu, 0xbef9a3f7u, 0xc67178f2u
		};
		uint32_t w[64];
		for (int i = 0; i < 16; ++i) {
			w[i] = load_be32(block + i * 4);
		}
		for (int i = 16; i < 64; ++i) {
			uint32_t s0 = rotr32(w[i - 15], 7) ^ rotr32(w[i - 15], 18) ^ (w[i - 15] >> 3);
			uint32_t s1 = rotr32(w[i - 2], 17) ^ rotr32(w[i - 2], 19) ^ (w[i - 2] >> 10);
			w[i] = w[i - 16] + s0 + w[i - 7] + s1;
		}
		uint32_t a = state[0], b = state[1], c = state[2], d = state[3];
		uint32_t e = state[4], f = state[5], g = state[6], h = state[7];
		for (int i = 0; i < 64; ++i) {
			uint32_t s1 = rotr32(e, 6) ^ rotr32(e, 11) ^ rotr32(e, 25);
			uint32_t ch = (e & f) ^ (~e & g);
			uint32_t t1 = h + s1 + ch + K[i] + w[i];
			uint32_t s0 = rotr32(a, 2) ^ rotr32(a, 13) ^ rotr32(a, 22);
			uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
			uint32_t t2 = s0 + maj;
			h = g;
			g = f;
			f = e;
			e = d + t1;
			d = c;
			c = b;
			b = a;
			a = t1 + t2;
		}
		state[0] += a;
		state[1] += b;
		state[2] += c;
		state[3] += d;
		state[4] += e;
		state[5] += f;
		state[6] += g;
		state[7] += h;
		secure_zero(w, sizeof(w));
	}

	void update(const uint8_t *p_data, size_t p_len) {
		if (!p_data || p_len == 0) {
			return;
		}
		total_len += p_len;
		if (buffer_len > 0) {
			size_t take = 64 - buffer_len;
			if (take > p_len) {
				take = p_len;
			}
			memcpy(buffer + buffer_len, p_data, take);
			buffer_len += take;
			p_data += take;
			p_len -= take;
			if (buffer_len == 64) {
				compress(buffer);
				buffer_len = 0;
			}
		}
		while (p_len >= 64) {
			compress(p_data);
			p_data += 64;
			p_len -= 64;
		}
		if (p_len > 0) {
			memcpy(buffer, p_data, p_len);
			buffer_len = p_len;
		}
	}

	void finalize(uint8_t r_digest[32]) {
		// 必须在写入填充字节前快照原始消息位长以免计入补位长度
		uint64_t bit_len = total_len * 8;
		buffer[buffer_len++] = 0x80u;
		if (buffer_len > 56) {
			memset(buffer + buffer_len, 0, 64 - buffer_len);
			compress(buffer);
			buffer_len = 0;
		}
		memset(buffer + buffer_len, 0, 56 - buffer_len);
		store_be64(buffer + 56, bit_len);
		compress(buffer);
		for (int i = 0; i < 8; ++i) {
			store_be32(r_digest + i * 4, state[i]);
		}
		secure_zero(this, sizeof(*this));
	}
};

/// 计算任意字节序列的 32 字节 SHA-256 摘要
inline void sha256(const uint8_t *p_data, size_t p_len, uint8_t r_digest[32]) {
	Sha256Ctx ctx;
	ctx.init();
	ctx.update(p_data, p_len);
	ctx.finalize(r_digest);
}

/// 计算基于 SHA-256 的 32 字节密钥散列消息认证码
inline void hmac_sha256(const uint8_t *p_key, size_t p_key_len, const uint8_t *p_data, size_t p_data_len, uint8_t r_mac[32]) {
	uint8_t k_block[64] = {};
	if (p_key_len > 64) {
		sha256(p_key, p_key_len, k_block);
	} else if (p_key_len > 0) {
		memcpy(k_block, p_key, p_key_len);
	}
	uint8_t ipad[64], opad[64];
	for (int i = 0; i < 64; ++i) {
		ipad[i] = k_block[i] ^ 0x36u;
		opad[i] = k_block[i] ^ 0x5cu;
	}
	uint8_t inner[32];
	Sha256Ctx ctx;
	ctx.init();
	ctx.update(ipad, 64);
	ctx.update(p_data, p_data_len);
	ctx.finalize(inner);

	ctx.init();
	ctx.update(opad, 64);
	ctx.update(inner, 32);
	ctx.finalize(r_mac);

	secure_zero(k_block, sizeof(k_block));
	secure_zero(ipad, sizeof(ipad));
	secure_zero(opad, sizeof(opad));
	secure_zero(inner, sizeof(inner));
}

/// 依据 RFC 5869 执行提取与扩展两阶段密钥派生
inline void hkdf_sha256(
		const uint8_t *p_salt, size_t p_salt_len,
		const uint8_t *p_ikm, size_t p_ikm_len,
		const uint8_t *p_info, size_t p_info_len,
		uint8_t *r_okm, size_t p_okm_len) {
	// 空盐值回退为全零块以严格满足 RFC 5869 提取阶段边界要求
	uint8_t zero_salt[32] = {};
	uint8_t prk[32];
	hmac_sha256(p_salt ? p_salt : zero_salt, p_salt ? p_salt_len : 32, p_ikm, p_ikm_len, prk);

	uint8_t ipad[64], opad[64];
	for (int i = 0; i < 32; ++i) {
		ipad[i] = prk[i] ^ 0x36u;
		opad[i] = prk[i] ^ 0x5cu;
	}
	memset(ipad + 32, 0x36, 32);
	memset(opad + 32, 0x5c, 32);

	uint8_t t[32];
	size_t t_len = 0;
	size_t generated = 0;
	uint8_t counter = 1;
	while (generated < p_okm_len) {
		Sha256Ctx inner;
		inner.init();
		inner.update(ipad, 64);
		inner.update(t, t_len);
		inner.update(p_info, p_info_len);
		inner.update(&counter, 1);
		uint8_t step_inner[32];
		inner.finalize(step_inner);

		Sha256Ctx outer;
		outer.init();
		outer.update(opad, 64);
		outer.update(step_inner, 32);
		outer.finalize(t);
		t_len = 32;

		size_t copy_len = p_okm_len - generated;
		if (copy_len > 32) {
			copy_len = 32;
		}
		memcpy(r_okm + generated, t, copy_len);
		generated += copy_len;
		++counter;
		secure_zero(step_inner, sizeof(step_inner));
	}
	secure_zero(ipad, sizeof(ipad));
	secure_zero(opad, sizeof(opad));
	secure_zero(prk, sizeof(prk));
	secure_zero(t, sizeof(t));
}

struct Sha512Ctx {
	uint64_t state[8];
	uint64_t total_lo;
	uint64_t total_hi;
	uint8_t buffer[128];
	size_t buffer_len;

	void init() {
		state[0] = 0x6a09e667f3bcc908ULL;
		state[1] = 0xbb67ae8584caa73bULL;
		state[2] = 0x3c6ef372fe94f82bULL;
		state[3] = 0xa54ff53a5f1d36f1ULL;
		state[4] = 0x510e527fade682d1ULL;
		state[5] = 0x9b05688c2b3e6c1fULL;
		state[6] = 0x1f83d9abfb41bd6bULL;
		state[7] = 0x5be0cd19137e2179ULL;
		total_lo = 0;
		total_hi = 0;
		buffer_len = 0;
	}

	void compress(const uint8_t block[128]) {
		static constexpr uint64_t K[80] = {
			0x428a2f98d728ae22ULL, 0x7137449123ef65cdULL, 0xb5c0fbcfec4d3b2fULL, 0xe9b5dba58189dbbcULL,
			0x3956c25bf348b538ULL, 0x59f111f1b605d019ULL, 0x923f82a4af194f9bULL, 0xab1c5ed5da6d8118ULL,
			0xd807aa98a3030242ULL, 0x12835b0145706fbeULL, 0x243185be4ee4b28cULL, 0x550c7dc3d5ffb4e2ULL,
			0x72be5d74f27b896fULL, 0x80deb1fe3b1696b1ULL, 0x9bdc06a725c71235ULL, 0xc19bf174cf692694ULL,
			0xe49b69c19ef14ad2ULL, 0xefbe4786384f25e3ULL, 0x0fc19dc68b8cd5b5ULL, 0x240ca1cc77ac9c65ULL,
			0x2de92c6f592b0275ULL, 0x4a7484aa6ea6e483ULL, 0x5cb0a9dcbd41fbd4ULL, 0x76f988da831153b5ULL,
			0x983e5152ee66dfabULL, 0xa831c66d2db43210ULL, 0xb00327c898fb213fULL, 0xbf597fc7beef0ee4ULL,
			0xc6e00bf33da88fc2ULL, 0xd5a79147930aa725ULL, 0x06ca6351e003826fULL, 0x142929670a0e6e70ULL,
			0x27b70a8546d22ffcULL, 0x2e1b21385c26c926ULL, 0x4d2c6dfc5ac42aedULL, 0x53380d139d95b3dfULL,
			0x650a73548baf63deULL, 0x766a0abb3c77b2a8ULL, 0x81c2c92e47edaee6ULL, 0x92722c851482353bULL,
			0xa2bfe8a14cf10364ULL, 0xa81a664bbc423001ULL, 0xc24b8b70d0f89791ULL, 0xc76c51a30654be30ULL,
			0xd192e819d6ef5218ULL, 0xd69906245565a910ULL, 0xf40e35855771202aULL, 0x106aa07032bbd1b8ULL,
			0x19a4c116b8d2d0c8ULL, 0x1e376c085141ab53ULL, 0x2748774cdf8eeb99ULL, 0x34b0bcb5e19b48a8ULL,
			0x391c0cb3c5c95a63ULL, 0x4ed8aa4ae3418acbULL, 0x5b9cca4f7763e373ULL, 0x682e6ff3d6b2b8a3ULL,
			0x748f82ee5defb2fcULL, 0x78a5636f43172f60ULL, 0x84c87814a1f0ab72ULL, 0x8cc702081a6439ecULL,
			0x90befffa23631e28ULL, 0xa4506cebde82bde9ULL, 0xbef9a3f7b2c67915ULL, 0xc67178f2e372532bULL,
			0xca273eceea26619cULL, 0xd186b8c721c0c207ULL, 0xeada7dd6cde0eb1eULL, 0xf57d4f7fee6ed178ULL,
			0x06f067aa72176fbaULL, 0x0a637dc5a2c898a6ULL, 0x113f9804bef90daeULL, 0x1b710b35131c471bULL,
			0x28db77f523047d84ULL, 0x32caab7b40c72493ULL, 0x3c9ebe0a15c9bebcULL, 0x431d67c49c100d4cULL,
			0x4cc5d4becb3e42b6ULL, 0x597f299cfc657e2aULL, 0x5fcb6fab3ad6faecULL, 0x6c44198c4a475817ULL
		};
		uint64_t w[80];
		for (int i = 0; i < 16; ++i) {
			w[i] = load_be64(block + i * 8);
		}
		for (int i = 16; i < 80; ++i) {
			uint64_t s0 = rotr64(w[i - 15], 1) ^ rotr64(w[i - 15], 8) ^ (w[i - 15] >> 7);
			uint64_t s1 = rotr64(w[i - 2], 19) ^ rotr64(w[i - 2], 61) ^ (w[i - 2] >> 6);
			w[i] = w[i - 16] + s0 + w[i - 7] + s1;
		}
		uint64_t a = state[0], b = state[1], c = state[2], d = state[3];
		uint64_t e = state[4], f = state[5], g = state[6], h = state[7];
		for (int i = 0; i < 80; ++i) {
			uint64_t s1 = rotr64(e, 14) ^ rotr64(e, 18) ^ rotr64(e, 41);
			uint64_t ch = (e & f) ^ (~e & g);
			uint64_t t1 = h + s1 + ch + K[i] + w[i];
			uint64_t s0 = rotr64(a, 28) ^ rotr64(a, 34) ^ rotr64(a, 39);
			uint64_t maj = (a & b) ^ (a & c) ^ (b & c);
			uint64_t t2 = s0 + maj;
			h = g;
			g = f;
			f = e;
			e = d + t1;
			d = c;
			c = b;
			b = a;
			a = t1 + t2;
		}
		state[0] += a;
		state[1] += b;
		state[2] += c;
		state[3] += d;
		state[4] += e;
		state[5] += f;
		state[6] += g;
		state[7] += h;
		secure_zero(w, sizeof(w));
	}

	void add_bits(size_t p_bytes) {
		uint64_t bits = uint64_t(p_bytes) * 8ULL;
		total_lo += bits;
		if (total_lo < bits) {
			total_hi += 1;
		}
		total_hi += uint64_t(p_bytes) >> 61;
	}

	void update(const uint8_t *p_data, size_t p_len) {
		if (!p_data || p_len == 0) {
			return;
		}
		add_bits(p_len);
		if (buffer_len > 0) {
			size_t take = 128 - buffer_len;
			if (take > p_len) {
				take = p_len;
			}
			memcpy(buffer + buffer_len, p_data, take);
			buffer_len += take;
			p_data += take;
			p_len -= take;
			if (buffer_len == 128) {
				compress(buffer);
				buffer_len = 0;
			}
		}
		while (p_len >= 128) {
			compress(p_data);
			p_data += 128;
			p_len -= 128;
		}
		if (p_len > 0) {
			memcpy(buffer, p_data, p_len);
			buffer_len = p_len;
		}
	}

	void finalize(uint8_t r_digest[64]) {
		uint64_t hi = total_hi;
		uint64_t lo = total_lo;
		buffer[buffer_len++] = 0x80u;
		if (buffer_len > 112) {
			memset(buffer + buffer_len, 0, 128 - buffer_len);
			compress(buffer);
			buffer_len = 0;
		}
		memset(buffer + buffer_len, 0, 112 - buffer_len);
		store_be64(buffer + 112, hi);
		store_be64(buffer + 120, lo);
		compress(buffer);
		for (int i = 0; i < 8; ++i) {
			store_be64(r_digest + i * 8, state[i]);
		}
		secure_zero(this, sizeof(*this));
	}
};

inline void sha512(const uint8_t *p_data, size_t p_len, uint8_t r_digest[64]) {
	Sha512Ctx ctx;
	ctx.init();
	ctx.update(p_data, p_len);
	ctx.finalize(r_digest);
}

} // namespace shield::crypto
