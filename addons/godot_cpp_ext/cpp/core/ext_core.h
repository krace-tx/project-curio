// 纯 C++20 跨模块核心数值与实体句柄原语头文件。
// 定位：为所有模块 native/core 纯算法层提供零引擎依赖的实体标识、有限浮点数清洗与核心库版本探针。
// 核心流程：定义强语义整数句柄 -> 提供编译期与运行期数值安全清洗 -> 暴露核心库 ABI 版本号。
// 依赖边界：严禁包含任何 godot-cpp 或引擎头文件，可脱离 Godot 独立编译与单元测试。
#pragma once

#include <cmath>
#include <cstdint>

namespace ext::core {

// 局内战斗与空间检索实体唯一整数句柄，替代裸节点指针传递。
using EntityId = uint32_t;

// 表示空实体或未分配槽位的保留句柄常量。
inline constexpr EntityId INVALID_ENTITY_ID = 0U;

// 核心纯 C++ 静态库契约版本号。
inline constexpr int32_t CORE_ABI_VERSION = 1;

// 过滤 NaN 与 Inf 非有限单精度浮点数，非法时返回给定安全回退值。
[[nodiscard]] inline float sanitize_finite(float p_value, float p_fallback = 0.0f) noexcept {
	return std::isfinite(p_value) ? p_value : p_fallback;
}

// 将单精度浮点数钳制在闭区间内，自动过滤非有限输入。
[[nodiscard]] inline float clamp_finite(float p_value, float p_min, float p_max) noexcept {
	const float clean = sanitize_finite(p_value, p_min);
	if (clean < p_min) {
		return p_min;
	}
	return clean > p_max ? p_max : clean;
}

// 返回纯 C++ 核心静态库当前编译生效的 ABI 版本号。
[[nodiscard]] int32_t core_abi_version() noexcept;

} // namespace ext::core
