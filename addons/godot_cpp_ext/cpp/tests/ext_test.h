// 零第三方依赖纯 C++20 独立单元测试注册与断言头文件。
// 定位：供各模块 native/tests 测试文件自注册用例并在无异常编译模式下执行数值断言。
// 核心流程：CURIO_TEST 静态注册测试函数 -> 运行器逐条调用 -> CURIO_EXPECT_* 累加失败计数并定位源码行。
// 依赖边界：仅依赖 C++20 标准库，不依赖 godot-cpp 且兼容 -fno-exceptions 编译标志。
#pragma once

#include <cmath>
#include <cstdio>
#include <vector>

namespace ext::test {

// 单条测试执行结果上下文，记录当前用例断言失败次数。
struct TestContext {
	int failures = 0;
};

// 单个注册测试用例的签名与名称元数据。
using TestFn = void (*)(TestContext &);

struct TestCase {
	const char *name;
	TestFn fn;
};

// 返回全局自注册测试用例列表引用。
std::vector<TestCase> &registry();

// 测试用例静态自注册器。
struct Registrar {
	Registrar(const char *p_name, TestFn p_fn) {
		registry().push_back(TestCase{p_name, p_fn});
	}
};

} // namespace ext::test

#define CURIO_TEST(test_name)                                                              \
	static void curio_test_fn_##test_name(::ext::test::TestContext &_curio_ctx);           \
	static const ::ext::test::Registrar curio_test_reg_##test_name(                        \
		#test_name, &curio_test_fn_##test_name);                                           \
	static void curio_test_fn_##test_name([[maybe_unused]] ::ext::test::TestContext &_curio_ctx)

#define CURIO_EXPECT_TRUE(cond)                                                            \
	do {                                                                                   \
		if (!(cond)) {                                                                     \
			std::fprintf(stderr, "  [FAIL] %s:%d: %s\n", __FILE__, __LINE__, #cond);       \
			++_curio_ctx.failures;                                                         \
		}                                                                                  \
	} while (false)

#define CURIO_EXPECT_EQ(lhs, rhs) CURIO_EXPECT_TRUE((lhs) == (rhs))

#define CURIO_EXPECT_NEAR(lhs, rhs, eps)                                                   \
	CURIO_EXPECT_TRUE(std::fabs(static_cast<double>(lhs) - static_cast<double>(rhs)) <= static_cast<double>(eps))
