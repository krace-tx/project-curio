#pragma once

#include "../codegen/bridge_name_gen.h"
#include "../codegen/gateway_gen.h"
#include "../codegen/tokenizer_gen.h"
#include "../codegen/vm_isa_gen.h"
#include "../codegen/whitebox_gen.h"
#include "../config/key_store.h"
#include "../config/policy_config.h"
#include <cstdlib>
#include <filesystem>
#include <sstream>
#include <string>

namespace shield::cli {

/// 同步刷新全部多态生成头文件并驱动引擎导出模板增量重编链接
class ThinLtoTemplateLinker {
public:
	/// 一键写出白盒表、虚拟机操作码表、数字网关槽位表及词法洗牌表四个多态头文件
	static bool emit_all_polymorphic_headers(
			const ShieldKeyBundle &p_bundle,
			const ShieldPolicyConfig &p_policy,
			const std::filesystem::path &p_generated_dir,
			std::string &r_error) {
		std::filesystem::create_directories(p_generated_dir);
		if (!generate_polymorphic_cpp_header(p_bundle, (p_generated_dir / "shield_polymorphic.gen.h").string())) {
			r_error = "写出 shield_polymorphic.gen.h 失败";
			return false;
		}
		if (!generate_vm_isa_cpp_header(p_bundle, (p_generated_dir / "shield_vm_isa.gen.h").string())) {
			r_error = "写出 shield_vm_isa.gen.h 失败";
			return false;
		}
		if (!generate_gateway_cpp_header(p_bundle, p_policy.routed_methods, (p_generated_dir / "shield_gateway_slots.gen.h").string())) {
			r_error = "写出 shield_gateway_slots.gen.h 失败";
			return false;
		}
		if (!generate_tokenizer_perm_cpp_header(p_bundle, (p_generated_dir / "shield_tokenizer_perm.gen.h").string())) {
			r_error = "写出 shield_tokenizer_perm.gen.h 失败";
			return false;
		}
		if (!generate_bridge_names_cpp_header(p_bundle, (p_generated_dir / "shield_bridge_names.gen.h").string())) {
			r_error = "写出 shield_bridge_names.gen.h 失败";
			return false;
		}
		return true;
	}

	/// 将自包含安全模块同步至 Godot 引擎源码目录并调用 SCons 执行 ThinLTO 增量链接
	static bool sync_and_link_export_template(
			const std::filesystem::path &p_module_src_dir,
			const std::filesystem::path &p_godot_engine_root,
			const std::string &p_platform,
			int p_jobs,
			std::string &r_error) {
		if (!std::filesystem::exists(p_godot_engine_root / "SConstruct")) {
			r_error = "指定路径不是有效的 Godot 引擎源码根目录";
			return false;
		}
		std::filesystem::path dst_mod = p_godot_engine_root / "modules" / "shield";
		std::filesystem::create_directories(dst_mod);
		std::filesystem::copy(
				p_module_src_dir,
				dst_mod,
				std::filesystem::copy_options::recursive | std::filesystem::copy_options::overwrite_existing);

		std::ostringstream cmd;
		cmd << "scons -C \"" << p_godot_engine_root.string() << "\""
			<< " platform=" << p_platform
			<< " target=template_release lto=thin"
			<< " -j" << (p_jobs > 0 ? p_jobs : 4);
		int rc = std::system(cmd.str().c_str());
		if (rc != 0) {
			r_error = "SCons 增量编译导出模板返回非零状态码";
			return false;
		}
		return true;
	}
};

} // namespace shield::cli
