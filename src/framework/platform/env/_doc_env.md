# Framework · Env

> 环境预设注册与快捷切换管理服务，公开门面为 [`RuntimeEnvironment`](runtime_environment.gd)，通过 `App.env` 访问。

```text
src/framework/platform/env/
|-- _doc_env.md
|-- runtime_environment.gd
`-- types/
    |-- env_preset.gd
    `-- env_registry.gd
```

## 核心职责

- **可扩展环境预设基类**：[`EnvPreset`](types/env_preset.gd) 定义 `env_id` 与 `is_production` 基础契约，上层项目可继承扩展专属端点、日志与安全策略并保存为独立 `.tres` 预设。
- **检查器快捷切换注册表**：[`EnvRegistry`](types/env_registry.gd) 集中登记多份预设 `.tres`，在编辑器检查器内自动生成 `active_id` 与 `release_id` 枚举下拉框，并提供 `active_preset` 虚拟快捷槽支持一键预览、展开编辑与拖拽即注册切换。
- **构建态安全防降级解析**：[`RuntimeEnvironment`](runtime_environment.gd) 按 `ProjectSettings` 的 `application/env/registry_path` 自动装载注册表；编辑器与调试态支持 `--env`、`APP_ENV`、注册表下拉框及 `switch_preset()` 即时切换，正式发布构建强制锁定 `release_id` 并拒绝运行期降级。
