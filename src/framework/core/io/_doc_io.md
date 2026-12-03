# Core · IO 沙盒文件系统与密码学原语

> 统一收口沙盒目录拓扑、零 `DirAccess` 文件原子读写、摘要签名与认证加密信封，内部保持 `FileIO -> {SandboxFS, CryptoCipher -> CryptoDigest, ZstdCodec}` 无环依赖。

- [`sandbox_fs.gd`](sandbox_fs.gd)：`SandboxFS` 统一维护 `user://config`、`user://saves`、`user://cache`、`user://tmp`、`user://logs` 沙盒路径常量、目录树生命周期、条目移动删除与 `.spck` 封包资源实体化，是全工程唯一豁免 `R21` 调用 `DirAccess` 的底层门面。
- [`file_io.gd`](file_io.gd)：`FileIO` 提供文本、字节、JSON、压缩与加密文件原子读写、文件哈希与头部页缓存预热，文件条目删除复制重命名委托 `SandboxFS`，自身零裸调 `DirAccess`。
- [`crypto_digest.gd`](crypto_digest.gd)：`CryptoDigest` 提供 MD5、SHA-256、RFC 2104 HMAC-SHA256、恒定时间比对、CSPRNG、设备绑定密钥派生与 HTTP 请求规范化签名。
- [`crypto_cipher.gd`](crypto_cipher.gd)：`CryptoCipher` 实现 `AES-256-CBC + PKCS#7 + HMAC-SHA256` 认证加密信封 `FWKE` 的字节流与 Base64 文本加解密。
