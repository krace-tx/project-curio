// 离线多态构建与加密封包命令行总入口，串联密钥生成、多态源码产出、反 AI 混淆封包、单文件内嵌、验签与堆栈还原
#include "archive/embedder.h"
#include "archive/pack_slicer.h"
#include "archive/signer.h"
#include "codegen/whitebox_gen.h"
#include "config/key_store.h"
#include "doctor/doctor_runner.h"
#include "symbolicate/map_vault.h"
#include "template/thinlto_linker.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iostream>
#include <sstream>
#include <string>
#include <vector>

namespace {

void print_usage() {
	std::cerr
			<< "用法:\n"
			<< "  shield-cli keygen --out <keyfile> [--codegen <header_or_dir>]\n"
			<< "  shield-cli codegen --key <keyfile> --out <header_or_dir> [--policy <toml>]\n"
			<< "  shield-cli pack --key <keyfile> --in <dir> --out <archive> [--seq <n>] [--ignore-file <path>] [--allow-scripts] [--codegen <header_or_dir>]\n"
			<< "  shield-cli build --key <keyfile> --in <dir> --out <archive> --gen-dir <dir> [--policy <toml>] [--lexicons <dir>] [--map-out <map>] [--seq <n>] [--godot-src <dir> --platform <p>]\n"
			<< "  shield-cli slice --key <keyfile> --in <dir> --out-dir <dir> [--gen-dir <dir>] [--platform <p>] [--release-seq <n>] [--build-id <id>] [--min-force-update-build <id>] [--cdn-mirror <url>]... [--policy <toml>] [--lexicons <dir>] [--map-out <map>] [--ignore-file <path>] [--no-base] [--no-obfuscate]\n"
			<< "  shield-cli sign-manifest --key <keyfile> --in <manifest.json> --out <manifest.sig>\n"
			<< "  shield-cli verify-manifest --key <keyfile> --in <manifest.json> --sig <manifest.sig> [--packs-dir <dir>]\n"
			<< "  shield-cli verify --key <keyfile> --in <archive> [--min-seq <n>]\n"
			<< "  shield-cli audit [--in <archive>] [--key <keyfile>] [--binary <compiled_bin>]\n"
			<< "  shield-cli doctor [--project <dir>] [--key <keyfile>] [--policy <toml>] [--platform <p>] [--strict-templates] [--json] [--fingerprint-json]\n"
			<< "  shield-cli embed --key <keyfile> --exe <binary_in> --spck <archive_in> --out <binary_out>\n"
			<< "  shield-cli symbolicate --key <keyfile> --map <mapfile> --in <crash_log> [--out <restored_log>]\n";
}

/// 根据目标是单文件或目录，自动输出单一白盒头文件或全套四个多态头文件
bool emit_codegen_target(
		const shield::cli::ShieldKeyBundle &p_bundle,
		const shield::cli::ShieldPolicyConfig &p_policy,
		const std::string &p_target,
		std::string &r_error) {
	std::filesystem::path p(p_target);
	if (p.extension() == ".h" || p.extension() == ".hpp") {
		if (!shield::cli::generate_polymorphic_cpp_header(p_bundle, p_target)) {
			r_error = "写出多态白盒头文件失败";
			return false;
		}
		return true;
	}
	return shield::cli::ThinLtoTemplateLinker::emit_all_polymorphic_headers(p_bundle, p_policy, p, r_error);
}

/// 生成全新离线根密钥与签名私钥，支持原子化同步刷写引擎侧多态头文件
int cmd_keygen(const std::vector<std::string> &args) {
	std::string out_key;
	std::string out_hdr;
	for (size_t i = 0; i < args.size(); ++i) {
		if (args[i] == "--out" && i + 1 < args.size()) out_key = args[++i];
		else if (args[i] == "--codegen" && i + 1 < args.size()) out_hdr = args[++i];
	}
	if (out_key.empty()) {
		print_usage();
		return 1;
	}

	shield::cli::ShieldKeyBundle bundle;
	if (!bundle.generate_fresh() || !bundle.save_to_file(out_key)) {
		std::cerr << "密钥文件生成失败\n";
		return 1;
	}
	// 同一命令内直接落盘多态代码可避免离线密钥与引擎模块构建标识脱节
	if (!out_hdr.empty()) {
		shield::cli::ShieldPolicyConfig default_policy;
		std::string err;
		if (!emit_codegen_target(bundle, default_policy, out_hdr, err)) {
			std::cerr << err << "\n";
			return 1;
		}
	}
	auto mat = bundle.derive_polymorphic_material();
	std::cout << "keygen ok build_id=" << std::hex << mat.build_id << std::dec << "\n";
	return 0;
}

/// 基于既有离线密钥包重新导出引擎侧单文件或全目录多态头文件
int cmd_codegen(const std::vector<std::string> &args) {
	std::string key_file;
	std::string out_target;
	std::string policy_file;
	for (size_t i = 0; i < args.size(); ++i) {
		if (args[i] == "--key" && i + 1 < args.size()) key_file = args[++i];
		else if (args[i] == "--out" && i + 1 < args.size()) out_target = args[++i];
		else if (args[i] == "--policy" && i + 1 < args.size()) policy_file = args[++i];
	}
	if (key_file.empty() || out_target.empty()) {
		print_usage();
		return 1;
	}

	shield::cli::ShieldKeyBundle bundle;
	if (!bundle.load_from_file(key_file)) {
		std::cerr << "加载密钥文件失败\n";
		return 1;
	}
	shield::cli::ShieldPolicyConfig policy;
	if (!policy_file.empty()) {
		policy.load_from_toml(policy_file);
	}
	std::string err;
	if (!emit_codegen_target(bundle, policy, out_target, err)) {
		std::cerr << err << "\n";
		return 1;
	}
	std::cout << "codegen ok out=" << out_target << "\n";
	return 0;
}

/// 将输入目录直接封装为分页认证加密归档，按序列号自动隔离底包与热更权限
int cmd_pack(const std::vector<std::string> &args) {
	std::string key_file;
	std::string codegen_out;
	shield::cli::PackOptions opts;

	for (size_t i = 0; i < args.size(); ++i) {
		if (args[i] == "--key" && i + 1 < args.size()) key_file = args[++i];
		else if (args[i] == "--in" && i + 1 < args.size()) opts.input_dir = args[++i];
		else if (args[i] == "--out" && i + 1 < args.size()) opts.output_archive = args[++i];
		else if (args[i] == "--ignore-file" && i + 1 < args.size()) opts.ignore_file_path = args[++i];
		else if (args[i] == "--seq" && i + 1 < args.size()) opts.patch_sequence = std::stoull(args[++i]);
		else if (args[i] == "--allow-scripts") opts.allow_scripts_in_patch = true;
		else if (args[i] == "--allow-inline-code") opts.allow_inline_code_in_scenes = true;
		else if (args[i] == "--codegen" && i + 1 < args.size()) codegen_out = args[++i];
	}
	if (key_file.empty() || opts.input_dir.empty() || opts.output_archive.empty()) {
		print_usage();
		return 1;
	}

	shield::cli::ShieldKeyBundle bundle;
	if (!bundle.load_from_file(key_file)) {
		std::cerr << "加载密钥文件失败\n";
		return 1;
	}
	// 封包前优先刷新多态头文件以保证导出模板内嵌的构建标识与归档包头严格一致
	if (!codegen_out.empty()) {
		shield::cli::ShieldPolicyConfig default_policy;
		std::string err;
		if (!emit_codegen_target(bundle, default_policy, codegen_out, err)) {
			std::cerr << err << "\n";
			return 1;
		}
	}

	uint32_t assets = 0, pages = 0;
	shield::cli::PipelineStats stats{};
	std::string err;
	if (!shield::cli::build_and_sign_archive(bundle, opts, assets, pages, stats, err)) {
		std::cerr << "封包失败: " << err << "\n";
		return 1;
	}
	std::cout << "pack ok assets=" << assets << " pages=" << pages << " seq=" << opts.patch_sequence << "\n";
	return 0;
}

/// 一键执行多态头文件产出、反 AI 四趟变换、虚拟字节码编译、符号映射归档与可选引擎重链接
int cmd_build(const std::vector<std::string> &args) {
	std::string key_file;
	std::string gen_dir;
	std::string godot_src;
	std::string platform = "macos";
	int jobs = 4;

	shield::cli::PackOptions opts;
	opts.run_code_passes = true;

	for (size_t i = 0; i < args.size(); ++i) {
		if (args[i] == "--key" && i + 1 < args.size()) key_file = args[++i];
		else if (args[i] == "--in" && i + 1 < args.size()) opts.input_dir = args[++i];
		else if (args[i] == "--out" && i + 1 < args.size()) opts.output_archive = args[++i];
		else if (args[i] == "--gen-dir" && i + 1 < args.size()) gen_dir = args[++i];
		else if (args[i] == "--ignore-file" && i + 1 < args.size()) opts.ignore_file_path = args[++i];
		else if (args[i] == "--policy" && i + 1 < args.size()) opts.policy_file_path = args[++i];
		else if (args[i] == "--lexicons" && i + 1 < args.size()) opts.lexicon_dir = args[++i];
		else if (args[i] == "--map-out" && i + 1 < args.size()) opts.map_output_path = args[++i];
		else if (args[i] == "--seq" && i + 1 < args.size()) opts.patch_sequence = std::stoull(args[++i]);
		else if (args[i] == "--allow-scripts") opts.allow_scripts_in_patch = true;
		else if (args[i] == "--godot-src" && i + 1 < args.size()) godot_src = args[++i];
		else if (args[i] == "--platform" && i + 1 < args.size()) platform = args[++i];
		else if (args[i] == "--jobs" && i + 1 < args.size()) jobs = std::stoi(args[++i]);
	}
	if (key_file.empty() || opts.input_dir.empty() || opts.output_archive.empty() || gen_dir.empty()) {
		print_usage();
		return 1;
	}

	shield::cli::ShieldKeyBundle bundle;
	if (!bundle.load_from_file(key_file)) {
		std::cerr << "加载密钥文件失败\n";
		return 1;
	}

	shield::cli::ShieldPolicyConfig policy;
	if (!opts.policy_file_path.empty()) {
		policy.load_from_toml(opts.policy_file_path);
	}

	std::string err;
	if (!shield::cli::ThinLtoTemplateLinker::emit_all_polymorphic_headers(bundle, policy, gen_dir, err)) {
		std::cerr << "生成全套多态头文件失败: " << err << "\n";
		return 1;
	}

	uint32_t assets = 0, pages = 0;
	shield::cli::PipelineStats stats{};
	if (!shield::cli::build_and_sign_archive(bundle, opts, assets, pages, stats, err)) {
		std::cerr << "构建加密归档失败: " << err << "\n";
		return 1;
	}

	if (!godot_src.empty()) {
		std::filesystem::path module_root = std::filesystem::path(gen_dir).parent_path();
		if (!shield::cli::ThinLtoTemplateLinker::sync_and_link_export_template(module_root, godot_src, platform, jobs, err)) {
			std::cerr << "增量链接定制模板失败: " << err << "\n";
			return 1;
		}
	}

	std::cout << "build ok assets=" << assets
			  << " pages=" << pages
			  << " poisoned=" << stats.poisoned_symbols
			  << " locals=" << stats.poisoned_locals
			  << " strings=" << stats.encrypted_strings
			  << " ints=" << stats.obfuscated_ints
			  << " gateway=" << stats.gateway_rewrites
			  << " vm_funcs=" << stats.vm_functions << "\n";
	return 0;
}

/// 全工程单趟混淆并按垂直模块切片输出 base.spck、内容寻址 packs/*.spck 与签名 manifest.json/sig
int cmd_slice(const std::vector<std::string> &args) {
	std::string key_file;
	shield::cli::SliceOptions opts{};
	for (size_t i = 0; i < args.size(); ++i) {
		if (args[i] == "--key" && i + 1 < args.size()) key_file = args[++i];
		else if (args[i] == "--in" && i + 1 < args.size()) opts.input_dir = args[++i];
		else if (args[i] == "--out-dir" && i + 1 < args.size()) opts.out_dir = args[++i];
		else if (args[i] == "--gen-dir" && i + 1 < args.size()) opts.gen_dir = args[++i];
		else if (args[i] == "--ignore-file" && i + 1 < args.size()) opts.ignore_file_path = args[++i];
		else if (args[i] == "--policy" && i + 1 < args.size()) opts.policy_file_path = args[++i];
		else if (args[i] == "--lexicons" && i + 1 < args.size()) opts.lexicon_dir = args[++i];
		else if (args[i] == "--map-out" && i + 1 < args.size()) opts.map_output_path = args[++i];
		else if (args[i] == "--pin-map" && i + 1 < args.size()) opts.pin_map_path = args[++i];
		else if (args[i] == "--slice-plan" && i + 1 < args.size()) opts.slice_plan_path = args[++i];
		else if (args[i] == "--platform" && i + 1 < args.size()) opts.platform = args[++i];
		else if (args[i] == "--release-seq" && i + 1 < args.size()) opts.release_seq = std::stoull(args[++i]);
		else if (args[i] == "--build-id" && i + 1 < args.size()) opts.build_id_override = args[++i];
		else if (args[i] == "--min-force-update-build" && i + 1 < args.size()) opts.min_force_update_build = args[++i];
		else if (args[i] == "--cdn-mirror" && i + 1 < args.size()) opts.cdn_mirrors.push_back(args[++i]);
		else if (args[i] == "--only-modules" && i + 1 < args.size()) {
			std::string csv = args[++i];
			std::stringstream ss(csv);
			std::string item;
			while (std::getline(ss, item, ',')) {
				while (!item.empty() && std::isspace(static_cast<unsigned char>(item.front()))) item.erase(item.begin());
				while (!item.empty() && std::isspace(static_cast<unsigned char>(item.back()))) item.pop_back();
				if (!item.empty()) opts.only_modules.insert(item);
			}
		}
		else if (args[i] == "--no-base") opts.emit_base_archive = false;
		else if (args[i] == "--no-obfuscate") opts.run_code_passes = false;
	}
	if (key_file.empty() || opts.input_dir.empty() || opts.out_dir.empty()) {
		print_usage();
		return 1;
	}

	shield::cli::ShieldKeyBundle bundle;
	if (!bundle.load_from_file(key_file)) {
		std::cerr << "加载密钥文件失败\n";
		return 1;
	}

	shield::cli::SliceReleaseSummary summary{};
	std::string err;
	if (!shield::cli::slice_and_sign_release(bundle, opts, summary, err)) {
		std::cerr << "分包切片失败: " << err << "\n";
		return 1;
	}

	std::cout << "slice ok build_id=" << summary.build_id
			  << " release_seq=" << summary.release_seq
			  << " packs=" << summary.packs.size()
			  << " poisoned=" << summary.pass_stats.poisoned_symbols
			  << " manifest=" << summary.manifest_path.string() << "\n";
	return 0;
}

/// 离线对 manifest.json 原始字节签发 64 字节 Ed25519 签名文件
int cmd_sign_manifest(const std::vector<std::string> &args) {
	std::string key_file;
	std::string in_manifest;
	std::string out_sig;
	for (size_t i = 0; i < args.size(); ++i) {
		if (args[i] == "--key" && i + 1 < args.size()) key_file = args[++i];
		else if (args[i] == "--in" && i + 1 < args.size()) in_manifest = args[++i];
		else if (args[i] == "--out" && i + 1 < args.size()) out_sig = args[++i];
	}
	if (key_file.empty() || in_manifest.empty() || out_sig.empty()) {
		print_usage();
		return 1;
	}
	shield::cli::ShieldKeyBundle bundle;
	if (!bundle.load_from_file(key_file)) {
		std::cerr << "加载密钥文件失败\n";
		return 1;
	}
	std::string err;
	if (!shield::cli::sign_manifest_file(bundle, in_manifest, out_sig, err)) {
		std::cerr << "签发清单失败: " << err << "\n";
		return 1;
	}
	std::cout << "sign-manifest ok out=" << out_sig << "\n";
	return 0;
}

/// 离线验证 manifest.json 签名并可选校验 packs 目录下所有切片包哈希与包头签名
int cmd_verify_manifest(const std::vector<std::string> &args) {
	std::string key_file;
	std::string in_manifest;
	std::string in_sig;
	std::string packs_dir;
	for (size_t i = 0; i < args.size(); ++i) {
		if (args[i] == "--key" && i + 1 < args.size()) key_file = args[++i];
		else if (args[i] == "--in" && i + 1 < args.size()) in_manifest = args[++i];
		else if (args[i] == "--sig" && i + 1 < args.size()) in_sig = args[++i];
		else if (args[i] == "--packs-dir" && i + 1 < args.size()) packs_dir = args[++i];
	}
	if (key_file.empty() || in_manifest.empty() || in_sig.empty()) {
		print_usage();
		return 1;
	}
	shield::cli::ShieldKeyBundle bundle;
	if (!bundle.load_from_file(key_file)) {
		std::cerr << "加载密钥文件失败\n";
		return 1;
	}
	uint32_t verified_packs = 0u;
	std::string err;
	if (!shield::cli::verify_manifest_file(bundle, in_manifest, in_sig, packs_dir, verified_packs, err)) {
		std::cerr << "清单校验失败: " << err << "\n";
		return 2;
	}
	std::cout << "verify-manifest ok verified_packs=" << verified_packs << "\n";
	return 0;
}

/// 离线校验归档包头动态魔数、目标构建号、防回滚序列号下界及 Ed25519 签名
int cmd_verify(const std::vector<std::string> &args) {
	std::string key_file;
	std::string archive_path;
	uint64_t min_seq = 0;
	for (size_t i = 0; i < args.size(); ++i) {
		if (args[i] == "--key" && i + 1 < args.size()) key_file = args[++i];
		else if (args[i] == "--in" && i + 1 < args.size()) archive_path = args[++i];
		else if (args[i] == "--min-seq" && i + 1 < args.size()) min_seq = std::stoull(args[++i]);
	}
	if (key_file.empty() || archive_path.empty()) {
		print_usage();
		return 1;
	}

	shield::cli::ShieldKeyBundle bundle;
	if (!bundle.load_from_file(key_file)) {
		std::cerr << "加载密钥文件失败\n";
		return 1;
	}

	FILE *fp = fopen(archive_path.c_str(), "rb");
	if (!fp) {
		std::cerr << "无法打开归档文件\n";
		return 1;
	}
	uint8_t raw_hdr[shield::vfs::SHIELD_HEADER_TOTAL_BYTES];
	if (fread(raw_hdr, 1, sizeof(raw_hdr), fp) != sizeof(raw_hdr)) {
		fclose(fp);
		std::cerr << "归档头部长度不足\n";
		return 1;
	}
	fclose(fp);

	auto hdr = shield::vfs::ShieldArchiveHeader::deserialize(raw_hdr);
	auto mat = bundle.derive_polymorphic_material();
	// 序列号为 0 按底包标志位校验，大于 0 强制校验严格高于历史序列号下界
	bool is_base = (hdr.patch_sequence == 0);
	uint8_t tamper[32];

	auto status = shield::vfs::ShieldPatchGuard::validate_header_policy(
			hdr, raw_hdr, mat, bundle.ed25519_pubkey, is_base, min_seq, tamper);
	if (status != shield::vfs::ShieldMountStatus::OK) {
		std::cerr << "归档头部验签失败 status=" << uint32_t(status) << "\n";
		// 专用退出码 2 区分签名策略拦截与常规参数读取错误以便发布流水线精准熔断
		return 2;
	}

	std::cout << "verify ok build_id=" << std::hex << hdr.target_build_id << std::dec
			  << " seq=" << hdr.patch_sequence
			  << " assets=" << hdr.asset_count
			  << " pages=" << hdr.total_page_count << "\n";
	return 0;
}

/// 将已签名加密归档与混淆定位尾标追加至桌面端可执行程序尾部实现单文件发布
int cmd_embed(const std::vector<std::string> &args) {
	std::string key_file;
	std::string exe_in;
	std::string spck_in;
	std::string exe_out;
	for (size_t i = 0; i < args.size(); ++i) {
		if (args[i] == "--key" && i + 1 < args.size()) key_file = args[++i];
		else if (args[i] == "--exe" && i + 1 < args.size()) exe_in = args[++i];
		else if (args[i] == "--spck" && i + 1 < args.size()) spck_in = args[++i];
		else if (args[i] == "--out" && i + 1 < args.size()) exe_out = args[++i];
	}
	if (key_file.empty() || exe_in.empty() || spck_in.empty() || exe_out.empty()) {
		print_usage();
		return 1;
	}

	shield::cli::ShieldKeyBundle bundle;
	if (!bundle.load_from_file(key_file)) {
		std::cerr << "加载密钥文件失败\n";
		return 1;
	}

	uint64_t offset = 0;
	std::string err;
	if (!shield::cli::ExecutableEmbedder::embed_archive_into_executable(bundle, exe_in, spck_in, exe_out, offset, err)) {
		std::cerr << "单文件内嵌失败: " << err << "\n";
		return 1;
	}
	std::cout << "embed ok offset=" << offset << " out=" << exe_out << "\n";
	return 0;
}

/// 解密离线符号映射文件并将混淆后的崩溃日志文本还原为可读源码路径与行号
int cmd_symbolicate(const std::vector<std::string> &args) {
	std::string key_file;
	std::string map_file;
	std::string in_log;
	std::string out_log;
	for (size_t i = 0; i < args.size(); ++i) {
		if (args[i] == "--key" && i + 1 < args.size()) key_file = args[++i];
		else if (args[i] == "--map" && i + 1 < args.size()) map_file = args[++i];
		else if (args[i] == "--in" && i + 1 < args.size()) in_log = args[++i];
		else if (args[i] == "--out" && i + 1 < args.size()) out_log = args[++i];
	}
	if (key_file.empty() || map_file.empty() || in_log.empty()) {
		print_usage();
		return 1;
	}

	shield::cli::ShieldKeyBundle bundle;
	if (!bundle.load_from_file(key_file)) {
		std::cerr << "加载密钥文件失败\n";
		return 1;
	}

	std::ifstream ifs(in_log);
	if (!ifs.is_open()) {
		std::cerr << "无法读取输入崩溃日志\n";
		return 1;
	}
	std::ostringstream raw_buf;
	raw_buf << ifs.rdbuf();

	std::string restored, err;
	if (!shield::cli::SymbolMapVault::symbolicate_text(bundle, map_file, raw_buf.str(), restored, err)) {
		std::cerr << "堆栈还原失败: " << err << "\n";
		return 1;
	}

	if (!out_log.empty()) {
		std::ofstream ofs(out_log, std::ios::out | std::ios::trunc);
		if (!ofs.is_open()) {
			std::cerr << "无法写出还原日志\n";
			return 1;
		}
		ofs << restored;
	} else {
		std::cout << restored;
	}
	return 0;
}

bool read_file_bytes(const std::string &p_path, std::vector<uint8_t> &r_bytes) {
	std::ifstream ifs(p_path, std::ios::binary | std::ios::ate);
	if (!ifs.is_open()) {
		return false;
	}
	std::streamsize sz = ifs.tellg();
	if (sz < 0) {
		return false;
	}
	r_bytes.resize(size_t(sz));
	ifs.seekg(0, std::ios::beg);
	if (sz > 0 && !ifs.read(reinterpret_cast<char *>(r_bytes.data()), sz)) {
		return false;
	}
	return true;
}

size_t count_byte_pattern(const std::vector<uint8_t> &p_haystack, std::string_view p_needle) {
	if (p_needle.empty() || p_haystack.size() < p_needle.size()) {
		return 0u;
	}
	const uint8_t *first = reinterpret_cast<const uint8_t *>(p_needle.data());
	const uint8_t *last = first + p_needle.size();
	size_t hits = 0u;
	auto it = p_haystack.begin();
	while ((it = std::search(it, p_haystack.end(), first, last)) != p_haystack.end()) {
		++hits;
		it += std::ptrdiff_t(p_needle.size());
	}
	return hits;
}

double compute_shannon_entropy(const std::vector<uint8_t> &p_data) {
	if (p_data.empty()) {
		return 0.0;
	}
	std::array<uint64_t, 256> counts{};
	for (uint8_t b : p_data) {
		++counts[b];
	}
	const double total = double(p_data.size());
	double entropy = 0.0;
	for (uint64_t c : counts) {
		if (c == 0) {
			continue;
		}
		double p = double(c) / total;
		entropy -= p * std::log2(p);
	}
	return entropy;
}

bool audit_archive_crypto(
		const std::vector<uint8_t> &p_data,
		const shield::cli::ShieldKeyBundle &p_bundle,
		std::string &r_error) {
	if (p_data.size() < shield::vfs::SHIELD_HEADER_TOTAL_BYTES) {
		r_error = "归档长度不足包头大小";
		return false;
	}
	auto hdr = shield::vfs::ShieldArchiveHeader::deserialize(p_data.data());
	auto mat = p_bundle.derive_polymorphic_material();
	bool is_base = (hdr.patch_sequence == 0);
	uint8_t tamper[32] = {};
	auto status = shield::vfs::ShieldPatchGuard::validate_header_policy(
			hdr, p_data.data(), mat, p_bundle.ed25519_pubkey, is_base, 0u, tamper);
	if (status != shield::vfs::ShieldMountStatus::OK) {
		r_error = "包头策略或 Ed25519 验签失败 status=" + std::to_string(uint32_t(status));
		return false;
	}

	uint64_t index_plain_len = uint64_t(hdr.asset_count) * shield::vfs::SHIELD_ASSET_RECORD_BYTES;
	uint64_t index_blob_len = index_plain_len + shield::vfs::SHIELD_TAG_SIZE;
	if (hdr.index_offset > p_data.size() || index_blob_len > p_data.size() - hdr.index_offset) {
		r_error = "加密索引区间越界";
		return false;
	}

	uint32_t total_leaves = 1u + hdr.total_page_count;
	uint32_t leaf_cap = shield::vfs::ShieldPatchGuard::next_pow2_leaves(total_leaves);
	uint64_t total_nodes = 2ull * leaf_cap - 1ull;
	uint64_t merkle_bytes = total_nodes * 32ull;
	if (hdr.merkle_offset > p_data.size() || merkle_bytes > p_data.size() - hdr.merkle_offset) {
		r_error = "Merkle 哈希树区间越界";
		return false;
	}

	const uint8_t *flat_merkle = p_data.data() + hdr.merkle_offset;
	auto node_ptr = [flat_merkle](uint32_t p_idx) -> const uint8_t * {
		return flat_merkle + size_t(p_idx - 1u) * 32u;
	};

	if (memcmp(node_ptr(1u), hdr.merkle_root, 32u) != 0) {
		r_error = "Merkle 根节点与签名包头不一致";
		return false;
	}
	for (uint32_t idx = leaf_cap - 1u; idx >= 1u; --idx) {
		uint8_t expected_parent[32];
		shield::vfs::hash_merkle_parent(node_ptr(2u * idx), node_ptr(2u * idx + 1u), expected_parent);
		if (memcmp(expected_parent, node_ptr(idx), 32u) != 0) {
			r_error = "Merkle 内部节点校验失败";
			return false;
		}
	}

	uint8_t expected_leaf0[32];
	shield::vfs::hash_merkle_leaf(0u, p_data.data() + hdr.index_offset, size_t(index_blob_len), expected_leaf0);
	if (memcmp(expected_leaf0, node_ptr(leaf_cap), 32u) != 0) {
		r_error = "第 0 号索引叶子哈希不匹配";
		return false;
	}

	uint8_t master_material[32];
	shield::cli::evaluate_bundle_master_material(p_bundle, hdr.target_build_id, hdr.patch_sequence, master_material);

	uint8_t idx_key[32], idx_nonce[12], idx_aad[16];
	uint8_t zero_tamper[32] = {};
	shield::crypto::derive_index_key_and_nonce(
			master_material,
			hdr.target_build_id,
			hdr.patch_sequence,
			hdr.obfuscated_magic,
			zero_tamper,
			idx_key,
			idx_nonce);
	shield::crypto::store_le64(idx_aad + 0, hdr.target_build_id);
	shield::crypto::store_le64(idx_aad + 8, hdr.patch_sequence);

	std::vector<uint8_t> index_plain(size_t(index_plain_len), 0u);
	uint32_t idx_diff = shield::crypto::aead_chacha20_poly1305_decrypt_branchless(
			idx_key,
			idx_nonce,
			idx_aad, sizeof(idx_aad),
			p_data.data() + hdr.index_offset, size_t(index_plain_len),
			p_data.data() + hdr.index_offset + size_t(index_plain_len),
			index_plain.data());
	shield::crypto::secure_zero(master_material, sizeof(master_material));
	shield::crypto::secure_zero(idx_key, sizeof(idx_key));
	shield::crypto::secure_zero(idx_nonce, sizeof(idx_nonce));
	if (idx_diff != 0u) {
		shield::crypto::secure_zero(index_plain.data(), index_plain.size());
		r_error = "加密索引表 AEAD Tag 校验失败";
		return false;
	}

	for (uint32_t i = 0; i < hdr.asset_count; ++i) {
		auto rec = shield::vfs::ShieldAssetRecord::deserialize(
				index_plain.data() + size_t(i) * shield::vfs::SHIELD_ASSET_RECORD_BYTES);
		if (rec.plain_size == 0u) {
			continue;
		}
		uint64_t asset_pages = (rec.plain_size + shield::vfs::SHIELD_PAGE_SIZE - 1u) / shield::vfs::SHIELD_PAGE_SIZE;
		for (uint64_t p = 0; p < asset_pages; ++p) {
			uint64_t rem = rec.plain_size - p * shield::vfs::SHIELD_PAGE_SIZE;
			size_t plain_len = rem > shield::vfs::SHIELD_PAGE_SIZE ? shield::vfs::SHIELD_PAGE_SIZE : size_t(rem);
			size_t blob_len = plain_len + shield::vfs::SHIELD_TAG_SIZE;
			uint64_t rel_off = hdr.pages_offset + rec.data_offset + p * shield::vfs::SHIELD_CIPHER_PAGE_STRIDE;
			if (rel_off > p_data.size() || blob_len > p_data.size() - rel_off) {
				shield::crypto::secure_zero(index_plain.data(), index_plain.size());
				r_error = "密文数据页偏移越界";
				return false;
			}
			uint32_t leaf_idx = 1u + rec.first_page_index + uint32_t(p);
			if (leaf_idx >= total_leaves) {
				shield::crypto::secure_zero(index_plain.data(), index_plain.size());
				r_error = "数据页叶子编号越界";
				return false;
			}
			uint8_t expected_leaf[32];
			shield::vfs::hash_merkle_leaf(leaf_idx, p_data.data() + rel_off, blob_len, expected_leaf);
			if (memcmp(expected_leaf, node_ptr(leaf_cap + leaf_idx), 32u) != 0) {
				shield::crypto::secure_zero(index_plain.data(), index_plain.size());
				r_error = "密文页 Merkle 叶子哈希校验失败";
				return false;
			}
		}
	}
	shield::crypto::secure_zero(index_plain.data(), index_plain.size());
	return true;
}

/// 对封包归档与已编译二进制执行静态明文特征、香农熵及可选全量密码学完整性审计
int cmd_audit(const std::vector<std::string> &args) {
	std::string archive_path;
	std::string key_file;
	std::string binary_path;
	for (size_t i = 0; i < args.size(); ++i) {
		if (args[i] == "--in" && i + 1 < args.size()) archive_path = args[++i];
		else if (args[i] == "--key" && i + 1 < args.size()) key_file = args[++i];
		else if (args[i] == "--binary" && i + 1 < args.size()) binary_path = args[++i];
	}
	if (archive_path.empty() && binary_path.empty()) {
		print_usage();
		return 1;
	}

	static constexpr std::string_view COMMON_ANCHORS[] = {
		"SHIELD_INDEX_AEAD_V1",
		"SPG2",
		"SHIELDVM",
		"ShieldBridge",
		"vm_exec_int",
		"res://.shield/vm/",
	};

	bool all_ok = true;

	if (!archive_path.empty()) {
		std::vector<uint8_t> archive_bytes;
		if (!read_file_bytes(archive_path, archive_bytes)) {
			std::cerr << "无法读取审计归档: " << archive_path << "\n";
			return 1;
		}
		size_t gdpc_hits = count_byte_pattern(archive_bytes, "GDPC");
		size_t anchor_hits = gdpc_hits;
		if (gdpc_hits > 0u) {
			std::cerr << "归档存在明文特征 GDPC count=" << gdpc_hits << "\n";
			all_ok = false;
		}
		for (std::string_view pat : COMMON_ANCHORS) {
			size_t hits = count_byte_pattern(archive_bytes, pat);
			if (hits > 0u) {
				std::cerr << "归档存在明文特征 " << pat << " count=" << hits << "\n";
				anchor_hits += hits;
				all_ok = false;
			}
		}
		double entropy = compute_shannon_entropy(archive_bytes);
		bool entropy_ok = (archive_bytes.size() < 4096u) || (entropy >= 7.50);
		if (!entropy_ok) {
			std::cerr << "归档香农熵过低 bits_per_byte=" << entropy << "\n";
			all_ok = false;
		}
		bool crypto_verified = false;
		if (!key_file.empty()) {
			shield::cli::ShieldKeyBundle bundle;
			if (!bundle.load_from_file(key_file)) {
				std::cerr << "加载密钥文件失败\n";
				return 1;
			}
			std::string err;
			if (!audit_archive_crypto(archive_bytes, bundle, err)) {
				std::cerr << "归档密码学完整性审计失败: " << err << "\n";
				return 2;
			}
			crypto_verified = true;
		}
		std::cout << "audit archive bytes=" << archive_bytes.size()
				  << " entropy=" << entropy
				  << " anchor_hits=" << anchor_hits
				  << " crypto_verified=" << (crypto_verified ? 1 : 0) << "\n";
	}

	if (!binary_path.empty()) {
		std::vector<uint8_t> bin_bytes;
		if (!read_file_bytes(binary_path, bin_bytes)) {
			std::cerr << "无法读取待审计二进制: " << binary_path << "\n";
			return 1;
		}
		size_t bin_hits = 0u;
		for (std::string_view pat : COMMON_ANCHORS) {
			size_t hits = count_byte_pattern(bin_bytes, pat);
			if (hits > 0u) {
				std::cerr << "二进制暴露静态明文锚点 " << pat << " count=" << hits << "\n";
				bin_hits += hits;
				all_ok = false;
			}
		}
		std::cout << "audit binary bytes=" << bin_bytes.size()
				  << " anchor_hits=" << bin_hits << "\n";
	}

	return all_ok ? 0 : 2;
}

} // namespace

/// 命令行路由入口，按首个位置参数分发至对应子命令
int main(int argc, char **argv) {
	if (argc < 2) {
		print_usage();
		return 1;
	}
	std::string subcmd = argv[1];
	std::vector<std::string> args;
	for (int i = 2; i < argc; ++i) {
		args.emplace_back(argv[i]);
	}

	if (subcmd == "keygen") return cmd_keygen(args);
	if (subcmd == "codegen") return cmd_codegen(args);
	if (subcmd == "pack") return cmd_pack(args);
	if (subcmd == "build") return cmd_build(args);
	if (subcmd == "slice") return cmd_slice(args);
	if (subcmd == "sign-manifest") return cmd_sign_manifest(args);
	if (subcmd == "verify-manifest") return cmd_verify_manifest(args);
	if (subcmd == "verify") return cmd_verify(args);
	if (subcmd == "audit") return cmd_audit(args);
	if (subcmd == "doctor") return shield::cli::cmd_doctor(args);
	if (subcmd == "embed") return cmd_embed(args);
	if (subcmd == "symbolicate") return cmd_symbolicate(args);

	print_usage();
	return 1;
}
