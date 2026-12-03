// 官方 godot-cpp 扩展动态库统一导出入口与模块自注册分发实现。
// 定位：作为整个原生动态库唯一对外可见的 C 符号入口，在 SCENE 阶段注册 GodotCppExt 探针类与所有模块 ext/ 自注册类。
// 核心流程：引擎加载动态库调用 godot_cpp_ext_library_init -> 绑定初始化与反初始化回调 -> SCENE 阶段遍历注册全部 GDCLASS。
// 依赖边界：归属 addons/godot_cpp_ext/cpp 通用底座，严禁直接包含或耦合任何业务模块头文件。
#include "ext_registry.h"
#include <gdextension_interface.h>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/defs.hpp>
#include <godot_cpp/godot.hpp>
#include <vector>

namespace ext {

namespace {

// 延迟构造的局部静态注册表容器，规避多编译单元跨文件静态初始化次序未定义问题。
// 返回：全局唯一的类注册回调列表引用。
std::vector<RegisterClassFn> &registrars() {
	static std::vector<RegisterClassFn> list;
	return list;
}

} // namespace

// 登记由模块 ext/*.cpp 经 GODOT_EXT_CLASS 宏提交的类注册回调。
// 参数 p_fn：目标类无参注册函数指针，为空时跳过。
void register_class_factory(RegisterClassFn p_fn) {
	if (p_fn != nullptr) {
		registrars().push_back(p_fn);
	}
}

} // namespace ext

// 常驻扩展运行态探针类，确保即使发版剥离全部测试类后，启动期仍可通过 ClassDB 验证本动态库已成功挂载。
class GodotCppExt : public godot::RefCounted {
	GDCLASS(GodotCppExt, godot::RefCounted)

protected:
	// 向 Godot ClassDB 绑定静态探针方法。
	static void _bind_methods() {
		godot::ClassDB::bind_static_method("GodotCppExt", godot::D_METHOD("is_loaded"), &GodotCppExt::is_loaded);
	}

public:
	// 返回扩展运行态就绪标识，供脚本层核验动态库激活状态。
	// 返回：始终返回 true。
	static bool is_loaded() {
		return true;
	}
};

namespace {

// 引擎模块初始化回调，仅在 SCENE 级别注册探针类与全部模块自注册类。
// 参数 p_level：引擎当前所处的 GDExtension 初始化阶段。
void initialize_godot_cpp_ext(godot::ModuleInitializationLevel p_level) {
	if (p_level != godot::MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
	GDREGISTER_CLASS(GodotCppExt);
	for (ext::RegisterClassFn fn : ext::registrars()) {
		fn();
	}
}

// 引擎模块反初始化回调，在进程退出或编辑器触发 reloadable 热重载卸载旧库时调用。
// 参数 p_level：引擎当前所处的 GDExtension 卸载阶段。
void uninitialize_godot_cpp_ext(godot::ModuleInitializationLevel p_level) {
	if (p_level != godot::MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
}

} // namespace

extern "C" {

// GDExtension 动态库唯一对外导出入口，符号名必须与 godot_cpp_ext.gdextension 中的 entry_symbol 严格一致。
// 参数 p_get_proc_address：引擎提供的底层 C ABI 函数查找回调。
// 参数 p_library：当前动态库实例句柄。
// 参数 r_initialization：由 godot-cpp 填充的初始化回调与最低加载级别结构体。
// 返回：初始化绑定成功返回非零值，失败返回零。
GDExtensionBool GDE_EXPORT godot_cpp_ext_library_init(
	GDExtensionInterfaceGetProcAddress p_get_proc_address,
	const GDExtensionClassLibraryPtr p_library,
	GDExtensionInitialization *r_initialization
) {
	godot::GDExtensionBinding::InitObject init_obj(p_get_proc_address, p_library, r_initialization);
	init_obj.register_initializer(initialize_godot_cpp_ext);
	init_obj.register_terminator(uninitialize_godot_cpp_ext);
	init_obj.set_minimum_library_initialization_level(godot::MODULE_INITIALIZATION_LEVEL_SCENE);
	return init_obj.init();
}

} // extern "C"
