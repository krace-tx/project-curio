# Framework · Env

> 运行环境不可变只读事实快照服务。启动时一次性冻结部署档位、构建形态、物理平台与应用启动参数，全程零副作用 $O(1)$ 查询。

```text
src/framework/servers/env/
├── _doc_env.md                  # 本文档
├── base_runtime_environment.gd  # 公开只读门面契约 BaseRuntimeEnvironment
├── types/
│   └── env_type.gd              # 强类型部署档位枚举 EnvType.Tier (LOCAL / DEV / STAGING / PROD)
└── internal/
    └── runtime_environment.gd   # 门面实现：启动快照与正式包防降级探测
```

---

## 一、三大正交维度与只读接口

| 维度 | 门面方法 | 职责边界 |
| :--- | :--- | :--- |
| **部署档位** | `get_tier()` / `get_tier_name()` / `is_local()` / `is_prod()` | 判定当前运行于 `LOCAL / DEV / STAGING / PROD` 哪一档位，供日志级别与启动装配选配置 |
| **构建与版本** | `is_editor()` / `is_debug_build()` / `is_release_build()` / `has_feature(tag)` / `get_app_version()` | 区分编辑器、Debug 与正式发布包形态，查询导出 Feature Tag 与工程版本号 |
| **物理平台** | `get_platform_name()` / `is_desktop()` / `is_mobile()` / `is_web()` | 区分桌面端、移动端真机与 Web 宿主形态 |
| **参数与诊断** | `get_arg(key, default)` / `has_flag(flag)` / `get_diagnostics()` | 统一读取启动命令行键值对与布尔标志，导出完整只读诊断字典 |

---

## 二、部署档位安全探测优先级

- **Debug / Editor 构建**：`构造注入 > --env 启动参数 > APP_ENV 环境变量 > Feature Tag > 默认 LOCAL`
- **Release 正式构建**：忽略外部 `--env` 与 `APP_ENV` 防降级绕过，仅认导出 Feature Tag；未打标签时兜底 `PROD`

---

## 三、启动层配合范式

```gdscript
# 启动装配层按部署档位加载对应配置并一次性下发至各框架子系统
match App.env.get_tier():
	EnvType.Tier.PROD:
		_apply_env_config(load("res://.../env_prod.tres"))
	EnvType.Tier.STAGING:
		_apply_env_config(load("res://.../env_staging.tres"))
	EnvType.Tier.DEV:
		_apply_env_config(load("res://.../env_dev.tres"))
	_:
		_apply_env_config(load("res://.../env_local.tres"))
```
