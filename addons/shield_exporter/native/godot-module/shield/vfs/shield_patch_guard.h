// ==============================================================================
// 文件职责：加密归档挂载准入策略校验、防回滚与热更内联脚本守卫
//
// 核心组件：
// 1. ShieldMountStatus：定义挂载与策略校验的标准错误码枚举，覆盖 I/O、魔数、构建号、
//    序列号回滚、Ed25519 验签及权限越界等失败场景。
// 2. ShieldPatchGuard：验证包头混淆魔数、目标 build_id、单调递增补丁序列号以及
//    96 字节头部签名的 32 字节偏差摘要，并扫描热更文本资源中的内联脚本片段，防止
//    低权限资源补丁偷渡未授权可执行代码。
// ==============================================================================
#pragma once

#include "../crypto/ed25519_verify.h"
#include "../crypto/obf_str.h"
#include "../crypto/whitebox_kdf.h"
#include "shield_format.h"
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <string_view>

namespace shield::vfs {

enum class ShieldMountStatus : uint32_t {
	OK = 0,
	ERR_IO_READ = 1,
	ERR_FORMAT_MAGIC = 2,
	ERR_BUILD_MISMATCH = 3,
	ERR_ROLLBACK_SEQUENCE = 4,
	ERR_SIGNATURE_INVALID = 5,
	ERR_INDEX_CORRUPT = 6,
	ERR_INLINE_SCRIPT_FORBIDDEN = 7,
};

/// 归档头部策略校验、防回滚门禁与外部补丁寄生脚本拦截器
class ShieldPatchGuard {
public:
	/// 向上取整计算容纳全部叶子的最小二次幂容量
	static uint32_t next_pow2_leaves(uint32_t p_leaf_count) {
		uint32_t cap = 1u;
		while (cap < p_leaf_count) {
			cap <<= 1u;
		}
		return cap;
	}

	/// 为满二叉树补齐的空闲叶子槽生成确定性占位摘要
	static void hash_empty_merkle_leaf(uint32_t p_slot, uint8_t r_hash[32]) {
		static constexpr auto EMPTY_LBL = SHIELD_OBF_STR("SHIELD_EMPTY_LEAF", 0x6C62272E07BB0142ULL);
		uint8_t buf[21];
		char lbl[sizeof("SHIELD_EMPTY_LEAF")];
		EMPTY_LBL.decode(lbl);
		memcpy(buf, lbl, EMPTY_LBL.length());
		crypto::secure_zero(lbl, sizeof(lbl));
		crypto::store_le32(buf + 17, p_slot);
		crypto::sha256(buf, sizeof(buf), r_hash);
	}

	/// 校验包头动态魔数、宿主构建号、序列号单调性及离线私钥签名并输出偏差摘要
	static ShieldMountStatus validate_header_policy(
			const ShieldArchiveHeader &p_hdr,
			const uint8_t p_raw_header[SHIELD_HEADER_TOTAL_BYTES],
			const crypto::BuildPolymorphicMaterial &p_build,
			const uint8_t p_verify_pubkey[32],
			bool p_is_base_pack,
			uint64_t p_min_allowed_sequence,
			uint8_t r_tamper_accumulator[32],
			bool p_allow_equal_sequence = false) {
		memset(r_tamper_accumulator, 0, 32);

		uint64_t expected_magic = compute_expected_magic(p_build.build_id, p_build.magic_mask);
		if (p_hdr.obfuscated_magic != expected_magic || p_hdr.format_version != SHIELD_FORMAT_VERSION) {
			crypto::store_le64(r_tamper_accumulator, p_hdr.obfuscated_magic ^ expected_magic);
			return ShieldMountStatus::ERR_FORMAT_MAGIC;
		}

		if (p_hdr.target_build_id != p_build.build_id) {
			crypto::store_le64(r_tamper_accumulator, p_hdr.target_build_id ^ p_build.build_id);
			return ShieldMountStatus::ERR_BUILD_MISMATCH;
		}

		if (p_is_base_pack) {
			if (p_hdr.patch_sequence != 0 || (p_hdr.permission_flags & SHIELD_PERM_BASE_ARCHIVE) == 0) {
				r_tamper_accumulator[0] = 0xEEu;
				return ShieldMountStatus::ERR_ROLLBACK_SEQUENCE;
			}
		} else {
			// 非底包序列号不可为 0，且不可低于历史高水位；同批次多包允许同序号但由调用方做 Merkle 去重
			bool seq_rejected = (p_hdr.patch_sequence == 0) ||
					(p_allow_equal_sequence
									? (p_hdr.patch_sequence < p_min_allowed_sequence)
									: (p_hdr.patch_sequence <= p_min_allowed_sequence));
			if (seq_rejected || (p_hdr.permission_flags & SHIELD_PERM_BASE_ARCHIVE) != 0) {
				crypto::store_le64(r_tamper_accumulator, p_hdr.patch_sequence ^ p_min_allowed_sequence);
				return ShieldMountStatus::ERR_ROLLBACK_SEQUENCE;
			}
		}

		uint32_t sig_diff = crypto::ed25519_verify_digest(
				p_verify_pubkey,
				p_raw_header,
				SHIELD_HEADER_SIGNED_BYTES,
				p_hdr.ed25519_sig,
				r_tamper_accumulator);
		if (sig_diff != 0) {
			return ShieldMountStatus::ERR_SIGNATURE_INVALID;
		}
		return ShieldMountStatus::OK;
	}

	/// 判定外部热更条目是否具备覆盖指定虚拟路径槽位的合法权限
	static bool is_override_permitted(
			const ShieldAssetRecord &p_incoming,
			bool p_target_is_base_protected_code,
			uint32_t p_patch_permissions) {
		if ((p_patch_permissions & SHIELD_PERM_BASE_ARCHIVE) != 0) {
			return true;
		}
		bool touches_code = ((p_incoming.asset_flags & SHIELD_ASSET_PROTECTED_CODE) != 0) || p_target_is_base_protected_code;
		// 默认禁止无脚本授权的热更包覆盖底包代码槽位以防运行时逻辑劫持
		if (touches_code && (p_patch_permissions & SHIELD_PERM_ALLOW_SCRIPTS) == 0) {
			return false;
		}
		return true;
	}

	/// 扫描文本场景与资源明文页，检出夹带的内联脚本与危险系统调用特征
	static bool contains_forbidden_inline_script(const uint8_t *p_plain, size_t p_len) {
		if (!p_plain || p_len == 0) {
			return false;
		}
		std::string_view view(reinterpret_cast<const char *>(p_plain), p_len);
		static constexpr std::string_view FORBIDDEN_PATTERNS[] = {
			"type=\"GDScript\"",
			"script/source",
			"GDScript.new",
			"Expression.new",
			"OS.execute",
			"load_resource_pack"
		};
		for (std::string_view pat : FORBIDDEN_PATTERNS) {
			if (view.find(pat) != std::string_view::npos) {
				return true;
			}
		}
		return false;
	}
};

} // namespace shield::vfs
