class_name LocalizationSystem
extends RefCounted

## 多语言本地化公开门面与运行时切换服务。
##
## 定位：归属 framework/systems/locale，直接对接引擎原生 TranslationServer 管理活跃区域代码与语种匹配。
## 核心流程：initialize 扫描已加载区域表并按默认偏好与系统区域选定初始语种 -> set_locale 切换并广播 EventBus.locale_changed。
## 依赖边界：仅依赖 LocaleConfig、Result 与引擎原生 TranslationServer。

#region Module Dependency Manifest
## 模块唯一标识。
const MODULE_ID: StringName = &"locale"
## 硬依赖子系统列表。
const REQUIRED_MODULES: Array[StringName] = []
## 可选依赖子系统列表。
const OPTIONAL_MODULES: Array[StringName] = []
#endregion

#region Constants
## 目标区域未加载错误码。
const ERR_NOT_LOADED: String = "Locale.NotLoaded"
## 区域代码为空错误码。
const ERR_EMPTY_LOCALE: String = "Locale.EmptyLocale"
#endregion

#region Public State
## 当前生效的标准化区域代码。
var current_locale: String = "en_US"
## 当前引擎已挂载的全部标准化区域代码列表。
var loaded_locales: PackedStringArray = PackedStringArray()
#endregion

#region Private State
## 当前生效的本地化配置资源。
var _config: LocaleConfig = null
#endregion

#region Public API
## 扫描引擎已挂载翻译表并选定初始语言，返回初始化结果。
func initialize(config: LocaleConfig = null) -> Result:
	_config = config if config != null else LocaleConfig.new()
	loaded_locales.clear()
	for raw_locale: String in TranslationServer.get_loaded_locales():
		var std := TranslationServer.standardize_locale(raw_locale)
		if not std.is_empty() and not loaded_locales.has(std):
			loaded_locales.append(std)

	var default_std := TranslationServer.standardize_locale(
		_config.default_locale if not _config.default_locale.strip_edges().is_empty() else "en_US"
	)
	if loaded_locales.is_empty():
		current_locale = default_std
		loaded_locales.append(default_std)
		return Result.ok()

	var target := _pick_start_locale(default_std)
	return set_locale(target)


## 切换当前活跃区域代码并在变更后触发全局信号，返回执行结果。
func set_locale(locale: String) -> Result:
	var trimmed := locale.strip_edges()
	if trimmed.is_empty():
		return Result.err_code(ERR_EMPTY_LOCALE, "Set locale failed: locale tag cannot be empty.")
	var matched := match_loaded_locale(trimmed, 1)
	if matched.is_empty():
		return Result.err_code(ERR_NOT_LOADED, "Set locale failed: locale '%s' is not loaded." % trimmed)
	if current_locale == matched and TranslationServer.standardize_locale(TranslationServer.get_locale()) == matched:
		return Result.ok()
	current_locale = matched
	TranslationServer.set_locale(matched)
	if EventBus != null:
		EventBus.locale_changed.emit()
	return Result.ok()


## 返回当前生效的区域代码字符串。
func get_locale() -> String:
	return current_locale


## 在已加载语种列表中按相似度匹配最接近的区域代码，未达最低分返回空字符串。
func match_loaded_locale(requested_locale: String, min_score: int = 1) -> String:
	var std := TranslationServer.standardize_locale(requested_locale)
	if std.is_empty() or loaded_locales.is_empty():
		return ""
	if loaded_locales.has(std):
		return std
	var best_locale: String = ""
	var best_score: int = 0
	for candidate: String in loaded_locales:
		var score := TranslationServer.compare_locales(std, candidate)
		if score > best_score:
			best_score = score
			best_locale = candidate
	return best_locale if best_score >= min_score else ""
#endregion

#region Internal Helpers
func _pick_start_locale(default_std: String) -> String:
	var exact_default := match_loaded_locale(default_std, 10)
	if not exact_default.is_empty():
		return exact_default
	var system_match := match_loaded_locale(OS.get_locale(), 1)
	if not system_match.is_empty():
		return system_match
	var fallback_match := match_loaded_locale(_config.fallback_locale, 1)
	if not fallback_match.is_empty():
		return fallback_match
	return loaded_locales[0]
#endregion
