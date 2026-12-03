// ==============================================================================
// 文件职责：编译期只读段字符串异或混淆与栈内瞬时解码原语
//
// 核心组件：
// 1. ObfStr 模板结构体：通过 constexpr 构造函数在编译期以每串独立 64 位密钥与黄金
//    比例扰动流对字面量逐字节异或加密，使最终二进制只读段不残留明文特征串。
// 2. decode：运行期将密文按字节还原到调用方局部栈缓冲，配合 secure_zero 用完即焚。
// 3. SHIELD_OBF_STR 宏：便捷包装字符串长度推导与编译期常量构造，保护协议标签、
//    环境变量名与桥接标识符。
// ==============================================================================
#pragma once

#include "sha2.h"
#include <cstddef>
#include <cstdint>

namespace shield::crypto {

/// 基于编译期密钥流的只读段字符串异或混淆容器，避免核心特征字面量明文落入二进制数据段
template <size_t N, uint64_t Key>
struct ObfStr {
	uint8_t enc[N]{};

	/// 计算第 i 字节的异或掩码字节
	static constexpr uint8_t mask_byte(uint64_t p_key, size_t p_idx) {
		uint64_t mixed = p_key ^ (uint64_t(p_idx) * 0x9E3779B97F4A7C15ULL);
		return uint8_t((mixed >> ((p_idx & 7u) * 8u)) ^ ((p_idx * 0x5Du + 0x37u) & 0xFFu));
	}

	constexpr explicit ObfStr(const char (&p_lit)[N]) {
		for (size_t i = 0; i < N; ++i) {
			enc[i] = uint8_t(p_lit[i]) ^ mask_byte(Key, i);
		}
	}

	/// 返回不含末尾零终止符的有效字符长度
	constexpr size_t length() const { return N > 0 ? (N - 1u) : 0u; }

	/// 通过易失密钥读取在调用方栈缓冲逐字节还原明文并补零结尾，使用后须立即调用 secure_zero 擦除
	void decode(char *r_dst) const {
		if (!r_dst || N == 0) {
			return;
		}
		volatile uint64_t rt_key = Key;
		volatile uint8_t *v_dst = reinterpret_cast<volatile uint8_t *>(r_dst);
		const volatile uint8_t *v_enc = enc;
		for (size_t i = 0; i < N; ++i) {
			uint64_t mixed = rt_key ^ (uint64_t(i) * 0x9E3779B97F4A7C15ULL);
			uint8_t k = uint8_t((mixed >> ((i & 7u) * 8u)) ^ ((i * 0x5Du + 0x37u) & 0xFFu));
			v_dst[i] = uint8_t(v_enc[i] ^ k);
		}
		v_dst[N - 1u] = 0u;
		std::atomic_signal_fence(std::memory_order_seq_cst);
	}
};

} // namespace shield::crypto

#define SHIELD_OBF_STR(p_lit, p_key) \
	(::shield::crypto::ObfStr<sizeof(p_lit), uint64_t(p_key)>(p_lit))
