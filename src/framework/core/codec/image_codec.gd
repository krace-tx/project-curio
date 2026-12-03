class_name ImageCodec
extends RefCounted

## 图像与纹理二进制编解码纯函数工具类。[br]
##
## [b]模块定位与核心流程：[/b][br]
## 1. [b]零状态纯静态工具[/b]：直接完成 [Image]、[Texture2D] 与压缩图像字节流之间的双向转换，无瞬态对象分配；[br]
## 2. [b]魔数表驱动格式嗅探[/b]：通过文件头前 12 字节识别 PNG、JPG、WebP、BMP、KTX 与 SVG，避免盲试解码触发引擎错误日志；[br]
## 3. [b]依赖边界与跨介质解码[/b]：归属工具层，仅依赖 [Result] 与 [FileIO]，自动区分 [code]res://[/code] 导入资源与 [code]user://[/code] 原始缓存字节。


#region Constants

## 图像容器魔数签名表，每条记录定义目标格式、最小长度与首段特征字节。
const _MAGIC_RULES: Array[Dictionary] = [
	{"fmt": "png", "min_size": 8, "sig": [0x89, 0x50, 0x4E, 0x47]},
	{"fmt": "jpg", "min_size": 3, "sig": [0xFF, 0xD8, 0xFF]},
	{"fmt": "bmp", "min_size": 2, "sig": [0x42, 0x4D]},
	{"fmt": "ktx", "min_size": 12, "sig": [0xAB, 0x4B, 0x54, 0x58]},
]

## WebP RIFF 容器前缀特征字节。
const _WEBP_RIFF_SIG: Array[int] = [0x52, 0x49, 0x46, 0x46]
## WebP 格式标识特征字节。
const _WEBP_TAG_SIG: Array[int] = [0x57, 0x45, 0x42, 0x50]

#endregion


#region Public API

## 将 [Image] 或 [Texture2D] 编码为压缩图像二进制字节流，成功时返回携带 [PackedByteArray] 的 [Result]。
static func encode(value: Variant, format: String = "png", quality: float = 0.85) -> Result:
	if value is Image:
		return encode_image(value as Image, format, quality)
	if value is Texture2D:
		return encode_texture(value as Texture2D, format, quality)
	return Result.err("ImageCodec.encode failed: expected Image or Texture2D.")


## 将非空 [Image] 按目标格式编码为二进制字节流，支持 png、jpg、jpeg、webp 与 webp_lossy。
static func encode_image(image: Image, format: String = "png", quality: float = 0.85) -> Result:
	if image == null or image.is_empty():
		return Result.err("ImageCodec.encode_image failed: image is null or empty.")

	var fmt: String = format.strip_edges().to_lower()
	if fmt.is_empty():
		fmt = "png"

	var clamped_quality: float = clampf(quality, 0.01, 1.0)
	var bytes: PackedByteArray = PackedByteArray()
	match fmt:
		"png":
			bytes = image.save_png_to_buffer()
		"jpg", "jpeg":
			bytes = image.save_jpg_to_buffer(clamped_quality)
		"webp":
			bytes = image.save_webp_to_buffer(false)
		"webp_lossy":
			bytes = image.save_webp_to_buffer(true, clamped_quality)
		_:
			return Result.err("ImageCodec.encode_image failed: unsupported format '%s'." % fmt)

	if bytes.is_empty():
		return Result.err("ImageCodec.encode_image failed: buffer encoding returned empty.")
	return Result.ok(bytes)


## 从 [Texture2D] 提取 CPU 图像并编码为压缩二进制字节流。
static func encode_texture(texture: Texture2D, format: String = "png", quality: float = 0.85) -> Result:
	if texture == null:
		return Result.err("ImageCodec.encode_texture failed: texture is null.")
	var image: Image = texture.get_image()
	if image == null or image.is_empty():
		return Result.err("ImageCodec.encode_texture failed: texture has no readable CPU image data.")
	return encode_image(image, format, quality)


## 基于文件头魔数嗅探将二进制字节流还原为 [Image]，失败返回带错误信息的 [Result]。
static func decode_image(bytes: PackedByteArray) -> Result:
	if bytes.is_empty():
		return Result.err("ImageCodec.decode_image failed: bytes are empty.")

	var fmt: String = _sniff_format(bytes)
	if fmt.is_empty():
		return Result.err("ImageCodec.decode_image failed: unrecognized image magic header, size=%d." % bytes.size())

	var image: Image = Image.new()
	var err: Error = _load_buffer_by_format(image, fmt, bytes)
	if err != OK or image.is_empty():
		return Result.err("ImageCodec.decode_image failed: corrupted %s buffer, err=%s." % [fmt, error_string(err)])
	return Result.ok(image)


## 从二进制字节流还原 [ImageTexture]，失败透传底层解码错误。
static func decode_texture(bytes: PackedByteArray) -> Result:
	var img_res: Result = decode_image(bytes)
	if img_res.is_err():
		return img_res
	var tex: ImageTexture = ImageTexture.create_from_image(img_res.value as Image)
	if tex == null:
		return Result.err("ImageCodec.decode_texture failed: cannot create ImageTexture.")
	return Result.ok(tex)


## 从文件路径还原 [Image]；包内路径优先通过 [ResourceLoader] 读取编译纹理，外部与沙盒路径走字节魔数解码。
static func decode_image_path(path: String) -> Result:
	if path.is_empty():
		return Result.err("ImageCodec.decode_image_path failed: path is empty.")

	if path.begins_with("res://") and ResourceLoader.exists(path):
		var res: Resource = ResourceLoader.load(path)
		if res is Image:
			return Result.ok(res)
		if res is Texture2D:
			var img: Image = (res as Texture2D).get_image()
			if img != null and not img.is_empty():
				return Result.ok(img)

	var bytes_res: Result = FileIO.read_bytes(path)
	if bytes_res.is_err():
		return bytes_res
	return decode_image(bytes_res.value as PackedByteArray)


## 从文件路径还原 [Texture2D]；包内路径优先直接返回硬件纹理，外部路径经解码创建 [ImageTexture]。
static func decode_texture_path(path: String) -> Result:
	if path.is_empty():
		return Result.err("ImageCodec.decode_texture_path failed: path is empty.")

	if path.begins_with("res://") and ResourceLoader.exists(path):
		var res: Resource = ResourceLoader.load(path)
		if res is Texture2D:
			return Result.ok(res)
		if res is Image:
			return Result.ok(ImageTexture.create_from_image(res as Image))

	var img_res: Result = decode_image_path(path)
	if img_res.is_err():
		return img_res
	return Result.ok(ImageTexture.create_from_image(img_res.value as Image))

#endregion


#region Internal Magic Sniffing

## 按已识别的容器格式分发至对应的引擎原生缓冲区解码方法。
static func _load_buffer_by_format(image: Image, fmt: String, bytes: PackedByteArray) -> Error:
	match fmt:
		"png":
			return image.load_png_from_buffer(bytes)
		"jpg":
			return image.load_jpg_from_buffer(bytes)
		"webp":
			return image.load_webp_from_buffer(bytes)
		"bmp":
			return image.load_bmp_from_buffer(bytes)
		"ktx":
			return image.load_ktx_from_buffer(bytes)
		"svg":
			return image.load_svg_from_buffer(bytes)
		_:
			return ERR_FILE_UNRECOGNIZED


## 基于文件头特征字节识别图像容器格式，无法识别时返回空字符串。
static func _sniff_format(bytes: PackedByteArray) -> String:
	var size: int = bytes.size()
	if size < 2:
		return ""
	for rule: Dictionary in _MAGIC_RULES:
		if size >= int(rule["min_size"]) and _matches_bytes_at(bytes, 0, rule["sig"] as Array):
			return String(rule["fmt"])
	if size >= 12 and _matches_bytes_at(bytes, 0, _WEBP_RIFF_SIG) and _matches_bytes_at(bytes, 8, _WEBP_TAG_SIG):
		return "webp"
	if _is_svg_header(bytes):
		return "svg"
	return ""


## 逐字节校验缓冲区指定偏移处是否完全匹配特征签名。
static func _matches_bytes_at(bytes: PackedByteArray, offset: int, sig: Array) -> bool:
	for i: int in sig.size():
		if bytes[offset + i] != int(sig[i]):
			return false
	return true


## 检测前 256 字节文本头是否包含 SVG 或带 svg 节点的 XML 声明。
static func _is_svg_header(bytes: PackedByteArray) -> bool:
	if bytes.size() < 5 or bytes[0] != 0x3C:
		return false
	var head: String = bytes.slice(0, mini(bytes.size(), 256)).get_string_from_utf8().strip_edges().to_lower()
	return head.begins_with("<svg") or (head.begins_with("<?xml") and head.contains("<svg"))

#endregion
