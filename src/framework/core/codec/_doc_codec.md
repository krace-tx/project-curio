# Core · Codec 参数契约与全栈编解码器

> 统一收口强类型参数实体、自定义 `Resource` 序列化与深拷贝、脚本 Schema 注册表、Variant 原语编解码、图像编解码与 ZSTD 内存帧压缩。

- [`base_params.gd`](base_params.gd)：`BaseParams` 通用数据实体基类，支持预编译属性模具缓存、递归 `to_dict` / `from_dict` / `clone` 与环路深度熔断。
- [`resource_codec.gd`](resource_codec.gd)：`ResourceCodec` 自定义 `Resource` 与 `Dictionary` 双向递归编解码与内存深拷贝器，最小信息熵写入 `_type` 标签。
- [`script_schema_registry.gd`](script_schema_registry.gd)：`ScriptSchemaRegistry` 全局类名双向映射、基类安全校验路径缓存与强类型数组/字典模具解析器。
- [`variant_codec.gd`](variant_codec.gd)：`VariantCodec` 纯无状态标量、向量、矩形、颜色与 `Packed*Array` 的 JSON 原语编解码器。
- [`image_codec.gd`](image_codec.gd)：`ImageCodec` 基于 12 字节文件头魔数表的 `Image` / `Texture2D` 与压缩字节流双向编解码器。
- [`zstd_codec.gd`](zstd_codec.gd)：`ZstdCodec` 带 13 字节 `FWKZ` 精确原始长度头的内存二进制帧压缩与解压编解码器。
