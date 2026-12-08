class_name PatchManifestVerifier
extends RefCounted

## 远端清单拉取、Ed25519 签名验证、平台匹配与防回滚校验器。

#region Remote Fetch & Verification
## 依次遍历配置的清单镜像源拉取并校验远端清单，遇取消或降级回滚立即中止切流。
func fetch_and_verify_remote_async(
	net_client: BaseNetworkClient,
	config: PatchConfig,
	local_hwm_seq: int,
	token: CancellationToken = null
) -> Result:
	if net_client == null:
		return Result.err_code(PatchState.ERR_NOT_CONFIGURED, "BaseNetworkClient is not injected.")
	if config == null or config.manifest_urls.is_empty():
		return Result.err_code(PatchState.ERR_NOT_CONFIGURED, "No manifest URLs configured.")

	var last_err: Result = Result.err_code(PatchState.ERR_MANIFEST_FETCH, "Failed to fetch remote manifest.")
	for base_url: String in config.manifest_urls:
		if token != null and token.is_cancelled():
			return Result.err_code(PatchState.ERR_CANCELLED, "Manifest check cancelled.")
		var res: Result = await _fetch_from_single_mirror_async(net_client, base_url, config, local_hwm_seq, token)
		if res.is_ok():
			return res
		if res.error_code() == PatchState.ERR_CANCELLED or res.error_code() == PatchState.ERR_ROLLBACK_BLOCKED:
			return res
		last_err = res
	return last_err


## 从单个镜像拉取原始清单与签名文件，对未重序列化的原始字节执行验签、平台核对与高水位防回滚。
func _fetch_from_single_mirror_async(
	net_client: BaseNetworkClient,
	base_url: String,
	config: PatchConfig,
	local_hwm_seq: int,
	token: CancellationToken
) -> Result:
	var manifest_url: String = PatchResumableDownloader.join_url(base_url, config.manifest_filename)
	var json_res: Result = await _fetch_raw_bytes_async(net_client, manifest_url, config.stall_timeout_msec, token)
	if json_res.is_err():
		if json_res.error_code() == PatchState.ERR_CANCELLED:
			return json_res
		return Result.err_code(PatchState.ERR_MANIFEST_FETCH, json_res.error_message())
	var raw_bytes: PackedByteArray = json_res.value as PackedByteArray

	var sig_bytes: PackedByteArray = PackedByteArray()
	if not config.signature_filename.is_empty():
		var sig_url: String = PatchResumableDownloader.join_url(base_url, config.signature_filename)
		var sig_res: Result = await _fetch_raw_bytes_async(net_client, sig_url, config.stall_timeout_msec, token)
		if sig_res.is_err():
			if sig_res.error_code() == PatchState.ERR_CANCELLED:
				return sig_res
			if config.manifest_verifier_cb.is_valid():
				return Result.err_code(PatchState.ERR_MANIFEST_SIGNATURE, "Failed to fetch manifest signature.")
		else:
			sig_bytes = sig_res.value as PackedByteArray

	if config.manifest_verifier_cb.is_valid():
		if not bool(config.manifest_verifier_cb.call(raw_bytes, sig_bytes)):
			return Result.err_code(PatchState.ERR_MANIFEST_SIGNATURE, "Manifest signature verification failed.")

	var parse_res: Result = PatchManifest.from_bytes(raw_bytes, sig_bytes)
	if parse_res.is_err():
		return parse_res

	var manifest: PatchManifest = parse_res.value as PatchManifest
	if not config.platform.is_empty() and not manifest.platform.is_empty() and manifest.platform != config.platform:
		return Result.err_code(
			PatchState.ERR_MANIFEST_SCHEMA,
			"Manifest platform mismatch: expected %s, got %s." % [config.platform, manifest.platform]
		)
	if manifest.release_seq < local_hwm_seq:
		return Result.err_code(
			PatchState.ERR_ROLLBACK_BLOCKED,
			"Remote release_seq %d is lower than local high-watermark %d." % [manifest.release_seq, local_hwm_seq]
		)
	return Result.ok(manifest)


func _fetch_raw_bytes_async(
	net_client: BaseNetworkClient,
	url: String,
	stall_timeout_msec: int,
	token: CancellationToken
) -> Result:
	var res: Result = await net_client.http_bytes_async(url, stall_timeout_msec, PackedStringArray(), false, token)
	if res.is_err() and res.error_code() == NetworkError.CANCELLED:
		return Result.err_code(PatchState.ERR_CANCELLED, res.error_message())
	return res
#endregion
