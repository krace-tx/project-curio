// 模块 C++ 类零侵入自注册接口。
// 定位：为所有垂直模块 ext/ 目录中的 GDCLASS 提供统一自注册宏，业务新增类时无需修改插件内 register_types.cpp。
// 核心流程：动态库加载阶段静态对象构造 -> 触发 register_class_factory 写入回调表 -> SCENE 阶段由 register_types.cpp 统一执行 ClassDB 注册。
// 依赖边界：归属 addons/godot_cpp_ext/cpp 通用底座，仅依赖官方 godot-cpp 的 class_db.hpp。
#pragma once

#include <godot_cpp/core/class_db.hpp>

namespace ext {

// 无参类注册回调函数指针类型，由 GODOT_EXT_CLASS 宏展开生成并交由入口统一调用。
using RegisterClassFn = void (*)();

// 将单个模块类的注册回调压入全局注册列表，供扩展初始化阶段统一执行。
// 参数 p_fn：指向类注册动作的函数指针，为空时自动忽略。
void register_class_factory(RegisterClassFn p_fn);

// 静态期自动登记辅助结构，借由全局静态变量构造时机在动态库载入后立刻完成回调登记。
struct ClassRegistrar {
	// 构造时即登记目标类的注册回调。
	// 参数 p_fn：目标类对应的无参注册函数指针。
	explicit ClassRegistrar(RegisterClassFn p_fn) {
		register_class_factory(p_fn);
	}
};

} // namespace ext

// 在模块 ext/*.cpp 文件末尾声明本宏即可自动将 ClassName 注册进 Godot ClassDB。
// 前提：源文件须直接参与共享库链接，否则未被引用的静态构造器可能被归档链接器裁切。
#define GODOT_EXT_CLASS(ClassName) \
	static ::ext::ClassRegistrar _godot_ext_reg_##ClassName( \
		+[]() { GDREGISTER_CLASS(ClassName); } \
	);
