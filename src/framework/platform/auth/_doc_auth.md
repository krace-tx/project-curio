# Framework · Auth

> 身份认证与会话管理服务，公开门面为 [`AuthSystem`](auth_system.gd)，通过 `App.auth` 访问。

```text
src/framework/platform/auth/
|-- _doc_auth.md
|-- auth_system.gd
|-- types/
|   |-- auth_options.gd
|   |-- auth_credential.gd
|   `-- auth_session.gd
`-- internal/
    |-- steam_auth_provider.gd
    `-- guest_auth_provider.gd
```

## 核心设计机制

1. **聚焦桌面发行与离线保底**：内置 [`SteamAuthProvider`](internal/steam_auth_provider.gd) 动态桥接 `GodotSteam` WebAPI 票据与离线模式，未运行 Steam 时自动回退至 [`GuestAuthProvider`](internal/guest_auth_provider.gd) 设备指纹离线游客，并支持 `register_provider` 扩展新发行渠道。
2. **单机直通与后端网关双模**：默认零网络依赖直接签发本地 [`AuthSession`](types/auth_session.gd)；通过 `set_remote_gateway_enabled` 或 [`AuthOptions`](types/auth_options.gd) 开启远端网关后自动执行票据换取访问令牌与 401 自动续期。
3. **跨服务联动与游客转正**：会话激活后自动向网络层同步鉴权头并通过时间回调同步服务端权威时间戳；`link_provider_async` 保留原游客标识供业务层无损过户本地存档。
