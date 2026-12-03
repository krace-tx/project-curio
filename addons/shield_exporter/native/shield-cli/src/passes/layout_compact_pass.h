#pragma once

#include <sstream>
#include <string>

namespace shield::cli {

/// 布局压缩发射趟：清理行尾空白并消除全部冗余空行，打碎原始代码行号与段落结构
class LayoutCompactPass {
public:
	static std::string compact(const std::string &p_src) {
		std::istringstream iss(p_src);
		std::ostringstream oss;
		std::string line;
		bool first = true;
		while (std::getline(iss, line)) {
			while (!line.empty() && (line.back() == '\r' || line.back() == ' ' || line.back() == '\t')) {
				line.pop_back();
			}
			if (line.empty()) {
				continue;
			}
			if (!first) {
				oss << '\n';
			}
			oss << line;
			first = false;
		}
		if (!first) {
			oss << '\n';
		}
		return oss.str();
	}
};

} // namespace shield::cli
