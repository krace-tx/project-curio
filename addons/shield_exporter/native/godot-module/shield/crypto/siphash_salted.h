// ==============================================================================
// 文件职责：虚拟资源路径规范化与带盐 SipHash-2-4 哈希路由原语
//
// 核心组件：
// 1. siphash24：纯头文件内联的 128 位密钥 64 位输出 SipHash-2-4 伪随机函数，抵抗
//    哈希碰撞构造攻击。
// 2. canonicalize_virtual_path：统一路径分隔符、补齐 res:// 前缀并折叠冗余斜杠，
//    保证打包期与运行期路径散列完全一致。
// 3. hash_virtual_path：结合单次构建专属盐值 k0/k1 计算 64 位虚拟路径摘要，使
//    加密归档索引表不保存任何明文文件名或目录结构。
// ==============================================================================
#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <string_view>

namespace shield::crypto {

inline uint64_t load_le64_unaligned(const uint8_t *p) {
	return uint64_t(p[0]) |
			(uint64_t(p[1]) << 8) |
			(uint64_t(p[2]) << 16) |
			(uint64_t(p[3]) << 24) |
			(uint64_t(p[4]) << 32) |
			(uint64_t(p[5]) << 40) |
			(uint64_t(p[6]) << 48) |
			(uint64_t(p[7]) << 56);
}

inline uint64_t rotl64(uint64_t x, int b) {
	return (x << b) | (x >> (64 - b));
}

inline void sip_round(uint64_t &v0, uint64_t &v1, uint64_t &v2, uint64_t &v3) {
	v0 += v1;
	v1 = rotl64(v1, 13);
	v1 ^= v0;
	v0 = rotl64(v0, 32);
	v2 += v3;
	v3 = rotl64(v3, 16);
	v3 ^= v2;
	v0 += v3;
	v3 = rotl64(v3, 21);
	v3 ^= v0;
	v2 += v1;
	v1 = rotl64(v1, 17);
	v1 ^= v2;
	v2 = rotl64(v2, 32);
}

/// 使用 128 位密钥执行标准 SipHash-2-4 消息散列
inline uint64_t siphash24(const uint8_t *p_in, size_t p_inlen, uint64_t p_k0, uint64_t p_k1) {
	uint64_t v0 = 0x736f6d6570736575ULL ^ p_k0;
	uint64_t v1 = 0x646f72616e646f6dULL ^ p_k1;
	uint64_t v2 = 0x6c7967656e657261ULL ^ p_k0;
	uint64_t v3 = 0x7465646279746573ULL ^ p_k1;

	const uint8_t *end = p_in + (p_inlen - (p_inlen % 8));
	const int left = int(p_inlen & 7);
	// 最高字节编码原始输入长度以阻断变长零填充前缀碰撞
	uint64_t b = uint64_t(p_inlen) << 56;

	for (; p_in != end; p_in += 8) {
		uint64_t m = load_le64_unaligned(p_in);
		v3 ^= m;
		sip_round(v0, v1, v2, v3);
		sip_round(v0, v1, v2, v3);
		v0 ^= m;
	}

	switch (left) {
		case 7: b |= uint64_t(p_in[6]) << 48; [[fallthrough]];
		case 6: b |= uint64_t(p_in[5]) << 40; [[fallthrough]];
		case 5: b |= uint64_t(p_in[4]) << 32; [[fallthrough]];
		case 4: b |= uint64_t(p_in[3]) << 24; [[fallthrough]];
		case 3: b |= uint64_t(p_in[2]) << 16; [[fallthrough]];
		case 2: b |= uint64_t(p_in[1]) << 8; [[fallthrough]];
		case 1: b |= uint64_t(p_in[0]); break;
		case 0: break;
	}

	v3 ^= b;
	sip_round(v0, v1, v2, v3);
	sip_round(v0, v1, v2, v3);
	v0 ^= b;
	v2 ^= 0xff;
	sip_round(v0, v1, v2, v3);
	sip_round(v0, v1, v2, v3);
	sip_round(v0, v1, v2, v3);
	sip_round(v0, v1, v2, v3);
	return v0 ^ v1 ^ v2 ^ v3;
}

/// 统一路径分隔符并补齐标准前缀后生成规范虚拟路径
inline std::string canonicalize_virtual_path(std::string_view p_raw) {
	// 消除跨平台斜杠差异与多余前缀以确保打包端和运行端散列一致
	std::string cleaned;
	cleaned.reserve(p_raw.size() + 6);

	std::string_view body = p_raw;
	if (body.rfind("res://", 0) == 0) {
		body.remove_prefix(6);
	}
	while (!body.empty() && (body.front() == '/' || body.front() == '\\')) {
		body.remove_prefix(1);
	}

	cleaned.append("res://");
	bool prev_slash = false;
	for (char ch : body) {
		char norm = (ch == '\\') ? '/' : ch;
		if (norm == '/') {
			if (!prev_slash) {
				cleaned.push_back('/');
				prev_slash = true;
			}
		} else {
			cleaned.push_back(norm);
			prev_slash = false;
		}
	}
	return cleaned;
}

/// 对规范化后的虚拟路径计算单次构建专属带盐 64 位散列指纹
inline uint64_t hash_virtual_path(std::string_view p_path, uint64_t p_salt_k0, uint64_t p_salt_k1) {
	std::string canonical = canonicalize_virtual_path(p_path);
	return siphash24(reinterpret_cast<const uint8_t *>(canonical.data()), canonical.size(), p_salt_k0, p_salt_k1);
}

} // namespace shield::crypto
