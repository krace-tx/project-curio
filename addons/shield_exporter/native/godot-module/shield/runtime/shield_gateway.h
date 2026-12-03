// ==============================================================================
// 文件职责：高敏引擎 API 数字槽位签名路由与调用令牌校验网关
//
// 核心机制：
// 1. 绑定 shield_gateway_slots.gen.h 生成的构建级槽位表与令牌解析函数，将脚本层对
//    敏感系统方法的明文符号调用替换为不透明的 32 位混淆令牌与数字槽位下标。
// 2. ShieldGateway：负责按槽位注册原生处理器、校验调用令牌合法性与方法哈希签名，
//    并在触发完整性异常时配合污染状态阻断非法调用或伪造反射探测。
// ==============================================================================
#pragma once

#include "../crypto/siphash_salted.h"
#include "../crypto/whitebox_kdf.h"
#include <cstdint>
#include <functional>
#include <string>
#include <unordered_map>
#include <vector>

#if __has_include("../generated/shield_gateway_slots.gen.h")
#include "../generated/shield_gateway_slots.gen.h"
#define SHIELD_HAS_GENERATED_GATEWAY 1
#endif

namespace shield::runtime {

#ifndef SHIELD_HAS_GENERATED_GATEWAY
namespace gateway_fallback {
static constexpr size_t GATEWAY_SLOT_COUNT = 1u;
static constexpr uint64_t GATEWAY_METHOD_HASHES[1] = { 0ULL };
inline int32_t resolve_gateway_slot(uint32_t) { return -1; }
} // namespace gateway_fallback
#endif

/// 无符号整数令牌至原生方法处理器的解耦分发网关
class ShieldGateway {
public:
	using NativeSlotHandler = std::function<int64_t(void *, const std::vector<int64_t> &)>;

private:
	std::unordered_map<uint64_t, NativeSlotHandler> hash_handlers;

public:
	/// 按方法名计算同盐散列并绑定原生回调处理器，消除运行期方法字符串留存
	void bind_method_handler(std::string_view p_method_name, NativeSlotHandler p_handler) {
		auto mat = crypto::BuildPolymorphicMaterial::load_embedded();
		uint64_t mh = crypto::siphash24(
				reinterpret_cast<const uint8_t *>(p_method_name.data()),
				p_method_name.size(),
				mat.sip_k0,
				mat.sip_k1);
		hash_handlers[mh] = std::move(p_handler);
	}

	/// 校验脚本传入的 32 位混淆令牌并按散列槽位触发对应原生处理器
	bool invoke_slot(uint32_t p_call_token, void *p_target, const std::vector<int64_t> &p_args, int64_t &r_ret) const {
#ifdef SHIELD_HAS_GENERATED_GATEWAY
		int32_t slot = shield::generated::resolve_gateway_slot(p_call_token);
		if (slot < 0 || size_t(slot) >= shield::generated::GATEWAY_SLOT_COUNT) {
			return false;
		}
		uint64_t mh = shield::generated::GATEWAY_METHOD_HASHES[slot];
#else
		int32_t slot = gateway_fallback::resolve_gateway_slot(p_call_token);
		if (slot < 0) {
			return false;
		}
		uint64_t mh = gateway_fallback::GATEWAY_METHOD_HASHES[slot];
#endif
		auto it = hash_handlers.find(mh);
		if (it == hash_handlers.end()) {
			return false;
		}
		r_ret = it->second(p_target, p_args);
		return true;
	}
};

} // namespace shield::runtime
