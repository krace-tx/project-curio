# Framework · Clock

> 防作弊权威时钟与单调计时服务，公开门面为 [`ClockSystem`](clock_system.gd)，通过 `App.clock` 访问。

```text
src/framework/systems/clock/
|-- _doc_clock.md
`-- clock_system.gd
```

## 时钟职责边界

| 时钟类型 | 方法入口 | 适用场景 |
| :--- | :--- | :--- |
| **单调时钟** | `App.clock.monotonic_msec()` / `monotonic_usec()` | 耗时测量、超时判定与退避间隔，不受系统时间篡改影响 |
| **墙上时钟** | `App.clock.system_unix_msec()` | 本地日期展示与日志时间戳 |
| **服务端校准权威时间** | `App.clock.estimated_server_time_ms()` / `now_msec()` / `now()` | 经 `sync` 对齐后的跨端活动期限与每日重置判定 |
| **游戏模拟时钟** | 由上层业务玩法模块独立维护 | 局内暂停、子弹时间与帧模拟流逝，不混入框架时钟 |
