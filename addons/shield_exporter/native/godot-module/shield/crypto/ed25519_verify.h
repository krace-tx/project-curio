// ==============================================================================
// 文件职责：RFC 8032 Ed25519 非对称签名校验与无分支偏差摘要提取
//
// 核心组件：
// 1. 有限域与椭圆曲线算术：实现 GF 2^255-19 域元素运算、扩展扭曲爱德华兹点加与
//    标量乘、模阶 L 归约及规范标量校验，防止签名延展性攻击。
// 2. ed25519_public_from_seed / ed25519_sign：供离线构建工具生成密钥对与包头签名。
// 3. ed25519_verify_digest / ed25519_verify：校验 64 字节签名并输出 32 字节偏差
//    摘要，验签失败时将非零偏差直接注入后续白盒密钥派生链路以触发静默解密污染。
// ==============================================================================
#pragma once

#include "sha2.h"
#include <cstddef>
#include <cstdint>
#include <cstring>

namespace shield::crypto {

namespace ed25519_detail {

using Fe = int64_t[16];

struct ExtPoint {
	Fe x;
	Fe y;
	Fe z;
	Fe t;
};

static constexpr Fe D_CONST = {
	0x78a3, 0x1359, 0x4dca, 0x75eb, 0xd8ab, 0x4141, 0x0a4d, 0x0070,
	0xe898, 0x7779, 0x4079, 0x8cc7, 0xfe73, 0x2b6f, 0x6cee, 0x5203
};

static constexpr Fe D2_CONST = {
	0xf159, 0x26b2, 0x9b94, 0xebd6, 0xb156, 0x8283, 0x149a, 0x00e0,
	0xd130, 0xeef3, 0x80f2, 0x198e, 0xfce7, 0x56df, 0xd9dc, 0x2406
};

static constexpr Fe BASE_X = {
	0xd51a, 0x8f25, 0x2d60, 0xc956, 0xa7b2, 0x9525, 0xc760, 0x692c,
	0xdc5c, 0xfdd6, 0xe231, 0xc0a4, 0x53fe, 0xcd6e, 0x36d3, 0x2169
};

static constexpr Fe BASE_Y = {
	0x6658, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666,
	0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666
};

static constexpr Fe SQRT_M1 = {
	0xa0b0, 0x4a0e, 0x1b27, 0xc4ee, 0xe478, 0xad2f, 0x1806, 0x2f43,
	0xd7a7, 0x3dfb, 0x0099, 0x2b4d, 0xdf0b, 0x4fc1, 0x2480, 0x2b83
};

static constexpr int64_t ORDER_L[32] = {
	0xed, 0xd3, 0xf5, 0x5c, 0x1a, 0x63, 0x12, 0x58,
	0xd6, 0x9c, 0xf7, 0xa2, 0xde, 0xf9, 0xde, 0x14,
	0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x10
};

inline void fe_zero(Fe o) {
	memset(o, 0, sizeof(Fe));
}

inline void fe_one(Fe o) {
	fe_zero(o);
	o[0] = 1;
}

inline void fe_copy(Fe o, const Fe a) {
	memcpy(o, a, sizeof(Fe));
}

inline void fe_carry(Fe o) {
	for (int i = 0; i < 16; ++i) {
		o[i] += (1LL << 16);
		int64_t c = o[i] >> 16;
		o[(i + 1) * (i < 15)] += c - 1 + 37 * (c - 1) * (i == 15);
		o[i] -= c << 16;
	}
}

inline void fe_cswap(Fe p, Fe q, int b) {
	int64_t mask = ~(int64_t(b) - 1);
	for (int i = 0; i < 16; ++i) {
		int64_t t = mask & (p[i] ^ q[i]);
		p[i] ^= t;
		q[i] ^= t;
	}
}

inline void fe_add(Fe o, const Fe a, const Fe b) {
	for (int i = 0; i < 16; ++i) {
		o[i] = a[i] + b[i];
	}
}

inline void fe_sub(Fe o, const Fe a, const Fe b) {
	for (int i = 0; i < 16; ++i) {
		o[i] = a[i] - b[i];
	}
}

inline void fe_mul(Fe o, const Fe a, const Fe b) {
	int64_t t[31] = {};
	for (int i = 0; i < 16; ++i) {
		for (int j = 0; j < 16; ++j) {
			t[i + j] += a[i] * b[j];
		}
	}
	for (int i = 0; i < 15; ++i) {
		t[i] += 38 * t[i + 16];
	}
	for (int i = 0; i < 16; ++i) {
		o[i] = t[i];
	}
	fe_carry(o);
	fe_carry(o);
}

inline void fe_sq(Fe o, const Fe a) {
	fe_mul(o, a, a);
}

inline void fe_inv(Fe o, const Fe a) {
	// 采用费马小定理固定幂次链求逆以避免扩展欧几里得分支泄露时序
	Fe c;
	fe_copy(c, a);
	for (int i = 253; i >= 0; --i) {
		fe_sq(c, c);
		if (i != 2 && i != 4) {
			fe_mul(c, c, a);
		}
	}
	fe_copy(o, c);
}

inline void fe_pow2523(Fe o, const Fe a) {
	Fe c;
	fe_copy(c, a);
	for (int i = 250; i >= 0; --i) {
		fe_sq(c, c);
		if (i != 1) {
			fe_mul(c, c, a);
		}
	}
	fe_copy(o, c);
}

inline void fe_pack(uint8_t o[32], const Fe n) {
	Fe m, t;
	fe_copy(t, n);
	fe_carry(t);
	fe_carry(t);
	fe_carry(t);
	for (int j = 0; j < 2; ++j) {
		m[0] = t[0] - 0xffed;
		for (int i = 1; i < 15; ++i) {
			m[i] = t[i] - 0xffff - ((m[i - 1] >> 16) & 1);
			m[i - 1] &= 0xffff;
		}
		m[15] = t[15] - 0x7fff - ((m[14] >> 16) & 1);
		int b = int((m[15] >> 16) & 1);
		m[14] &= 0xffff;
		fe_cswap(t, m, 1 - b);
	}
	for (int i = 0; i < 16; ++i) {
		o[2 * i] = uint8_t(t[i] & 0xff);
		o[2 * i + 1] = uint8_t(t[i] >> 8);
	}
}

inline void fe_unpack(Fe o, const uint8_t n[32]) {
	for (int i = 0; i < 16; ++i) {
		o[i] = int64_t(n[2 * i]) + (int64_t(n[2 * i + 1]) << 8);
	}
	o[15] &= 0x7fff;
}

inline int fe_neq(const Fe a, const Fe b) {
	uint8_t pa[32], pb[32];
	fe_pack(pa, a);
	fe_pack(pb, b);
	uint32_t d = 0;
	for (int i = 0; i < 32; ++i) {
		d |= uint32_t(pa[i] ^ pb[i]);
	}
	return d != 0 ? 1 : 0;
}

inline uint8_t fe_parity(const Fe a) {
	uint8_t p[32];
	fe_pack(p, a);
	return p[0] & 1u;
}

inline void pt_neutral(ExtPoint &r) {
	fe_zero(r.x);
	fe_one(r.y);
	fe_one(r.z);
	fe_zero(r.t);
}

inline void pt_cswap(ExtPoint &p, ExtPoint &q, int b) {
	fe_cswap(p.x, q.x, b);
	fe_cswap(p.y, q.y, b);
	fe_cswap(p.z, q.z, b);
	fe_cswap(p.t, q.t, b);
}

inline void pt_add(ExtPoint &r, const ExtPoint &p, const ExtPoint &q) {
	Fe a, b, c, d, e, f, g, h, t1, t2;
	fe_sub(t1, p.y, p.x);
	fe_sub(t2, q.y, q.x);
	fe_mul(a, t1, t2);

	fe_add(t1, p.y, p.x);
	fe_add(t2, q.y, q.x);
	fe_mul(b, t1, t2);

	fe_mul(t1, p.t, q.t);
	fe_mul(c, t1, D2_CONST);

	fe_mul(t1, p.z, q.z);
	fe_add(d, t1, t1);

	fe_sub(e, b, a);
	fe_sub(f, d, c);
	fe_add(g, d, c);
	fe_add(h, b, a);

	fe_mul(r.x, e, f);
	fe_mul(r.y, g, h);
	fe_mul(r.t, e, h);
	fe_mul(r.z, f, g);
}

inline void pt_scalarmult(ExtPoint &r, const ExtPoint &p, const uint8_t s[32]) {
	// 固定 256 轮蒙哥马利阶梯配合无分支条件交换以抵抗侧信道分析
	ExtPoint q = p;
	pt_neutral(r);
	for (int i = 255; i >= 0; --i) {
		int bit = (s[i >> 3] >> (i & 7)) & 1;
		pt_cswap(r, q, bit);
		pt_add(q, r, q);
		pt_add(r, r, r);
		pt_cswap(r, q, bit);
	}
}

inline void pt_scalarmult_base(ExtPoint &r, const uint8_t s[32]) {
	ExtPoint b;
	fe_copy(b.x, BASE_X);
	fe_copy(b.y, BASE_Y);
	fe_one(b.z);
	fe_mul(b.t, BASE_X, BASE_Y);
	pt_scalarmult(r, b, s);
}

inline void pt_pack(uint8_t r[32], const ExtPoint &p) {
	Fe zi, tx, ty;
	fe_inv(zi, p.z);
	fe_mul(tx, p.x, zi);
	fe_mul(ty, p.y, zi);
	fe_pack(r, ty);
	r[31] ^= uint8_t(fe_parity(tx) << 7);
}

inline bool pt_unpack_neg(ExtPoint &r, const uint8_t p[32]) {
	Fe num, den, den2, den4, den6, chk, zero_fe, one_fe;
	fe_zero(zero_fe);
	fe_one(one_fe);

	fe_one(r.z);
	fe_unpack(r.y, p);
	fe_sq(num, r.y);
	fe_mul(den, num, D_CONST);
	fe_sub(num, num, r.z);
	fe_add(den, den, r.z);

	fe_sq(den2, den);
	fe_sq(den4, den2);
	fe_mul(den6, den4, den2);
	fe_mul(chk, den6, den);
	fe_mul(r.x, chk, num);
	fe_pow2523(r.x, r.x);
	fe_mul(r.x, r.x, num);
	fe_mul(r.x, r.x, den);
	fe_mul(r.x, r.x, den2);

	fe_sq(chk, r.x);
	fe_mul(chk, chk, den);
	if (fe_neq(chk, num)) {
		fe_mul(r.x, r.x, SQRT_M1);
	}
	fe_sq(chk, r.x);
	fe_mul(chk, chk, den);
	if (fe_neq(chk, num)) {
		return false;
	}

	uint8_t want_sign = p[31] >> 7;
	if (!fe_neq(r.x, zero_fe) && want_sign == 1) {
		return false;
	}
	// 取反横坐标构造负点以满足群验证恒等式 S*B - k*A == R
	if (fe_parity(r.x) == want_sign) {
		fe_sub(r.x, zero_fe, r.x);
	}
	fe_mul(r.t, r.x, r.y);
	return true;
}

inline void reduce_mod_l(uint8_t r[32], int64_t x[64]) {
	for (int i = 63; i >= 32; --i) {
		int64_t carry = 0;
		for (int j = i - 32, k = i - 12; j < k; ++j) {
			x[j] += carry - 16 * x[i] * ORDER_L[j - (i - 32)];
			carry = (x[j] + 128) >> 8;
			x[j] -= carry * 256;
		}
		x[i - 12] += carry;
		x[i] = 0;
	}
	int64_t carry = 0;
	for (int j = 0; j < 32; ++j) {
		x[j] += carry - (x[31] >> 4) * ORDER_L[j];
		carry = x[j] >> 8;
		x[j] &= 255;
	}
	for (int j = 0; j < 32; ++j) {
		x[j] -= carry * ORDER_L[j];
	}
	for (int i = 0; i < 32; ++i) {
		x[i + 1] += x[i] >> 8;
		r[i] = uint8_t(x[i] & 255);
	}
}

inline bool scalar_is_canonical(const uint8_t s[32]) {
	// 拒绝大于等于群阶 L 的非规范标量以阻断签名可延展性伪造
	uint8_t c = 0;
	uint8_t n = 1;
	for (int i = 31; i >= 0; --i) {
		c |= uint8_t(n & ((s[i] - uint8_t(ORDER_L[i])) >> 8));
		n &= uint8_t(((s[i] ^ uint8_t(ORDER_L[i])) - 1) >> 8);
	}
	return c != 0;
}

} // namespace ed25519_detail

/// 由 32 字节私钥种子生成压缩编码验证公钥
inline void ed25519_public_from_seed(const uint8_t p_seed[32], uint8_t r_public_key[32]) {
	uint8_t d[64];
	sha512(p_seed, 32, d);
	d[0] &= 248;
	d[31] &= 127;
	d[31] |= 64;

	ed25519_detail::ExtPoint a;
	ed25519_detail::pt_scalarmult_base(a, d);
	ed25519_detail::pt_pack(r_public_key, a);
	secure_zero(d, sizeof(d));
}

/// 使用私钥种子与公钥对消息生成确定性 64 字节数字签名
inline void ed25519_sign(
		const uint8_t p_seed[32],
		const uint8_t p_public_key[32],
		const uint8_t *p_msg, size_t p_msg_len,
		uint8_t r_sig[64]) {
	uint8_t d[64];
	sha512(p_seed, 32, d);
	d[0] &= 248;
	d[31] &= 127;
	d[31] |= 64;

	uint8_t nonce_hash[64];
	Sha512Ctx hctx;
	hctx.init();
	hctx.update(d + 32, 32);
	hctx.update(p_msg, p_msg_len);
	hctx.finalize(nonce_hash);

	int64_t x[64];
	for (int i = 0; i < 64; ++i) {
		x[i] = nonce_hash[i];
	}
	uint8_t r_scalar[32];
	ed25519_detail::reduce_mod_l(r_scalar, x);

	ed25519_detail::ExtPoint r_pt;
	ed25519_detail::pt_scalarmult_base(r_pt, r_scalar);
	ed25519_detail::pt_pack(r_sig, r_pt);

	uint8_t hram_hash[64];
	hctx.init();
	hctx.update(r_sig, 32);
	hctx.update(p_public_key, 32);
	hctx.update(p_msg, p_msg_len);
	hctx.finalize(hram_hash);

	for (int i = 0; i < 64; ++i) {
		x[i] = hram_hash[i];
	}
	uint8_t k_scalar[32];
	ed25519_detail::reduce_mod_l(k_scalar, x);

	memset(x, 0, sizeof(x));
	for (int i = 0; i < 32; ++i) {
		x[i] = r_scalar[i];
	}
	for (int i = 0; i < 32; ++i) {
		for (int j = 0; j < 32; ++j) {
			x[i + j] += int64_t(k_scalar[i]) * int64_t(d[j]);
		}
	}
	ed25519_detail::reduce_mod_l(r_sig + 32, x);

	secure_zero(d, sizeof(d));
	secure_zero(nonce_hash, sizeof(nonce_hash));
	secure_zero(r_scalar, sizeof(r_scalar));
	secure_zero(k_scalar, sizeof(k_scalar));
	secure_zero(x, sizeof(x));
}

/// 校验数字签名有效性并将点坐标比对差值写入 32 字节偏差摘要供暗桩耦合使用
inline uint32_t ed25519_verify_digest(
		const uint8_t p_public_key[32],
		const uint8_t *p_msg, size_t p_msg_len,
		const uint8_t p_sig[64],
		uint8_t r_tamper_digest[32]) {
	if (!ed25519_detail::scalar_is_canonical(p_sig + 32)) {
		sha256(p_sig, 64, r_tamper_digest);
		r_tamper_digest[0] |= 1u;
		return 1u;
	}

	ed25519_detail::ExtPoint neg_a;
	if (!ed25519_detail::pt_unpack_neg(neg_a, p_public_key)) {
		sha256(p_public_key, 32, r_tamper_digest);
		r_tamper_digest[0] |= 1u;
		return 1u;
	}

	uint8_t hram_hash[64];
	Sha512Ctx hctx;
	hctx.init();
	hctx.update(p_sig, 32);
	hctx.update(p_public_key, 32);
	hctx.update(p_msg, p_msg_len);
	hctx.finalize(hram_hash);

	int64_t x[64];
	for (int i = 0; i < 64; ++i) {
		x[i] = hram_hash[i];
	}
	uint8_t k_scalar[32];
	ed25519_detail::reduce_mod_l(k_scalar, x);

	ed25519_detail::ExtPoint sb, ka, r_calc;
	ed25519_detail::pt_scalarmult_base(sb, p_sig + 32);
	ed25519_detail::pt_scalarmult(ka, neg_a, k_scalar);
	ed25519_detail::pt_add(r_calc, sb, ka);

	uint8_t r_packed[32];
	ed25519_detail::pt_pack(r_packed, r_calc);

	uint32_t diff = 0;
	for (int i = 0; i < 32; ++i) {
		uint8_t d = r_packed[i] ^ p_sig[i];
		r_tamper_digest[i] = d;
		diff |= uint32_t(d);
	}
	secure_zero(x, sizeof(x));
	secure_zero(k_scalar, sizeof(k_scalar));
	return diff;
}

inline bool ed25519_verify(const uint8_t p_public_key[32], const uint8_t *p_msg, size_t p_msg_len, const uint8_t p_sig[64]) {
	uint8_t digest[32];
	return ed25519_verify_digest(p_public_key, p_msg, p_msg_len, p_sig, digest) == 0;
}

} // namespace shield::crypto
