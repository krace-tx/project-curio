class_name EnvType
extends RefCounted

## 运行环境部署档位枚举与解析契约。[br]
##
## 定位：提供强类型部署档位枚举与大小写不敏感字符串解析工具。[br]
## 依赖边界：归属 framework/platform/env/types，零外部依赖。

## 部署环境档位枚举
enum Tier {
	LOCAL = 0,   ## 本机开发环境
	DEV = 1,     ## 开发联调环境
	STAGING = 2, ## 预发布验证环境
	PROD = 3,    ## 正式生产环境
}

## 与 Tier 枚举下标对齐的标准大写名称表
const NAMES: PackedStringArray = [
	"LOCAL",
	"DEV",
	"STAGING",
	"PROD",
]


## 校验整数值是否落在合法部署档位范围内。
static func is_valid(raw_tier: int) -> bool:
	return raw_tier >= Tier.LOCAL and raw_tier <= Tier.PROD


## 将强类型部署档位枚举转换为标准大写名称。
static func to_name(tier: Tier) -> String:
	var idx: int = int(tier)
	if is_valid(idx):
		return NAMES[idx]
	return "UNKNOWN"


## 将环境名称字符串解析为对应档位整数值，无法识别时返回 -1。
static func try_parse(raw_name: String) -> int:
	match raw_name.strip_edges().to_lower():
		"local", "localhost":
			return Tier.LOCAL
		"dev", "development":
			return Tier.DEV
		"staging", "pre", "preprod", "test", "qa":
			return Tier.STAGING
		"prod", "production":
			return Tier.PROD
		_:
			return -1
