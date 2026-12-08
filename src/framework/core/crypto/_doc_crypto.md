# Core · Crypto 密码学摘要、认证加密与随机标识

> 纯内存无状态密码学底座，零磁盘与网络 I/O 依赖。

- [`crypto_digest.gd`](crypto_digest.gd)：`CryptoDigest` 提供 MD5、SHA-256、RFC 2104 HMAC-SHA256、恒定时间比对、CSPRNG 与设备绑定密钥派生。
- [`crypto_cipher.gd`](crypto_cipher.gd)：`CryptoCipher` 实现 `AES-256-CBC + PKCS#7 + HMAC-SHA256` 防篡改认证加密信封 `FWKE`。
- [`uuid.gd`](uuid.gd)：`Uuid` 基于密码学随机源的 RFC 4122 UUID v4 生成器与 22 字符 `base64url` 短码互转工具。
