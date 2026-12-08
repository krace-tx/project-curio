# Framework · Locale

> 开放标准区域代码多语言本地化切换服务，公开门面为 [`LocalizationSystem`](localization_system.gd)，通过 `App.locale` 访问。

```text
src/framework/systems/locale/
|-- _doc_locale.md
|-- localization_system.gd
`-- types/
    `-- locale_config.gd
```

## 核心设计机制

1. **直连引擎翻译服务**：`LocalizationSystem` 直接调用引擎原生 `TranslationServer` 扫描已挂载区域表、计算区域相似度并切换活跃语种，零多余透传包装层。
2. **数据驱动开放区域字符串**：[`LocaleConfig`](types/locale_config.gd) 以开放标准区域标签 `default_locale` 与 `fallback_locale` 替代封闭语言枚举，新增任意语种或创意工坊语言包无需修改框架源码。
3. **启动匹配与幂等广播**：启动期按默认配置、系统区域与兜底区域依次匹配；`set_locale` 在语种实际变更时广播 [`EventBus.locale_changed`](../../runtime/autoload/event_bus.gd)。
