# Framework · Shader

> 着色器作用域分片预热与 GPU 管线状态对象分帧编译系统，公开门面为 [`ShaderSystem`](shader_system.gd)，通过 `App.shader` 访问。

```text
src/framework/media/shader/
|-- _doc_shader.md
|-- shader_system.gd
|-- types/
|   |-- shader_warmup_config.gd
|   `-- shader_warmup_report.gd
`-- internal/
    |-- shader_scope_registry.gd
    `-- shader_warmer.gd
```

## 分作用域生命周期

1. **启动期零读取登记**：通过 `register_scope` 或 `register_paths` 登记 `ShaderSystem.module_scope_id` 或 `ShaderSystem.scene_scope_id`，仅记录路径元数据。
2. **启动常驻预热**：冷启动仅激活 `ShaderSystem.SCOPE_BOOT` 全局公共着色器作用域。
3. **按需激活与引用计数释放**：进入模块或重型舞台前调用 `acquire_scope` 并发合并预载与分帧烘烤，退出时调用 `release_scope` 在跨作用域引用归零后自动解钉。
4. **画质变更增量补烤**：调用 `rewarm_active_scopes` 仅重烤当前处于激活态的作用域。
