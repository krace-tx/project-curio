class_name RawLog
extends RefCounted

## 底层无状态原始日志输出契约，供启动早期与无日志实例场景安全降级打印。[br]
##
## 定位：归属 framework/core/logging 日志契约层，零外部服务与上层依赖。[br]
## 核心流程：按系统墙钟格式化日志行 -> 按级别着色输出控制台并同步推送调试器告警。

const _MS_PER_SECOND: int = 1000


## 格式化带系统墙钟时间戳、级别与来源标签的标准纯文本日志行。
static func format_line(level: int, tag: String, msg: String) -> String:
	var idx: int = clampi(level, 0, LogLevel.TAGS.size() - 1)
	var datetime: String = Time.get_datetime_string_from_system(false, true)
	var ms: int = int(Time.get_unix_time_from_system() * _MS_PER_SECOND) % _MS_PER_SECOND
	return "[%s.%03d] [%s] [%s] %s" % [datetime, ms, LogLevel.TAGS[idx], tag, msg]


## 按日志级别将已格式化纯文本着色输出至控制台，并在 WARN/ERROR 级别同步推送引擎告警。
static func print_formatted(level: int, line: String) -> void:
	var idx: int = clampi(level, 0, LogLevel.COLORS.size() - 1)
	print_rich("[color=%s]%s[/color]" % [LogLevel.COLORS[idx], line.replace("[", "[lb]")])
	match idx:
		LogLevel.WARN:
			push_warning(line)
		LogLevel.ERROR:
			push_error(line)


## 格式化并直接输出单条原始日志，不写入内存环形缓冲。
static func write(level: int, tag: String, msg: String) -> void:
	print_formatted(level, format_line(level, tag, msg))
