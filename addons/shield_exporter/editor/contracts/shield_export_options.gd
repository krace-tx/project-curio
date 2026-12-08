@tool
class_name ShieldExportOptions
extends RefCounted

## 导出预设面板配置项定义与默认值读取契约。
## 集中维护全部 shield/* 选项键名与初始相对路径，供预设面板注册与会话读取共享。


#region 预设配置键与默认值

## 控制当前导出预设是否启用 Shield 加密替换流水线。
const OPT_ENABLE: String = "shield/enable"

## 团队离线主密钥相对路径配置键名。
const OPT_KEY_FILE: String = "shield/key_file"

## 混淆与热更权限策略文件相对路径配置键名。
const OPT_POLICY_FILE: String = "shield/policy_file"

## 当次构建加密符号映射表输出相对路径配置键名。
const OPT_MAP_OUTPUT: String = "shield/map_output"

## 归档序列号配置键名，0 代表底包，大于 0 代表递增热更补丁包。
const OPT_PATCH_SEQ: String = "shield/patch_seq"

## 是否启用多模块自动分包切片与热更清单签发。
const OPT_ENABLE_PACK_SLICING: String = "shield/enable_pack_slicing"

## 分包切片与签名清单产物输出目录相对路径配置键名。
const OPT_SLICE_OUTPUT_DIR: String = "shield/slice_output_dir"

## 写入清单的可选主 CDN 镜像基础地址配置键名。
const OPT_CDN_MIRROR: String = "shield/cdn_mirror"

## 定向分包切片模块白名单配置键名，逗号分隔模块 ID，留空时切出全部分包。
const OPT_ONLY_MODULES: String = "shield/only_modules"

## 寻址插件编译产出的分包切片计划文件相对路径配置键名。
const OPT_SLICE_PLAN_FILE: String = "shield/slice_plan_file"

## 历史版本符号映射锚定文件相对路径配置键名。
const OPT_PIN_MAP_FILE: String = "shield/pin_map_file"

## 默认离线主密钥相对路径。
const DEFAULT_KEY_REL: String = "build/master.skey"

## 默认安全策略配置文件相对路径。
const DEFAULT_POLICY_REL: String = "addons/shield_exporter/native/profiles/default_policy.toml"

## 默认加密符号映射表输出相对路径。
const DEFAULT_MAP_REL: String = "build/shield.map"

## 默认分包切片输出目录相对路径。
const DEFAULT_SLICE_DIR_REL: String = "build/patch_release"

## 默认分包切片计划相对路径。
const DEFAULT_SLICE_PLAN_REL: String = "addressables/slice_plan.json"

## 全部导出配置项的悬浮说明文案表，供导出面板检查器渲染中文提示。
const OPTION_DESCRIPTIONS: Dictionary = {
	OPT_ENABLE: "启用 Shield 加密与签名替换流水线；关闭后仅执行引擎原始导出。",
	OPT_KEY_FILE: "团队离线主密钥相对路径，用于派生构建指纹与 Ed25519 签名。",
	OPT_POLICY_FILE: "反逆向混淆策略与符号白名单配置文件相对路径。",
	OPT_MAP_OUTPUT: "当次构建生成的混淆符号映射表输出路径，供线上日志还原使用。",
	OPT_PATCH_SEQ: "归档单调递增发版序号，0 表示冷启动底包，大于 0 表示热更发版序号。",
	OPT_ENABLE_PACK_SLICING: "开启按模块自动分包切片并签发 manifest.json 与 manifest.sig；关闭则输出单一整包。",
	OPT_SLICE_OUTPUT_DIR: "分包切片与签名清单产物输出目录，可直接托管至 CDN 或本地测试服。",
	OPT_CDN_MIRROR: "写入 manifest.json 的可选主镜像基础地址，留空时由客户端清单地址兜底。",
	OPT_ONLY_MODULES: "逗号分隔的定向切片模块白名单，留空时切出全部模块分包。",
	OPT_SLICE_PLAN_FILE: "寻址分包插件生成的切片计划 JSON 路径，存在时优先驱动分包切片。",
	OPT_PIN_MAP_FILE: "首包归档的历史 shield.map 路径，热更时用于锚定已发布符号名防漂移。",
}

#endregion


#region 悬浮说明查询

## 判断指定配置键是否注册了悬浮说明文案。
static func has_description(option_name: String) -> bool:
	return OPTION_DESCRIPTIONS.has(option_name)


## 读取指定配置键的悬浮说明文案，未命中返回空字符串。
static func get_description(option_name: String) -> String:
	return str(OPTION_DESCRIPTIONS.get(option_name, ""))

#endregion


#region 导出面板配置项构建

## 构建注册到 Godot 导出预设面板的强类型配置项描述列表。
static func build_option_list() -> Array[Dictionary]:
	return [
		{
			"option": {
				"name": OPT_ENABLE,
				"type": TYPE_BOOL,
			},
			"default_value": true,
		},
		{
			"option": {
				"name": OPT_KEY_FILE,
				"type": TYPE_STRING,
			},
			"default_value": DEFAULT_KEY_REL,
		},
		{
			"option": {
				"name": OPT_POLICY_FILE,
				"type": TYPE_STRING,
			},
			"default_value": DEFAULT_POLICY_REL,
		},
		{
			"option": {
				"name": OPT_MAP_OUTPUT,
				"type": TYPE_STRING,
			},
			"default_value": DEFAULT_MAP_REL,
		},
		{
			"option": {
				"name": OPT_PATCH_SEQ,
				"type": TYPE_INT,
			},
			"default_value": 0,
		},
		{
			"option": {
				"name": OPT_ENABLE_PACK_SLICING,
				"type": TYPE_BOOL,
			},
			"default_value": false,
		},
		{
			"option": {
				"name": OPT_SLICE_OUTPUT_DIR,
				"type": TYPE_STRING,
			},
			"default_value": DEFAULT_SLICE_DIR_REL,
		},
		{
			"option": {
				"name": OPT_CDN_MIRROR,
				"type": TYPE_STRING,
			},
			"default_value": "",
		},
		{
			"option": {
				"name": OPT_ONLY_MODULES,
				"type": TYPE_STRING,
			},
			"default_value": "",
		},
		{
			"option": {
				"name": OPT_SLICE_PLAN_FILE,
				"type": TYPE_STRING,
			},
			"default_value": DEFAULT_SLICE_PLAN_REL,
		},
		{
			"option": {
				"name": OPT_PIN_MAP_FILE,
				"type": TYPE_STRING,
			},
			"default_value": "",
		},
	]

#endregion
