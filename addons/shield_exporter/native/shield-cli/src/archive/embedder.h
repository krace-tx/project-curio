#pragma once

#include "../../../godot-module/shield/vfs/shield_format.h"
#include "../config/key_store.h"
#include <filesystem>
#include <fstream>
#include <string>
#include <vector>

namespace shield::cli {

/// 桌面端单文件发行封装器，将加密归档与混淆定位尾标无缝追加至可执行文件末尾
class ExecutableEmbedder {
	static bool copy_stream(std::ifstream &p_in, std::ofstream &r_out, uint64_t &r_written) {
		r_written = 0;
		std::vector<char> buf(65536);
		while (p_in) {
			p_in.read(buf.data(), std::streamsize(buf.size()));
			std::streamsize got = p_in.gcount();
			if (got > 0) {
				r_out.write(buf.data(), got);
				if (!r_out.good()) {
					return false;
				}
				r_written += uint64_t(got);
			}
		}
		return true;
	}

public:
	/// 合并宿主可执行文件与加密归档并写入 16 字节动态混淆尾标
	static bool embed_archive_into_executable(
			const ShieldKeyBundle &p_bundle,
			const std::filesystem::path &p_exe_in,
			const std::filesystem::path &p_spck_in,
			const std::filesystem::path &p_exe_out,
			uint64_t &r_archive_offset,
			std::string &r_error) {
		std::filesystem::path tmp_out = p_exe_out;
		bool in_place = std::filesystem::exists(p_exe_out) && std::filesystem::equivalent(p_exe_in, p_exe_out);
		if (in_place) {
			tmp_out += ".shield_tmp";
		}

		std::ifstream exe_ifs(p_exe_in, std::ios::binary);
		if (!exe_ifs.is_open()) {
			r_error = "无法打开宿主可执行文件: " + p_exe_in.string();
			return false;
		}
		std::ifstream spck_ifs(p_spck_in, std::ios::binary);
		if (!spck_ifs.is_open()) {
			r_error = "无法打开待内嵌加密归档: " + p_spck_in.string();
			return false;
		}

		if (tmp_out.has_parent_path()) {
			std::filesystem::create_directories(tmp_out.parent_path());
		}
		std::ofstream ofs(tmp_out, std::ios::binary | std::ios::trunc);
		if (!ofs.is_open()) {
			r_error = "无法创建输出可执行文件: " + tmp_out.string();
			return false;
		}

		uint64_t exe_bytes = 0;
		if (!copy_stream(exe_ifs, ofs, exe_bytes)) {
			r_error = "拷贝可执行文件主体失败";
			return false;
		}

		// 按 8 字节边界对齐内嵌起始偏移，满足各平台 64 位字段对齐访问要求
		uint64_t pad = (8ULL - (exe_bytes & 7ULL)) & 7ULL;
		if (pad > 0) {
			static constexpr char ZEROS[8] = {};
			ofs.write(ZEROS, std::streamsize(pad));
			exe_bytes += pad;
		}
		r_archive_offset = exe_bytes;

		uint64_t spck_bytes = 0;
		if (!copy_stream(spck_ifs, ofs, spck_bytes) || spck_bytes < vfs::SHIELD_HEADER_TOTAL_BYTES) {
			r_error = "写入内嵌加密归档流失败";
			return false;
		}

		auto mat = p_bundle.derive_polymorphic_material();
		vfs::ShieldEmbeddedTrailer trailer{};
		trailer.archive_start_offset = r_archive_offset;
		trailer.obfuscated_trailer_magic = vfs::compute_trailer_magic(mat.build_id, mat.magic_mask);

		uint8_t raw_trailer[vfs::SHIELD_EMBED_TRAILER_BYTES];
		trailer.serialize(raw_trailer);
		ofs.write(reinterpret_cast<const char *>(raw_trailer), sizeof(raw_trailer));
		ofs.close();
		if (!ofs.good()) {
			r_error = "写入内嵌定位尾标失败";
			return false;
		}

		std::error_code ec;
		auto perms = std::filesystem::status(p_exe_in, ec).permissions();
		if (!ec) {
			std::filesystem::permissions(tmp_out, perms, ec);
		}
		if (in_place) {
			std::filesystem::rename(tmp_out, p_exe_out, ec);
			if (ec) {
				r_error = "原子替换目标可执行文件失败";
				return false;
			}
		}
		return true;
	}
};

} // namespace shield::cli
