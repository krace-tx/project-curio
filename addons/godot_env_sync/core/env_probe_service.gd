@tool
class_name EnvProbeService
extends RefCounted

## 跨平台导出模板、SDK、NDK、宿主编译器与定制模板巡检服务


static func probe_items(contract: EnvSyncContract, paths: EnvSyncPaths) -> Array[EnvSyncReport.ComponentItem]:
	var items: Array[EnvSyncReport.ComponentItem] = []
	_probe_core(contract, items)
	_probe_android(contract, paths, items)
	if EnvHostProfile.supports_apple_sdk():
		_probe_apple(paths, items)
	if EnvHostProfile.supports_windows_native():
		_probe_windows_native(items)
	_probe_cross_toolchains(paths, items)
	_probe_shield_templates(contract, paths, items)
	return items


static func _probe_core(contract: EnvSyncContract, out_items: Array[EnvSyncReport.ComponentItem]) -> void:
	var tpl_dir: String = contract.template_dir
	var tpl_ok: bool = DirAccess.dir_exists_absolute(tpl_dir) and FileAccess.file_exists(tpl_dir.path_join("android_source.zip"))
	out_items.append(EnvSyncReport.ComponentItem.create(
		"Core", &"official_templates", "Export Templates", contract.template_version,
		EnvSyncReport.Status.READY if tpl_ok else EnvSyncReport.Status.MISSING,
		tpl_dir, EnvSyncReport.Action.INSTALL_TEMPLATES
	))
	var astc_ok: bool = EnvSettingsGateway.is_etc2_astc_enabled()
	out_items.append(EnvSyncReport.ComponentItem.create(
		"Core", &"etc2_astc", "ETC2 ASTC", "Enabled",
		EnvSyncReport.Status.READY if astc_ok else EnvSyncReport.Status.MISSING,
		"project.godot", EnvSyncReport.Action.ENABLE_ASTC
	))


static func _probe_android(contract: EnvSyncContract, paths: EnvSyncPaths, out_items: Array[EnvSyncReport.ComponentItem]) -> void:
	var sdk: String = paths.resolved_android_sdk()
	var jdk: String = paths.java_sdk_path

	var javac_bin: String = jdk.path_join("bin").path_join(EnvHostProfile.exe_name("javac"))
	var java_ok: bool = not jdk.is_empty() and FileAccess.file_exists(javac_bin)
	out_items.append(EnvSyncReport.ComponentItem.create(
		"Android", &"java_jdk", "Java JDK", "JDK %d" % contract.java_version,
		EnvSyncReport.Status.READY if java_ok else EnvSyncReport.Status.MISSING,
		jdk, EnvSyncReport.Action.INSTALL_JDK
	))

	var sdkm_path: String = sdk.path_join("cmdline-tools/latest/bin").path_join(EnvHostProfile.bat_name("sdkmanager"))
	var cmdline_ok: bool = not sdk.is_empty() and FileAccess.file_exists(sdkm_path)
	out_items.append(EnvSyncReport.ComponentItem.create(
		"Android", &"cmdline_tools", "Cmdline Tools", "latest",
		EnvSyncReport.Status.READY if cmdline_ok else EnvSyncReport.Status.MISSING,
		sdkm_path if cmdline_ok else sdk, EnvSyncReport.Action.INSTALL_CMDLINE
	))

	_append_android_dir(out_items, &"android_platform", "Android Platform", "android-%d" % contract.compile_sdk, sdk, "platforms/android-%d" % contract.compile_sdk)
	_append_android_dir(out_items, &"build_tools", "Build Tools", contract.build_tools, sdk, "build-tools/" + contract.build_tools)
	_append_android_dir(out_items, &"android_ndk", "Android NDK", contract.ndk_version, sdk, "ndk/" + contract.ndk_version)
	_append_android_dir(out_items, &"android_cmake", "Android CMake", contract.cmake_version, sdk, "cmake/" + contract.cmake_version)

	var keystore_path: String = paths.resolved_keystore_path()
	var ks_ok: bool = FileAccess.file_exists(keystore_path)
	out_items.append(EnvSyncReport.ComponentItem.create(
		"Android", &"debug_keystore", "Debug Keystore", "debug.keystore",
		EnvSyncReport.Status.READY if ks_ok else EnvSyncReport.Status.MISSING,
		keystore_path, EnvSyncReport.Action.CREATE_KEYSTORE
	))


static func _append_android_dir(
	out_items: Array[EnvSyncReport.ComponentItem],
	id: StringName,
	title: String,
	required_ver: String,
	sdk_root: String,
	rel_dir: String
) -> void:
	var full_dir: String = sdk_root.path_join(rel_dir)
	var exists: bool = not sdk_root.is_empty() and DirAccess.dir_exists_absolute(full_dir)
	out_items.append(EnvSyncReport.ComponentItem.create(
		"Android", id, title, required_ver,
		EnvSyncReport.Status.READY if exists else EnvSyncReport.Status.MISSING,
		full_dir, EnvSyncReport.Action.INSTALL_ANDROID_PKG
	))


static func _probe_apple(paths: EnvSyncPaths, out_items: Array[EnvSyncReport.ComponentItem]) -> void:
	var clang_path: String = EnvHostProfile.which("clang++")
	out_items.append(EnvSyncReport.ComponentItem.create(
		"Apple", &"xcode_cli", "Xcode CLI", "AppleClang",
		EnvSyncReport.Status.READY if not clang_path.is_empty() else EnvSyncReport.Status.MISSING,
		clang_path, EnvSyncReport.Action.NONE
	))
	var ios_sdk: String = EnvHostProfile.exec_stdout("xcrun", PackedStringArray(["--sdk", "iphoneos", "--show-sdk-path"]))
	out_items.append(EnvSyncReport.ComponentItem.create(
		"Apple", &"ios_sdk", "iOS SDK", "iphoneos",
		EnvSyncReport.Status.READY if not ios_sdk.is_empty() else EnvSyncReport.Status.OPTIONAL,
		ios_sdk, EnvSyncReport.Action.NONE
	))
	var vk_path: String = _probe_vulkan_sdk(paths)
	out_items.append(EnvSyncReport.ComponentItem.create(
		"Apple", &"vulkan_sdk", "Vulkan SDK", "MoltenVK",
		EnvSyncReport.Status.READY if not vk_path.is_empty() else EnvSyncReport.Status.OPTIONAL,
		vk_path if not vk_path.is_empty() else paths.resolved_vulkan_sdk_base(),
		EnvSyncReport.Action.INSTALL_VULKAN_SDK
	))


static func _probe_windows_native(out_items: Array[EnvSyncReport.ComponentItem]) -> void:
	var msvc_path: String = _probe_msvc()
	out_items.append(EnvSyncReport.ComponentItem.create(
		"Windows", &"msvc_tools", "MSVC Tools", "VS 2022+",
		EnvSyncReport.Status.READY if not msvc_path.is_empty() else EnvSyncReport.Status.OPTIONAL,
		msvc_path, EnvSyncReport.Action.INSTALL_MSVC
	))
	var scons_path: String = EnvHostProfile.which("scons")
	out_items.append(EnvSyncReport.ComponentItem.create(
		"Windows", &"scons_cli", "SCons", "4.x",
		EnvSyncReport.Status.READY if not scons_path.is_empty() else EnvSyncReport.Status.OPTIONAL,
		scons_path, EnvSyncReport.Action.INSTALL_SCONS
	))


static func _probe_cross_toolchains(paths: EnvSyncPaths, out_items: Array[EnvSyncReport.ComponentItem]) -> void:
	if EnvHostProfile.supports_mingw_cross():
		var mingw_path: String = EnvHostProfile.which("x86_64-w64-mingw32-g++")
		out_items.append(EnvSyncReport.ComponentItem.create(
			"Cross Toolchains", &"mingw", "MinGW-w64", "mingw-w64",
			EnvSyncReport.Status.READY if not mingw_path.is_empty() else EnvSyncReport.Status.OPTIONAL,
			mingw_path, EnvSyncReport.Action.INSTALL_MINGW
		))
	var emcc_path: String = _probe_emscripten(paths)
	out_items.append(EnvSyncReport.ComponentItem.create(
		"Cross Toolchains", &"emscripten", "Emscripten", "emscripten",
		EnvSyncReport.Status.READY if not emcc_path.is_empty() else EnvSyncReport.Status.OPTIONAL,
		emcc_path, EnvSyncReport.Action.INSTALL_EMSCRIPTEN
	))


static func _probe_emscripten(paths: EnvSyncPaths) -> String:
	var emcc_bin: String = EnvHostProfile.bat_name("emcc")
	var which_emcc: String = EnvHostProfile.which(emcc_bin)
	if not which_emcc.is_empty():
		return which_emcc
	var env_emsdk: String = OS.get_environment("EMSDK").strip_edges().replace("\\", "/")
	if not env_emsdk.is_empty():
		var cand: String = env_emsdk.path_join("upstream/emscripten").path_join(emcc_bin)
		if FileAccess.file_exists(cand):
			return cand
	var managed_cand: String = paths.resolved_toolchain_root().path_join("emsdk/upstream/emscripten").path_join(emcc_bin)
	if FileAccess.file_exists(managed_cand):
		return managed_cand
	return ""


static func _probe_shield_templates(contract: EnvSyncContract, paths: EnvSyncPaths, out_items: Array[EnvSyncReport.ComponentItem]) -> void:
	if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path("res://addons/shield_exporter")):
		return
	var key_path: String = paths.resolved_shield_key_path()
	var key_ok: bool = EnvShieldKeyService.is_valid_key_file(key_path)
	out_items.append(EnvSyncReport.ComponentItem.create(
		"Shield Templates", &"shield_master_key", "Master Key", "master.skey",
		EnvSyncReport.Status.READY if key_ok else EnvSyncReport.Status.MISSING,
		key_path, EnvSyncReport.Action.SETUP_SHIELD_KEY
	))
	var src_item: EnvSyncReport.ComponentItem = _probe_godot_source(paths.resolved_godot_src(contract), contract.git_tag)
	out_items.append(src_item)
	var tpl_out: String = paths.resolved_shield_templates_dir(contract)
	var project_root: String = ProjectSettings.globalize_path("res://")
	var expected_fp: Dictionary = EnvShieldManifestChecker.fetch_expected_fingerprint(project_root, key_path)
	var manifest: Dictionary = EnvShieldManifestChecker.load_manifest(tpl_out)
	for plat: StringName in EnvHostProfile.shield_target_platforms():
		out_items.append(_probe_shield_target(plat, contract.git_tag, tpl_out, expected_fp, manifest))


static func _probe_shield_target(
	plat: StringName,
	git_tag: String,
	tpl_out: String,
	expected_fp: Dictionary,
	manifest: Dictionary
) -> EnvSyncReport.ComponentItem:
	var st: EnvSyncReport.Status = EnvShieldManifestChecker.check_platform(plat, git_tag, tpl_out, expected_fp, manifest)
	match plat:
		&"macos":
			return EnvSyncReport.ComponentItem.create("Shield Templates", &"shield_macos", "macOS Template", git_tag, st, tpl_out, EnvSyncReport.Action.BUILD_SHIELD_MACOS)
		&"ios":
			return EnvSyncReport.ComponentItem.create("Shield Templates", &"shield_ios", "iOS Template", git_tag, st, tpl_out, EnvSyncReport.Action.BUILD_SHIELD_IOS)
		&"windows":
			return EnvSyncReport.ComponentItem.create("Shield Templates", &"shield_windows", "Windows Template", git_tag, st, tpl_out, EnvSyncReport.Action.BUILD_SHIELD_WINDOWS)
		&"linuxbsd":
			return EnvSyncReport.ComponentItem.create("Shield Templates", &"shield_linux", "Linux Template", git_tag, st, tpl_out, EnvSyncReport.Action.BUILD_SHIELD_LINUX)
		&"web":
			return EnvSyncReport.ComponentItem.create("Shield Templates", &"shield_web", "Web Template", git_tag, st, tpl_out, EnvSyncReport.Action.BUILD_SHIELD_WEB)
		_:
			return EnvSyncReport.ComponentItem.create("Shield Templates", &"shield_android", "Android Template", git_tag, st, tpl_out, EnvSyncReport.Action.BUILD_SHIELD_ANDROID)


static func _probe_godot_source(godot_src: String, expected_tag: String) -> EnvSyncReport.ComponentItem:
	var status: EnvSyncReport.Status = EnvSyncReport.Status.OPTIONAL
	var detail: String = godot_src
	if not godot_src.is_empty() and DirAccess.dir_exists_absolute(godot_src.path_join(".git")):
		var cur_ref: String = EnvHostProfile.exec_stdout("git", PackedStringArray(["-C", godot_src, "describe", "--tags", "--always"]))
		if cur_ref == expected_tag:
			status = EnvSyncReport.Status.READY
		else:
			status = EnvSyncReport.Status.OUTDATED
			detail = "%s @ %s" % [godot_src, cur_ref]
	return EnvSyncReport.ComponentItem.create(
		"Shield Templates", &"godot_src", "Engine Source", expected_tag,
		status, detail, EnvSyncReport.Action.SYNC_GODOT_SRC
	)


static func _probe_vulkan_sdk(paths: EnvSyncPaths) -> String:
	var explicit: String = paths.vulkan_sdk_path.strip_edges()
	if not explicit.is_empty() and FileAccess.file_exists(explicit.path_join("macOS/lib/MoltenVK.xcframework/Info.plist")):
		return explicit
	var managed_latest: String = EnvHostProfile.latest_subdir(paths.resolved_toolchain_root().path_join("vulkan-sdk"))
	if not managed_latest.is_empty() and DirAccess.dir_exists_absolute(managed_latest.path_join("macOS")):
		return managed_latest
	var env_vk: String = OS.get_environment("VULKAN_SDK").strip_edges()
	if not env_vk.is_empty() and DirAccess.dir_exists_absolute(env_vk):
		return env_vk
	return EnvHostProfile.latest_subdir(EnvHostProfile.home_dir().path_join("VulkanSDK"))


static func _probe_msvc() -> String:
	var cl: String = EnvHostProfile.which("cl.exe")
	if not cl.is_empty():
		return cl
	var vswhere: String = "C:/Program Files (x86)/Microsoft Visual Studio/Installer/vswhere.exe"
	if FileAccess.file_exists(vswhere):
		var inst: String = EnvHostProfile.exec_stdout(vswhere, PackedStringArray(["-latest", "-products", "*", "-requires", "Microsoft.VisualStudio.Component.VC.Tools.x86.x64", "-property", "installationPath"]))
		if not inst.is_empty():
			return inst.replace("\\", "/")
	return ""
