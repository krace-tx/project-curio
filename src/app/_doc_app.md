# App 游戏宿主中枢

> 归属 L1 游戏宿主层，承载跨玩法共用的启动热更、设备设置、身份网关、对局会话调度与宿主级通用界面，严禁静态绑定具体游戏模块内部实现。

| 二级目录 | 职责定位 | 详细文档 |
| :--- | :--- | :--- |
| `boot/` | 进程唯一冷启组合根、四档运维环境配置、本地补丁预挂与着色器预热 | [`_doc_boot.md`](boot/_doc_boot.md) |
| `settings/` | 设备级全局偏好：画质档位编排、分辨率帧率、主次音量与键位映射存档 | [`_doc_settings.md`](settings/_doc_settings.md) |
| `account/` | 身份与网关通道：平台登录鉴权、选服路由、统一请求信封与平台合规守卫 | [`_doc_account.md`](account/_doc_account.md) |
| `session/` | 对局会话中枢：开局单接收、分包按需挂载、局内外切场隔离与断线重连直进 | [`_doc_session.md`](session/_doc_session.md) |
| `ui/` | 宿主级通用界面母版：模态弹窗栈、Toast 队列、标准加载遮罩与设计 Token | [`_doc_ui.md`](ui/_doc_ui.md) |
