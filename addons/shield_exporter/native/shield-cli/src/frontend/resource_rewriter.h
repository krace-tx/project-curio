#pragma once

#include <sstream>
#include <string>
#include <unordered_map>

namespace shield::cli {

/// 同步改写 .tscn 与 .tres 文本资源中的信号回调方法名、信号名与导出属性键名
class ResourceRewriter {
	static void replace_attr_value(
			std::string &r_line,
			const std::string &p_attr_prefix,
			const std::unordered_map<std::string, std::string> &p_rename_map) {
		size_t pos = 0;
		while ((pos = r_line.find(p_attr_prefix, pos)) != std::string::npos) {
			size_t val_start = pos + p_attr_prefix.size();
			size_t val_end = r_line.find('"', val_start);
			if (val_end == std::string::npos) {
				break;
			}
			std::string old_name = r_line.substr(val_start, val_end - val_start);
			auto it = p_rename_map.find(old_name);
			if (it != p_rename_map.end()) {
				r_line.replace(val_start, val_end - val_start, it->second);
				pos = val_start + it->second.size() + 1;
			} else {
				pos = val_end + 1;
			}
		}
	}

public:
	/// 按全局符号投毒映射表重写场景或资源文件内容，确保序列化绑定关系不断裂
	static std::string rewrite_text_resource(
			const std::string &p_content,
			const std::unordered_map<std::string, std::string> &p_rename_map) {
		if (p_rename_map.empty() || p_content.empty()) {
			return p_content;
		}
		std::istringstream iss(p_content);
		std::ostringstream oss;
		std::string line;
		bool first = true;

		while (std::getline(iss, line)) {
			if (!first) {
				oss << "\n";
			}
			first = false;

			if (line.rfind("[connection ", 0) == 0) {
				replace_attr_value(line, "signal=\"", p_rename_map);
				replace_attr_value(line, "method=\"", p_rename_map);
			} else if (!line.empty() && line[0] != '[' && line[0] != ';' && line[0] != '#') {
				size_t eq = line.find(" = ");
				if (eq != std::string::npos) {
					std::string prop_key = line.substr(0, eq);
					auto it = p_rename_map.find(prop_key);
					if (it != p_rename_map.end()) {
						line.replace(0, eq, it->second);
					}
				}
			}
			oss << line;
		}
		if (!p_content.empty() && p_content.back() == '\n') {
			oss << "\n";
		}
		return oss.str();
	}
};

} // namespace shield::cli
