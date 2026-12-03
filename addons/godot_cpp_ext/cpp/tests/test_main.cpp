// 纯 C++20 独立单元测试主入口与核心底座自检用例。
// 定位：汇总执行全仓 native/tests 下的自注册测试，支持零编辑器启动毫秒级验证核心数值与算法。
// 核心流程：遍历注册表顺序执行用例 -> 汇总通过与失败数量 -> 返回标准进程退出码。
// 依赖边界：仅链接 curio_native_core 静态库与 C++ 标准库，零 godot-cpp 依赖。
#include "ext_core.h"
#include "ext_test.h"
#include <limits>

namespace ext::test {

std::vector<TestCase> &registry() {
	static std::vector<TestCase> cases;
	return cases;
}

} // namespace ext::test

CURIO_TEST(core_anchor_and_finite_guards) {
	CURIO_EXPECT_EQ(ext::core::core_abi_version(), 1);
	CURIO_EXPECT_NEAR(ext::core::sanitize_finite(3.5f, 0.0f), 3.5f, 1e-6f);
	CURIO_EXPECT_NEAR(ext::core::sanitize_finite(std::numeric_limits<float>::quiet_NaN(), 1.0f), 1.0f, 1e-6f);
	CURIO_EXPECT_NEAR(ext::core::clamp_finite(12.0f, 0.0f, 5.0f), 5.0f, 1e-6f);
}

int main() {
	const auto &cases = ext::test::registry();
	int failed_cases = 0;
	for (const ext::test::TestCase &tc : cases) {
		ext::test::TestContext ctx;
		tc.fn(ctx);
		if (ctx.failures > 0) {
			++failed_cases;
			std::fprintf(stderr, "[FAIL] %s: %d assertion failure(s)\n", tc.name, ctx.failures);
		}
	}
	std::printf("[curio_native_tests] Executed %zu case(s), failed=%d\n", cases.size(), failed_cases);
	return failed_cases == 0 ? 0 : 1;
}
