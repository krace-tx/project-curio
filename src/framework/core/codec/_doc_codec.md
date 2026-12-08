# Core · Codec 内存参数契约与四位一体编解码器

> 纯内存对象序列化、深拷贝、图像字节流编解码与帧压缩底座，零磁盘与网络 I/O 依赖。

- [`base_params.gd`](base_params.gd)：`BaseParams` 通用数据实体基类，支持预编译属性模具缓存、递归 `to_dict` / `from_dict` / `clone` 与环路深度熔断。
- [`resource_codec.gd`](resource_codec.gd)：`ResourceCodec` 自定义 `Resource` 与 `Dictionary` 双向递归编解码与内存深拷贝器，最小信息熵写入 `_type` 标签。
- [`script_schema_registry.gd`](script_schema_registry.gd)：`ScriptSchemaRegistry` 全局类名双向映射、基类安全校验路径缓存与强类型数组及字典模具解析器。
- [`variant_codec.gd`](variant_codec.gd)：`VariantCodec` 纯无状态标量、向量、矩形、颜色与 `Packed*Array` 的 JSON 原语编解码器。
- [`image_codec.gd`](image_codec.gd)：`ImageCodec` 基于 12 字节文件头魔数嗅探的 `Image` / `Texture2D` 与压缩内存字节流双向编解码器。
- [`zstd_codec.gd`](zstd_codec.gd)：`ZstdCodec` 带 13 字节 `FWKZ` 精确原始长度头的内存二进制帧压缩与解压编解码器。
