# Framework · Haptic

> 跨平台触觉反馈与手柄高低频双马达调度服务，公开门面为 [`HapticFeedback`](haptic_feedback.gd)，通过 `App.haptic` 访问。

```text
src/framework/device/haptic/
|-- _doc_haptic.md
`-- haptic_feedback.gd
```

## 核心机制

1. **三档语义强度自适应适配**：内置 `HapticFeedback.Intensity` 抢占优先级枚举，提供 `light`、`medium`、`heavy` 语义接口，自动按当前活跃设备驱动手柄双马达、移动端短脉冲或广播 `haptic_pulsed` 视觉震屏信号。
2. **高优防打断与高频节流**：高优先级序列执行期间自动屏蔽低优打断，同级请求受 25ms 节流时间窗合并防抖。
3. **后台与失焦急停**：窗口失焦、应用暂停或关闭总开关时立即递增令牌并急停所有连接手柄马达。
