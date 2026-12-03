// 仅依赖自动生成白盒头文件与运行时安全核的攻防实测验证器，全程不读取离线私钥文件
#include "crypto/obf_str.h"
#include "runtime/shield_gateway.h"
#include "runtime/shield_vm.h"
#include "vfs/shield_pack_source.h"
#include <cstdlib>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <sstream>
#include <string>
#include <vector>

#if __has_include("generated/shield_bridge_names.gen.h")
#include "generated/shield_bridge_names.gen.h"
#define SHIELD_DEMO_HAS_BRIDGE 1
#endif

namespace {

std::string build_vm_call_prefix() {
	char cls_buf[48] = {};
	char vm_buf[48] = {};
#ifdef SHIELD_DEMO_HAS_BRIDGE
	shield::generated::decode_bridge_class(cls_buf);
	shield::generated::decode_bridge_vm_exec(vm_buf);
#else
	static constexpr auto F_CLS = SHIELD_OBF_STR("NodeCacheHub_dev", 0x91E1DA58C770B7A1ULL);
	static constexpr auto F_VM = SHIELD_OBF_STR("eval_node_dev", 0x5A17C203B1D4E893ULL);
	F_CLS.decode(cls_buf);
	F_VM.decode(vm_buf);
#endif
	std::string out = std::string(cls_buf) + "." + std::string(vm_buf) + "(0x";
	shield::crypto::secure_zero(cls_buf, sizeof(cls_buf));
	shield::crypto::secure_zero(vm_buf, sizeof(vm_buf));
	return out;
}

int cmd_dump_virtual(const std::string &p_spck, const std::string &p_vpath) {
	shield::vfs::ShieldVfsRegistry vfs;
	auto st = vfs.mount_archive(p_spck, true);
	if (st != shield::vfs::ShieldMountStatus::OK) {
		std::cerr << "挂载归档失败 status=" << uint32_t(st) << "\n";
		return 1;
	}
	auto stream = vfs.open_virtual_path(p_vpath);
	if (!stream) {
		std::cerr << "未命中虚拟路径: " << p_vpath << "\n";
		return 1;
	}
	std::string text(stream->get_length(), '\0');
	stream->read_bytes(reinterpret_cast<uint8_t *>(text.data()), text.size());
	std::cout << text;
	return 0;
}

int cmd_run_attack_drill(
		const std::string &p_base_spck,
		const std::string &p_patch1_spck,
		const std::string &p_patch2_code_hijack,
		const std::string &p_patch3_parasite) {
	shield::vfs::ShieldVfsRegistry vfs;
	if (vfs.mount_archive(p_base_spck, true) != shield::vfs::ShieldMountStatus::OK) {
		std::cerr << "底包挂载失败\n";
		return 1;
	}

	auto gd_stream = vfs.open_virtual_path("res://combat_demo.gd");
	if (!gd_stream) {
		std::cerr << "读取演示脚本失败\n";
		return 1;
	}
	std::string gd_text(gd_stream->get_length(), '\0');
	gd_stream->read_bytes(reinterpret_cast<uint8_t *>(gd_text.data()), gd_text.size());

	std::cout << "--- 包内解出的反 AI 转换后脚本 ---\n" << gd_text << "\n";

	std::string call_prefix = build_vm_call_prefix();
	std::vector<uint32_t> vm_ids;
	size_t scan = 0;
	while ((scan = gd_text.find(call_prefix, scan)) != std::string::npos) {
		vm_ids.push_back(uint32_t(std::strtoul(gd_text.c_str() + scan + call_prefix.size(), nullptr, 16)));
		scan += call_prefix.size() + 2u;
	}
	if (vm_ids.size() < 2) {
		std::cerr << "未提取到虚拟化函数标识\n";
		return 1;
	}

	auto read_vbc = [&](uint32_t fid) {
		static constexpr auto VBC_PREFIX = SHIELD_OBF_STR("res://.shield/vm/", 0xC43918D20F6A47E5ULL);
		char prefix_buf[sizeof("res://.shield/vm/")];
		VBC_PREFIX.decode(prefix_buf);
		std::ostringstream vp;
		vp << prefix_buf << std::hex << std::setw(8) << std::setfill('0') << fid << ".vbc";
		shield::crypto::secure_zero(prefix_buf, sizeof(prefix_buf));
		auto h = vfs.open_virtual_path(vp.str());
		std::vector<uint8_t> b(h ? h->get_length() : 0);
		if (h && !b.empty()) {
			h->read_bytes(b.data(), b.size());
		}
		return b;
	};

	shield::runtime::ShieldVirtualMachine vm;
	vm.set_anti_debug_enabled(false);

	auto vbc_dmg = read_vbc(vm_ids[0]);
	int64_t args[2] = { 120, 40 };
	uint32_t diff = 0;
	int64_t dmg_out = vm.execute_program(vbc_dmg.data(), vbc_dmg.size(), args, 2, &diff);
	std::cout << "[VM 实测] 输入攻击=120 护甲=40 -> 虚拟机解密运算结果=" << dmg_out << " 校验差值=" << diff << "\n";

	auto vbc_vault = read_vbc(vm_ids[1]);
	uint32_t locked_diff = 0;
	int64_t locked_val = vm.execute_program(vbc_vault.data(), vbc_vault.size(), nullptr, 0, &locked_diff);
	std::cout << "[状态锁拦截] 未走前置关卡直接调用 -> 暗桩污染输出=" << locked_val << " 校验差值=" << locked_diff << "\n";

	vm.commit_transition(0xCAFEBABEULL);
	uint32_t unlocked_diff = 0;
	int64_t unlocked_val = vm.execute_program(vbc_vault.data(), vbc_vault.size(), nullptr, 0, &unlocked_diff);
	std::cout << "[状态锁放行] 提交合法轨迹令牌后调用 -> 解锁真实数值=" << unlocked_val << " 校验差值=" << unlocked_diff << "\n";

	auto st1 = vfs.mount_archive(p_patch1_spck, false);
	auto st_replay = vfs.mount_archive(p_patch1_spck, false);
	std::cout << "[热更防回滚] 首次挂载补丁1状态=" << uint32_t(st1) << " 重复重放旧补丁状态=" << uint32_t(st_replay) << "\n";

	vfs.mount_archive(p_patch2_code_hijack, false);
	auto after_hijack = vfs.open_virtual_path("res://combat_demo.gd");
	std::string kept_code(after_hijack->get_length(), '\0');
	after_hijack->read_bytes(reinterpret_cast<uint8_t *>(kept_code.data()), kept_code.size());
	bool hijack_blocked = (kept_code.find("HACKED_BY_MITM") == std::string::npos);
	std::cout << "[脚本防覆盖] 恶意热更包强改核心脚本已被沙盒丢弃=" << (hijack_blocked ? "是" : "否") << "\n";

	vfs.mount_archive(p_patch3_parasite, false);
	auto evil_scn = vfs.open_virtual_path("res://evil_scene.tscn");
	std::vector<uint8_t> evil_bytes(evil_scn->get_length(), 0xAAu);
	evil_scn->read_bytes(evil_bytes.data(), evil_bytes.size());
	bool zeroed = true;
	for (uint8_t b : evil_bytes) {
		if (b != 0) zeroed = false;
	}
	std::cout << "[寄生脚本拦截] 夹带 OS.execute 的场景明文已被清零销毁=" << (zeroed ? "是" : "否") << "\n";

	size_t fn_pos = gd_text.find("func ");
	std::string poisoned_fn = "unknown";
	if (fn_pos != std::string::npos) {
		size_t b = fn_pos + 5;
		size_t e = b;
		while (e < gd_text.size() && gd_text[e] != '(' && gd_text[e] != ' ') ++e;
		poisoned_fn = gd_text.substr(b, e - b);
	}
	std::ofstream crash_ofs(p_base_spck + ".crash.log", std::ios::out | std::ios::trunc);
	crash_ofs << "ERROR: Division error in " << poisoned_fn
			  << " while executing vm 0x" << std::hex << std::setw(8) << std::setfill('0') << vm_ids[0] << std::dec << "\n";
	return 0;
}

} // namespace

int main(int argc, char **argv) {
	if (argc == 4 && std::string(argv[1]) == "dump") {
		return cmd_dump_virtual(argv[2], argv[3]);
	}
	if (argc == 6 && std::string(argv[1]) == "drill") {
		return cmd_run_attack_drill(argv[2], argv[3], argv[4], argv[5]);
	}
	std::cerr << "用法:\n  shield-demo dump <spck> <res_path>\n  shield-demo drill <base> <p1> <p2> <p3>\n";
	return 1;
}
