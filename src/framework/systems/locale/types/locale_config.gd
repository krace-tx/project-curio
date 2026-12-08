class_name LocaleConfig
extends Resource

## 本地化数据驱动配置资源。
##
## 定位：归属 framework/systems/locale/types，描述项目默认与回退标准区域代码及可选翻译源表路径。
## 核心流程：由 LocalizationSystem 在启动时读取默认区域标签并经 TranslationServer 标准化匹配已挂载语种。
## 依赖边界：纯数据 Resource，零外部服务耦合，以开放标准区域字符串支持任意新增语种与语言扩展包。

#region Exports
## 首选默认区域代码，无保存偏好且设备语言未命中时回退至此项。
@export var default_locale: String = "en_US"
## 兜底回退区域代码。
@export var fallback_locale: String = "en"
## 可选翻译字典源文件路径，仅供工具链或热加载检索。
@export_file("*.csv") var csv_path: String = ""
#endregion
