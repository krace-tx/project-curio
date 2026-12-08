#pragma once

#include "../../../godot-module/shield/crypto/siphash_salted.h"
#include "../../../godot-module/shield/vfs/shield_format.h"
#include "../frontend/export_ignore.h"
#include <algorithm>
#include <filesystem>
#include <fstream>
#include <optional>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace shield::cli {

/// 待封包单个虚拟路径条目及其物理文件路径与权限分类标记
struct StagedAsset {
	std::string virtual_path;
	std::string owner_source_path;
	std::filesystem::path disk_path;
	uint64_t path_hash = 0;
	uint32_t asset_flags = vfs::SHIELD_ASSET_GENERIC;
	std::optional<std::vector<uint8_t>> override_bytes;
};

/// 大小写不敏感匹配文件后缀名
inline bool ends_with_ci(std::string_view p_str, std::string_view p_suffix) {
	if (p_str.size() < p_suffix.size()) {
		return false;
	}
	size_t off = p_str.size() - p_suffix.size();
	for (size_t i = 0; i < p_suffix.size(); ++i) {
		char a = p_str[off + i];
		char b = p_suffix[i];
		if (a >= 'A' && a <= 'Z') a = char(a - 'A' + 'a');
		if (b >= 'A' && b <= 'Z') b = char(b - 'A' + 'a');
		if (a != b) return false;
	}
	return true;
}

/// 识别需由操作系统动态链接器外部加载而不应装入虚拟归档的原生二进制库后缀
inline bool is_external_native_binary(std::string_view p_vpath) {
	static constexpr std::string_view EXTS[] = {
		".dll", ".dylib", ".so", ".a", ".lib", ".pdb", ".aar", ".jar", ".o", ".obj", ".xcframework"
	};
	for (std::string_view ext : EXTS) {
		if (ends_with_ci(p_vpath, ext)) {
			return true;
		}
	}
	return p_vpath.find(".framework/") != std::string_view::npos ||
			p_vpath.find(".xcframework/") != std::string_view::npos;
}

/// 根据虚拟路径后缀识别受保护脚本配置与需做内联脚本扫描的文本场景资源
inline uint32_t classify_asset_flags(std::string_view p_virtual_path) {
	uint32_t flags = vfs::SHIELD_ASSET_GENERIC;
	if (ends_with_ci(p_virtual_path, ".gd") ||
			ends_with_ci(p_virtual_path, ".gdc") ||
			ends_with_ci(p_virtual_path, ".gdextension") ||
			ends_with_ci(p_virtual_path, "project.binary") ||
			ends_with_ci(p_virtual_path, "project.godot")) {
		flags |= vfs::SHIELD_ASSET_PROTECTED_CODE;
	}
	if (ends_with_ci(p_virtual_path, ".tscn") || ends_with_ci(p_virtual_path, ".tres")) {
		flags |= vfs::SHIELD_ASSET_TEXT_RESOURCE;
	}
	return flags;
}

/// 解析 .remap 或 .import 元数据提取主重定向产物与关联导入依赖路径集
inline void parse_import_or_remap_targets(
		const std::filesystem::path &p_meta_file,
		std::string &r_primary_target,
		std::vector<std::string> &r_all_deps) {
	r_primary_target.clear();
	std::ifstream ifs(p_meta_file);
	std::string line;
	while (std::getline(ifs, line)) {
		if (r_primary_target.empty() && line.rfind("path", 0) == 0 && line.find("=\"res://") != std::string::npos) {
			size_t q1 = line.find('"');
			size_t q2 = line.find('"', q1 + 1);
			if (q1 != std::string::npos && q2 != std::string::npos) {
				r_primary_target = crypto::canonicalize_virtual_path(line.substr(q1 + 1, q2 - q1 - 1));
				r_all_deps.push_back(r_primary_target);
			}
		} else if (line.rfind("dest_files=", 0) == 0) {
			size_t pos = 0;
			while ((pos = line.find("\"res://", pos)) != std::string::npos) {
				size_t end = line.find('"', pos + 1);
				if (end == std::string::npos) break;
				r_all_deps.push_back(crypto::canonicalize_virtual_path(line.substr(pos + 1, end - pos - 1)));
				pos = end + 1;
			}
		}
	}
}

/// 递归扫描目录、剔除未引用导入缓存与外部原生动态库、收编重映射并生成有序清单
inline bool scan_directory_index(
		const std::filesystem::path &p_root_dir,
		uint64_t p_sip_k0,
		uint64_t p_sip_k1,
		std::vector<StagedAsset> &r_assets,
		std::string &r_error,
		const ExportIgnoreFilter *p_ignore_filter = nullptr) {
	r_assets.clear();
	if (!std::filesystem::exists(p_root_dir) || !std::filesystem::is_directory(p_root_dir)) {
		r_error = "输入目录不存在";
		return false;
	}

	std::unordered_map<std::string, std::string> remap_redirects;
	std::unordered_set<std::string> imported_source_paths;
	std::unordered_set<std::string> referenced_imported_files;
	std::unordered_map<std::string, std::filesystem::path> imported_pool;
	std::unordered_map<std::string, std::filesystem::path> raw_files;
	bool saw_any_meta = false;

	for (const auto &entry : std::filesystem::recursive_directory_iterator(p_root_dir)) {
		if (!entry.is_regular_file()) {
			continue;
		}
		std::string filename = entry.path().filename().string();
		if (filename == ".DS_Store" || filename == ".gdignore" || filename == ".exportignore" ||
				filename == ".gitignore" || filename == ".gitattributes" || filename == ".editorconfig" ||
				filename == "export_credentials.cfg" || ends_with_ci(filename, ".uid")) {
			continue;
		}

		std::filesystem::path rel = std::filesystem::relative(entry.path(), p_root_dir);
		std::string rel_generic = rel.generic_string();
		std::string vpath = crypto::canonicalize_virtual_path(rel_generic);

		if (vpath.rfind("res://.godot/imported/", 0) == 0) {
			imported_pool[vpath] = entry.path();
			continue;
		}
		if (vpath.rfind("res://.godot/", 0) == 0) {
			if (vpath != "res://.godot/uid_cache.bin" &&
					vpath != "res://.godot/global_script_class_cache.cfg" &&
					vpath != "res://.godot/extension_list.cfg" &&
					vpath != "res://.godot/scene_groups_cache.cfg") {
				continue;
			}
		}

		if (p_ignore_filter && p_ignore_filter->should_ignore(rel_generic)) {
			continue;
		}
		if (is_external_native_binary(vpath)) {
			continue;
		}

		if (ends_with_ci(vpath, ".remap")) {
			saw_any_meta = true;
			std::string orig_vpath = vpath.substr(0, vpath.size() - 6u);
			if (p_ignore_filter && p_ignore_filter->should_ignore(orig_vpath)) {
				continue;
			}
			std::string primary;
			std::vector<std::string> deps;
			parse_import_or_remap_targets(entry.path(), primary, deps);
			if (!primary.empty()) {
				remap_redirects[orig_vpath] = primary;
			}
			for (const std::string &dep : deps) {
				referenced_imported_files.insert(dep);
			}
			continue;
		}

		if (ends_with_ci(vpath, ".import")) {
			saw_any_meta = true;
			std::string orig_vpath = vpath.substr(0, vpath.size() - 7u);
			if (p_ignore_filter && p_ignore_filter->should_ignore(orig_vpath)) {
				continue;
			}
			std::string primary;
			std::vector<std::string> deps;
			parse_import_or_remap_targets(entry.path(), primary, deps);
			if (!primary.empty()) {
				imported_source_paths.insert(orig_vpath);
			}
			for (const std::string &dep : deps) {
				referenced_imported_files.insert(dep);
			}
			raw_files[vpath] = entry.path();
			continue;
		}

		raw_files[vpath] = entry.path();
	}

	std::unordered_map<uint64_t, std::string> seen_hashes;
	auto register_staged = [&](const std::string &p_vpath, const std::filesystem::path &p_disk) -> bool {
		uint64_t h = crypto::hash_virtual_path(p_vpath, p_sip_k0, p_sip_k1);
		auto it = seen_hashes.find(h);
		if (it != seen_hashes.end() && it->second != p_vpath) {
			// 64 位散列冲突直接熔断构建以防不同资产静默互相覆盖
			r_error = "虚拟路径哈希碰撞";
			return false;
		}
		if (it == seen_hashes.end()) {
			seen_hashes[h] = p_vpath;
			StagedAsset sa;
			sa.virtual_path = p_vpath;
			sa.disk_path = p_disk;
			sa.path_hash = h;
			sa.asset_flags = classify_asset_flags(p_vpath);
			r_assets.push_back(std::move(sa));
		}
		return true;
	};

	for (const auto &kv : raw_files) {
		if (imported_source_paths.count(kv.first) > 0) {
			// 已存在 .import 与压缩导入缓存时剔除原始编辑素材，避免源文件入包膨胀
			continue;
		}
		auto rm_it = remap_redirects.find(kv.first);
		if (rm_it != remap_redirects.end()) {
			auto imp_it = imported_pool.find(rm_it->second);
			if (imp_it != imported_pool.end()) {
				if (!register_staged(kv.first, imp_it->second)) return false;
				continue;
			}
		}
		if (!register_staged(kv.first, kv.second)) {
			return false;
		}
	}

	for (const auto &rm : remap_redirects) {
		if (raw_files.find(rm.first) != raw_files.end()) {
			continue;
		}
		auto imp_it = imported_pool.find(rm.second);
		if (imp_it != imported_pool.end()) {
			if (!register_staged(rm.first, imp_it->second)) return false;
		} else {
			auto raw_it = raw_files.find(rm.second);
			if (raw_it != raw_files.end() && !register_staged(rm.first, raw_it->second)) {
				return false;
			}
		}
	}

	// 仅收编被保留区 .import 或 .remap 实际引用的导入缓存，自动清理孤儿历史缓存
	for (const auto &imp : imported_pool) {
		if (!saw_any_meta || referenced_imported_files.count(imp.first) > 0) {
			if (!register_staged(imp.first, imp.second)) {
				return false;
			}
		}
	}

	// 按散列值升序归一化记录顺序以保证同种子跨平台打包产物确定性
	std::sort(r_assets.begin(), r_assets.end(), [](const StagedAsset &a, const StagedAsset &b) {
		return a.path_hash < b.path_hash;
	});
	return true;
}

} // namespace shield::cli
