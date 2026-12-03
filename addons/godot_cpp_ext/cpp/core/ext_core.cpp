// 纯 C++20 核心静态库常驻编译锚点实现。
// 定位：确保 curio_native_core 静态库在任意业务空模板态下均具备有效目标符号。
// 核心流程：导出 core_abi_version 符号供桥接层与独立单测程序链接核验。
// 依赖边界：仅依赖同目录 ext_core.h，零引擎头文件依赖。
#include "ext_core.h"

namespace ext::core {

// 返回纯 C++ 核心静态库 ABI 版本号。
int32_t core_abi_version() noexcept {
	return CORE_ABI_VERSION;
}

} // namespace ext::core
