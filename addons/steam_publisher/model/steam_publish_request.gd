@tool
class_name SteamPublishRequest
extends RefCounted

## 单次本地导出或 SteamPipe 上传命令请求模型

var platform_key: String = SteamPublishConfig.PLATFORM_WINDOWS
var preset_name: String = ""
var steam_username: String = ""
var target_branch: String = ""
var build_description: String = ""
var preview_only: bool = false
var interactive_terminal: bool = true
var open_web_after: bool = true
