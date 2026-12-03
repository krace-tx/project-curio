// ==============================================================================
// 文件职责：函数入口内联 Hook 跳板检测与代码页哈希基线守卫
//
// 核心组件：
// 1. detect_x86_64_hook_prologue / detect_arm64_hook_prologue：解析目标函数入口
//    机器码，识别 0xCC 断点、JMP 相对与间接跳板、MOVABS+JMP、ARM64 B/BR/LDR+BR
//    及 BRK 调试陷阱等主流 Frida 或内联 Hook 特征。
// 2. inspect_current_arch_prologue：按当前编译架构自动分派入口检测。
// 3. PrologueBaseline：在模块首次加载时抓取核心解密与验签函数代码页 SHA-256 基线，
//    运行期周期复检是否遭到内存热补丁改写。
// ==============================================================================
#pragma once

#include "../crypto/sha2.h"
#include "../crypto/siphash_salted.h"
#include <cstddef>
#include <cstdint>
#include <cstring>

namespace shield::runtime {

/// 检测 x86_64 架构常见入口跳板指令与软件断点，返回命中特征位掩码
inline uint32_t detect_x86_64_hook_prologue(const uint8_t *p_code, size_t p_len) {
	if (!p_code || p_len == 0) {
		return 0u;
	}
	uint32_t flags = 0u;
	if (p_code[0] == 0xCCu) {
		flags |= 0x20u;
	}
	if (p_len >= 5u && p_code[0] == 0xE9u) {
		flags |= 0x01u;
	}
	if (p_len >= 6u && p_code[0] == 0xFFu && p_code[1] == 0x25u) {
		flags |= 0x02u;
	}
	if (p_len >= 6u && p_code[0] == 0x68u && p_code[5] == 0xC3u) {
		flags |= 0x10u;
	}
	if (p_len >= 12u && p_code[0] == 0x48u && p_code[1] == 0xB8u &&
			p_code[10] == 0xFFu && p_code[11] == 0xE0u) {
		flags |= 0x04u;
	}
	if (p_len >= 13u && p_code[0] == 0x49u && p_code[1] == 0xBBu &&
			p_code[10] == 0x41u && p_code[11] == 0xFFu && p_code[12] == 0xE3u) {
		flags |= 0x08u;
	}
	return flags;
}

/// 检测 ARM64 架构常见入口分支跳板、IP 寄存器跳转与断点指令，返回命中特征位掩码
inline uint32_t detect_arm64_hook_prologue(const uint8_t *p_code, size_t p_len) {
	if (!p_code || p_len < 4u) {
		return 0u;
	}
	uint32_t flags = 0u;
	uint32_t w0 = crypto::load_le32(p_code);
	if ((w0 & 0xFC000000u) == 0x14000000u) {
		flags |= 0x100u;
	}
	if ((w0 & 0xFFE0001Fu) == 0xD4200000u) {
		flags |= 0x200u;
	}
	if (p_len >= 8u) {
		uint32_t w1 = crypto::load_le32(p_code + 4u);
		if ((w0 & 0xFF00001Eu) == 0x58000010u && (w1 & 0xFFFFFFDFu) == 0xD61F0200u) {
			flags |= 0x400u;
		}
	}
	return flags;
}

/// 联合扫描 x86_64 与 ARM64 常见入口篡改跳板特征，供离线纯逻辑单元测试直接调用
inline uint32_t detect_inline_hook_prologue(const uint8_t *p_code, size_t p_len) {
	return detect_x86_64_hook_prologue(p_code, p_len) | detect_arm64_hook_prologue(p_code, p_len);
}

/// 按当前编译目标架构检查实机函数入口前 16 字节是否遭到内联跳板或断点覆写
inline uint32_t inspect_current_arch_prologue(const void *p_fn_addr) {
#if defined(__EMSCRIPTEN__)
	(void)p_fn_addr;
	return 0u;
#else
	if (!p_fn_addr) {
		return 0u;
	}
	uint8_t buf[16] = {};
	memcpy(buf, p_fn_addr, sizeof(buf));
#if defined(__x86_64__) || defined(_M_X64)
	return detect_x86_64_hook_prologue(buf, sizeof(buf));
#elif defined(__aarch64__) || defined(_M_ARM64)
	return detect_arm64_hook_prologue(buf, sizeof(buf));
#else
	return 0u;
#endif
#endif
}

/// 目标函数入口前 16 字节 SHA-256 基线守卫，用于在运行期探测代码页是否发生事后改写
struct PrologueBaseline {
	uint8_t digest[32] = {};
	bool captured = false;

	/// 采集任意字节缓冲区摘要作为校验基准
	void capture_buffer(const uint8_t *p_buf, size_t p_len) {
		if (!p_buf || p_len == 0) {
			captured = false;
			memset(digest, 0, sizeof(digest));
			return;
		}
		crypto::sha256(p_buf, p_len, digest);
		captured = true;
	}

	/// 按恒定时间比对输入缓冲区是否仍与已采集基线一致
	bool verify_buffer(const uint8_t *p_buf, size_t p_len) const {
		if (!captured) {
			return true;
		}
		if (!p_buf || p_len == 0) {
			return false;
		}
		uint8_t cur[32];
		crypto::sha256(p_buf, p_len, cur);
		uint32_t diff = 0u;
		for (int i = 0; i < 32; ++i) {
			diff |= uint32_t(cur[i] ^ digest[i]);
		}
		crypto::secure_zero(cur, sizeof(cur));
		return diff == 0u;
	}

	/// 采集当前平台可执行函数入口前 16 字节基线
	void capture_function(const void *p_fn_addr) {
#if defined(__EMSCRIPTEN__)
		(void)p_fn_addr;
		captured = false;
#else
		if (!p_fn_addr) {
			captured = false;
			return;
		}
		uint8_t buf[16] = {};
		memcpy(buf, p_fn_addr, sizeof(buf));
		capture_buffer(buf, sizeof(buf));
		crypto::secure_zero(buf, sizeof(buf));
#endif
	}

	/// 核验可执行函数入口前 16 字节是否仍与基线一致
	bool verify_function(const void *p_fn_addr) const {
#if defined(__EMSCRIPTEN__)
		(void)p_fn_addr;
		return true;
#else
		if (!captured) {
			return true;
		}
		if (!p_fn_addr) {
			return false;
		}
		uint8_t buf[16] = {};
		memcpy(buf, p_fn_addr, sizeof(buf));
		bool ok = verify_buffer(buf, sizeof(buf));
		crypto::secure_zero(buf, sizeof(buf));
		return ok;
#endif
	}
};

} // namespace shield::runtime
