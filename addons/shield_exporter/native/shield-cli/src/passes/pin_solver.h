#pragma once

#include <sstream>
#include <string>
#include <string_view>
#include <unordered_map>
#include <unordered_set>

namespace shield::cli {

/// 符号被固定保留的单一权威原因分类
enum class PinReason : uint8_t {
	ENGINE_API = 0,
	EXPORT_OR_RPC = 1,
	SCENE_REF = 2,
	AUTOLOAD = 3,
	STRING_REFLECTION = 4,
	SERIALIZED_VAR = 5,
	CROSS_PACK_ABI = 6,
	MANIFEST_KEEP = 7,
	USER_KEEP = 8,
	POLICY_KEEP = 9,
	GATEWAY_METHOD = 10,
	CLASS_OR_ENUM = 11,
	BRIDGE_INTERNAL = 12,
};

/// 统一边界固化器，收敛全部保留判定并记录每个符号的保留原因
class PinSolver {
	std::unordered_map<std::string, PinReason> _pinned;

public:
	void clear() {
		_pinned.clear();
	}

	void pin(const std::string &p_symbol, PinReason p_reason) {
		if (p_symbol.empty()) {
			return;
		}
		if (_pinned.find(p_symbol) == _pinned.end()) {
			_pinned.emplace(p_symbol, p_reason);
		}
	}

	void pin_view(std::string_view p_symbol, PinReason p_reason) {
		if (p_symbol.empty()) {
			return;
		}
		std::string key(p_symbol);
		if (_pinned.find(key) == _pinned.end()) {
			_pinned.emplace(std::move(key), p_reason);
		}
	}

	bool is_pinned(const std::string &p_symbol) const {
		return _pinned.find(p_symbol) != _pinned.end();
	}

	size_t size() const {
		return _pinned.size();
	}

	size_t count_by_reason(PinReason p_reason) const {
		size_t n = 0u;
		for (const auto &kv : _pinned) {
			if (kv.second == p_reason) {
				++n;
			}
		}
		return n;
	}

	void export_to_set(std::unordered_set<std::string> &r_out) const {
		for (const auto &kv : _pinned) {
			r_out.insert(kv.first);
		}
	}

	std::string format_summary() const {
		std::ostringstream oss;
		oss << "total=" << _pinned.size()
			<< " autoload=" << count_by_reason(PinReason::AUTOLOAD)
			<< " scene=" << count_by_reason(PinReason::SCENE_REF)
			<< " serialized=" << count_by_reason(PinReason::SERIALIZED_VAR)
			<< " abi=" << count_by_reason(PinReason::CROSS_PACK_ABI)
			<< " manifest=" << count_by_reason(PinReason::MANIFEST_KEEP)
			<< " user=" << count_by_reason(PinReason::USER_KEEP);
		return oss.str();
	}
};

} // namespace shield::cli
