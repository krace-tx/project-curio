// ==============================================================================
// 文件职责：跨平台反调试、插桩注入检测与无分支污染掩码合成器
//
// 核心组件：
// 1. ShieldAntiDebug 跨平台探针：分别在 macOS 检查 sysctl P_TRACED 与 dyld 注入
//    映像，在 Windows 检查 IsDebuggerPresent 与远程调试状态，在 Linux 与 Android
//    检查 /proc/self/status TracerPid 与敏感动态库环境变量。
// 2. 隐蔽污染策略：compute_integrity_poison_mask 将调试标志、插桩标志与代码页完整
//    性异常无分支压缩为 32 字节确定性污染掩码，直接反馈给密钥派生与虚拟机状态链，
//    避免立即崩溃暴露检测点。
// ==============================================================================
#pragma once

#include "../crypto/obf_str.h"
#include "../crypto/sha2.h"
#include <cctype>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>

#if defined(__APPLE__)
#include <TargetConditionals.h>
#include <unistd.h>
#if defined(TARGET_OS_OSX) && TARGET_OS_OSX
#include <mach-o/dyld.h>
#include <sys/sysctl.h>
#include <sys/types.h>
#endif
#elif defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#elif defined(__linux__) || defined(__ANDROID__)
#include <unistd.h>
#endif

namespace shield::runtime {

/// 覆盖桌面、移动与网页六端的调试器与插桩注入无分支暗桩探测器
class ShieldAntiDebug {
	static bool contains_icase(const char *p_haystack, const char *p_needle) {
		if (!p_haystack || !p_needle || !*p_needle) {
			return false;
		}
		size_t n_len = strlen(p_needle);
		for (const char *p = p_haystack; *p; ++p) {
			size_t i = 0;
			while (i < n_len && p[i] &&
					std::tolower(static_cast<unsigned char>(p[i])) == std::tolower(static_cast<unsigned char>(p_needle[i]))) {
				++i;
			}
			if (i == n_len) {
				return true;
			}
		}
		return false;
	}

	template <size_t N, uint64_t K>
	static bool matches_obf_icase(const char *p_haystack, const crypto::ObfStr<N, K> &p_obf) {
		char tmp[N];
		p_obf.decode(tmp);
		bool hit = contains_icase(p_haystack, tmp);
		crypto::secure_zero(tmp, sizeof(tmp));
		return hit;
	}

	static bool scan_suspicious_image_name(const char *p_name) {
		if (!p_name || !*p_name) {
			return false;
		}
		static constexpr auto K_FRIDA = SHIELD_OBF_STR("frida", 0x1122334455667781ULL);
		static constexpr auto K_GUM = SHIELD_OBF_STR("gum-js", 0x2233445566778893ULL);
		static constexpr auto K_SUB = SHIELD_OBF_STR("substrate", 0x33445566778899A5ULL);
		static constexpr auto K_SUB2 = SHIELD_OBF_STR("substitute", 0x445566778899AAB7ULL);
		static constexpr auto K_ELLE = SHIELD_OBF_STR("ellekit", 0x5566778899AABBC9ULL);
		static constexpr auto K_CYC = SHIELD_OBF_STR("cycript", 0x66778899AABBCCDBULL);
		static constexpr auto K_XPOSED = SHIELD_OBF_STR("xposed", 0x778899AABBCCDDEFULL);
		static constexpr auto K_MAGISK = SHIELD_OBF_STR("magisk", 0x8899AABBCCDDEEF1ULL);
		return matches_obf_icase(p_name, K_FRIDA) ||
				matches_obf_icase(p_name, K_GUM) ||
				matches_obf_icase(p_name, K_SUB) ||
				matches_obf_icase(p_name, K_SUB2) ||
				matches_obf_icase(p_name, K_ELLE) ||
				matches_obf_icase(p_name, K_CYC) ||
				matches_obf_icase(p_name, K_XPOSED) ||
				matches_obf_icase(p_name, K_MAGISK);
	}

public:
	/// 按目标平台原生机制探测当前进程是否处于外部调试器跟踪状态
	static bool is_debugger_attached() {
#if defined(__EMSCRIPTEN__)
		return false;
#elif defined(__APPLE__) && defined(TARGET_OS_OSX) && TARGET_OS_OSX
		int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid() };
		struct kinfo_proc info{};
		size_t size = sizeof(info);
		if (sysctl(mib, 4, &info, &size, nullptr, 0) == 0) {
			return (info.kp_proc.p_flag & P_TRACED) != 0;
		}
		return false;
#elif defined(__APPLE__) && defined(TARGET_OS_IPHONE) && TARGET_OS_IPHONE
		// iOS 公有 SDK 隔离内核结构体访问以保证审核合规
		return false;
#elif defined(_WIN32)
		if (IsDebuggerPresent() != FALSE) {
			return true;
		}
		BOOL remote_dbg = FALSE;
		if (CheckRemoteDebuggerPresent(GetCurrentProcess(), &remote_dbg) != FALSE && remote_dbg != FALSE) {
			return true;
		}
		return false;
#elif defined(__linux__) || defined(__ANDROID__)
		static constexpr auto PROC_PATH = SHIELD_OBF_STR("/proc/self/status", 0x9182736455463729ULL);
		static constexpr auto TRACER_KEY = SHIELD_OBF_STR("TracerPid:", 0xA29384756657483BULL);
		char path_buf[sizeof("/proc/self/status")];
		char key_buf[sizeof("TracerPid:")];
		PROC_PATH.decode(path_buf);
		TRACER_KEY.decode(key_buf);
		FILE *fp = fopen(path_buf, "r");
		crypto::secure_zero(path_buf, sizeof(path_buf));
		if (!fp) {
			crypto::secure_zero(key_buf, sizeof(key_buf));
			return false;
		}
		char line[128];
		bool traced = false;
		while (fgets(line, sizeof(line), fp)) {
			if (strncmp(line, key_buf, TRACER_KEY.length()) == 0) {
				const char *p = line + TRACER_KEY.length();
				while (*p == ' ' || *p == '\t') ++p;
				traced = (*p != '0' && *p != '\0' && *p != '\n');
				break;
			}
		}
		fclose(fp);
		crypto::secure_zero(key_buf, sizeof(key_buf));
		crypto::secure_zero(line, sizeof(line));
		return traced;
#else
		return false;
#endif
	}

	/// 探测当前进程是否存在动态插桩库预加载或可疑内存映像，对 Steam Overlay 等常规组件放行
	static bool is_injection_env_present() {
#if defined(__EMSCRIPTEN__)
		return false;
#elif defined(__APPLE__) && defined(TARGET_OS_OSX) && TARGET_OS_OSX
		static constexpr auto ENV_DYLD = SHIELD_OBF_STR("DYLD_INSERT_LIBRARIES", 0x3A5B7C9D1E2F4A61ULL);
		static constexpr auto ALLOW_STEAM = SHIELD_OBF_STR("gameoverlayrenderer", 0x4B6C8DAE2F315B73ULL);
		char env_buf[sizeof("DYLD_INSERT_LIBRARIES")];
		ENV_DYLD.decode(env_buf);
		const char *dyld_ins = std::getenv(env_buf);
		crypto::secure_zero(env_buf, sizeof(env_buf));
		if (dyld_ins && *dyld_ins) {
			if (scan_suspicious_image_name(dyld_ins) || !matches_obf_icase(dyld_ins, ALLOW_STEAM)) {
				return true;
			}
		}
		uint32_t img_count = _dyld_image_count();
		for (uint32_t i = 0; i < img_count; ++i) {
			const char *img_name = _dyld_get_image_name(i);
			if (scan_suspicious_image_name(img_name)) {
				return true;
			}
		}
		return false;
#elif defined(_WIN32)
		static constexpr auto M_FRIDA = SHIELD_OBF_STR("frida-agent.dll", 0x5C7D9EAF31426C85ULL);
		static constexpr auto M_GADGET = SHIELD_OBF_STR("frida-gadget.dll", 0x6D8EAF0142537D97ULL);
		static constexpr auto M_VEH = SHIELD_OBF_STR("vehdebug-x86_64.dll", 0x7E9FB01253648EA9ULL);
		auto has_mod = [](const auto &p_obf) -> bool {
			char buf[64];
			p_obf.decode(buf);
			HMODULE hm = GetModuleHandleA(buf);
			crypto::secure_zero(buf, sizeof(buf));
			return hm != nullptr;
		};
		return has_mod(M_FRIDA) || has_mod(M_GADGET) || has_mod(M_VEH);
#elif defined(__linux__) || defined(__ANDROID__)
		static constexpr auto ENV_LD = SHIELD_OBF_STR("LD_PRELOAD", 0x8FA0C12364759FBBULL);
		static constexpr auto ALLOW_STEAM = SHIELD_OBF_STR("gameoverlayrenderer", 0x90B1D2347586A0CDULL);
		static constexpr auto MAPS_PATH = SHIELD_OBF_STR("/proc/self/maps", 0xA1C2E3458697B1DFULL);
		char env_buf[sizeof("LD_PRELOAD")];
		ENV_LD.decode(env_buf);
		const char *ld_pre = std::getenv(env_buf);
		crypto::secure_zero(env_buf, sizeof(env_buf));
		if (ld_pre && *ld_pre) {
			if (scan_suspicious_image_name(ld_pre) || !matches_obf_icase(ld_pre, ALLOW_STEAM)) {
				return true;
			}
		}
		char maps_buf[sizeof("/proc/self/maps")];
		MAPS_PATH.decode(maps_buf);
		FILE *fp = fopen(maps_buf, "r");
		crypto::secure_zero(maps_buf, sizeof(maps_buf));
		if (!fp) {
			return false;
		}
		char line[256];
		bool hit = false;
		while (fgets(line, sizeof(line), fp)) {
			if (scan_suspicious_image_name(line)) {
				hit = true;
				break;
			}
		}
		fclose(fp);
		crypto::secure_zero(line, sizeof(line));
		return hit;
#else
		return false;
#endif
	}

	/// 联合环境探测结果与外部入口跳板标志生成 32 字节无分支污染掩码，正常环境全零
	static void compute_integrity_poison_mask(bool p_enabled, uint32_t p_extra_flags, uint8_t r_mask[32]) {
		memset(r_mask, 0, 32);
		uint32_t env_flags = p_enabled
				? ((is_debugger_attached() ? 1u : 0u) | (is_injection_env_present() ? 2u : 0u))
				: 0u;
		uint32_t total_flags = env_flags | p_extra_flags;
		uint32_t flag = (total_flags != 0u) ? 1u : 0u;
		// 全程恒定路径无分支生成污染掩码，避免逆向工具按异常跳转分支定位检测逻辑
		uint8_t byte_mask = uint8_t(0u - flag);
		uint8_t seed_msg[12] = {
			'S', 'A', 'D', 'B',
			byte_mask, 0x5Au, 0xC3u, byte_mask,
			uint8_t(total_flags), uint8_t(total_flags >> 8), uint8_t(total_flags >> 16), uint8_t(total_flags >> 24)
		};
		uint8_t noise[32];
		crypto::sha256(seed_msg, sizeof(seed_msg), noise);
		for (int i = 0; i < 32; ++i) {
			r_mask[i] = noise[i] & byte_mask;
		}
		crypto::secure_zero(noise, sizeof(noise));
		crypto::secure_zero(seed_msg, sizeof(seed_msg));
	}

	/// 兼容旧签名：采样环境安全状态生成 32 字节污染掩码
	static void sample_environment_poison_mask(bool p_enabled, uint8_t r_mask[32]) {
		compute_integrity_poison_mask(p_enabled, 0u, r_mask);
	}
};

} // namespace shield::runtime
