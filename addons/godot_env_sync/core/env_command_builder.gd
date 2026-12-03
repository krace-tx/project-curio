@tool
class_name EnvCommandBuilder
extends RefCounted

## 跨平台纯无副作用安装脚本生成器


static func build_for_item(item: EnvSyncReport.ComponentItem, contract: EnvSyncContract, paths: EnvSyncPaths) -> String:
	if item == null or contract == null or paths == null:
		return ""
	if EnvHostProfile.is_windows():
		return EnvWinCommandBuilder.build_for_item(item, contract, paths)
	match item.action:
		EnvSyncReport.Action.ENABLE_ASTC:
			return "echo 'ETC2 ASTC enabled in project.godot'"
		EnvSyncReport.Action.INSTALL_TEMPLATES:
			return _templates_cmd(contract)
		EnvSyncReport.Action.INSTALL_JDK:
			return _brew_install_cmd("openjdk@%d" % contract.java_version)
		EnvSyncReport.Action.INSTALL_CMDLINE:
			return _cmdline_tools_cmd(paths.resolved_android_sdk())
		EnvSyncReport.Action.INSTALL_ANDROID_PKG:
			var pkg: String = contract.android_package_for(item.id)
			return _sdkmanager_cmd(paths.resolved_android_sdk(), paths.java_sdk_path, [pkg]) if not pkg.is_empty() else ""
		EnvSyncReport.Action.CREATE_KEYSTORE:
			return _keystore_cmd(paths.java_sdk_path, paths.resolved_keystore_path())
		EnvSyncReport.Action.INSTALL_MINGW:
			return _brew_install_cmd("mingw-w64")
		EnvSyncReport.Action.INSTALL_EMSCRIPTEN:
			return _brew_install_cmd("emscripten")
		EnvSyncReport.Action.INSTALL_VULKAN_SDK:
			return _vulkan_sdk_cmd(paths.resolved_toolchain_root().path_join("vulkan-sdk"))
		EnvSyncReport.Action.SYNC_GODOT_SRC:
			return _sync_godot_src_cmd(paths.resolved_godot_src(contract), contract.git_tag)
		EnvSyncReport.Action.BUILD_SHIELD_MACOS:
			return _shield_build_cmd(paths, contract, "macos", "universal")
		EnvSyncReport.Action.BUILD_SHIELD_WINDOWS:
			return _shield_build_cmd(paths, contract, "windows", "x86_64")
		EnvSyncReport.Action.BUILD_SHIELD_LINUX:
			return _shield_build_cmd(paths, contract, "linuxbsd", "x86_64")
		EnvSyncReport.Action.BUILD_SHIELD_ANDROID:
			return _shield_build_cmd(paths, contract, "android", "")
		EnvSyncReport.Action.BUILD_SHIELD_IOS:
			return _shield_build_cmd(paths, contract, "ios", "")
		EnvSyncReport.Action.BUILD_SHIELD_WEB:
			return _shield_build_cmd(paths, contract, "web", "")
	return ""


static func is_shield_build_action(action: EnvSyncReport.Action) -> bool:
	return action in [
		EnvSyncReport.Action.BUILD_SHIELD_MACOS,
		EnvSyncReport.Action.BUILD_SHIELD_WINDOWS,
		EnvSyncReport.Action.BUILD_SHIELD_LINUX,
		EnvSyncReport.Action.BUILD_SHIELD_ANDROID,
		EnvSyncReport.Action.BUILD_SHIELD_IOS,
		EnvSyncReport.Action.BUILD_SHIELD_WEB,
	]


static func build_align_all(report: EnvSyncReport) -> String:
	if report == null or report.contract == null or report.paths == null:
		return ""
	var steps: Array[String] = []
	var android_pkgs: Array[String] = []
	for item: EnvSyncReport.ComponentItem in report.items:
		if not item.needs_attention() or not item.is_actionable():
			continue
		if item.action == EnvSyncReport.Action.ENABLE_ASTC or item.action == EnvSyncReport.Action.SETUP_SHIELD_KEY or is_shield_build_action(item.action):
			continue
		if item.action == EnvSyncReport.Action.INSTALL_ANDROID_PKG:
			var pkg: String = report.contract.android_package_for(item.id)
			if not pkg.is_empty():
				android_pkgs.append(pkg)
		else:
			var single: String = build_for_item(item, report.contract, report.paths)
			if not single.is_empty():
				steps.append(single)
	if not android_pkgs.is_empty():
		var sdk: String = report.paths.resolved_android_sdk()
		var jdk: String = report.paths.java_sdk_path
		steps.append(EnvWinCommandBuilder.sdkmanager_cmd(sdk, jdk, android_pkgs) if EnvHostProfile.is_windows() else _sdkmanager_cmd(sdk, jdk, android_pkgs))
	return "\n".join(steps)


static func _templates_cmd(contract: EnvSyncContract) -> String:
	var tpz_url: String = "https://github.com/godotengine/godot-builds/releases/download/%s/Godot_v%s_export_templates.tpz" % [contract.git_tag, contract.git_tag]
	return "\n".join([
		"set -e",
		"echo '[Download] Fetching official export templates (%s)...'" % contract.git_tag,
		"mkdir -p \"%s\" /tmp/gd_tpz" % contract.template_dir,
		"curl -fL --progress-bar \"%s\" -o /tmp/gd_tpz/tpl.tpz" % tpz_url,
		"echo '[Extract] Unpacking export templates...'",
		"unzip -q -o /tmp/gd_tpz/tpl.tpz -d /tmp/gd_tpz",
		"cp -Rf /tmp/gd_tpz/templates/* \"%s/\"" % contract.template_dir,
		"rm -rf /tmp/gd_tpz",
		"echo '[Done] Official export templates installed'",
	])


static func _cmdline_tools_cmd(android_sdk: String) -> String:
	var arch_tag: String = "mac_arm64" if Engine.get_architecture_name().contains("arm64") else "mac_x86_64"
	var zip_url: String = "https://dl.google.com/android/repository/commandlinetools-%s-16111833_latest.zip" % arch_tag
	return "\n".join([
		"set -e",
		"echo '[Download] Fetching Android cmdline-tools...'",
		"mkdir -p \"%s/cmdline-tools\" /tmp/gd_cmd" % android_sdk,
		"curl -fL --progress-bar \"%s\" -o /tmp/gd_cmd/cmd.zip" % zip_url,
		"echo '[Extract] Installing cmdline-tools/latest...'",
		"unzip -q -o /tmp/gd_cmd/cmd.zip -d /tmp/gd_cmd",
		"rm -rf \"%s/cmdline-tools/latest\"" % android_sdk,
		"mv /tmp/gd_cmd/cmdline-tools \"%s/cmdline-tools/latest\"" % android_sdk,
		"rm -rf /tmp/gd_cmd",
		"echo '[Done] Android cmdline-tools installed'",
	])


static func _keystore_cmd(java_sdk: String, ks_path: String) -> String:
	var keytool_bin: String = java_sdk.path_join("bin/keytool") if not java_sdk.is_empty() else "keytool"
	return "\n".join([
		"set -e",
		"if [ -f \"%s\" ]; then" % ks_path,
		"  echo '[Done] debug.keystore already exists'",
		"  exit 0",
		"fi",
		"echo '[Keytool] Generating debug.keystore...'",
		"mkdir -p \"%s\"" % ks_path.get_base_dir(),
		"\"%s\" -keyalg RSA -genkeypair -alias androiddebugkey -keypass android -keystore \"%s\" -storepass android -dname \"CN=Android Debug,O=Android,C=US\" -validity 9999 -deststoretype pkcs12" % [keytool_bin, ks_path],
	])


static func _brew_install_cmd(formula: String) -> String:
	return "\n".join([
		"export PATH=\"/opt/homebrew/bin:/usr/local/bin:$PATH\"",
		"export HOMEBREW_NO_AUTO_UPDATE=1",
		"echo '[Brew] Installing %s...'" % formula,
		"brew install %s" % formula,
	])


static func _vulkan_sdk_cmd(vulkan_base_dir: String) -> String:
	return "\n".join([
		"set -e",
		"echo '[Deps] Fetching latest macOS Vulkan SDK metadata...'",
		"VK_VER=$(curl -fsSL https://sdk.lunarg.com/sdk/download/latest/mac/config.json | python3 -c 'import json,sys; print(json.load(sys.stdin)[\"version\"])')",
		"TARGET_DIR=\"%s/${VK_VER}\"" % vulkan_base_dir,
		"if [ -d \"${TARGET_DIR}/macOS\" ]; then echo \"[Done] Vulkan SDK ${VK_VER} already installed at ${TARGET_DIR}\"; exit 0; fi",
		"mkdir -p \"%s\"" % vulkan_base_dir,
		"curl -fL --progress-bar https://sdk.lunarg.com/sdk/download/latest/mac/vulkan-sdk.zip -o /tmp/vulkan-sdk.zip",
		"rm -rf \"/tmp/vulkansdk-macOS-${VK_VER}.app\"",
		"unzip -q -o /tmp/vulkan-sdk.zip -d /tmp",
		"\"/tmp/vulkansdk-macOS-${VK_VER}.app/Contents/MacOS/vulkansdk-macOS-${VK_VER}\" --root \"${TARGET_DIR}\" --accept-licenses --default-answer --confirm-command install",
		"rm -rf \"/tmp/vulkansdk-macOS-${VK_VER}.app\" /tmp/vulkan-sdk.zip",
		"echo \"[Done] Vulkan SDK installed -> ${TARGET_DIR}\"",
	])


static func _sync_godot_src_cmd(target_src: String, git_tag: String) -> String:
	return "\n".join([
		"set -e",
		"if [ -d \"%s/.git\" ]; then" % target_src,
		"  echo '[Git] Fetching tag %s in %s...'" % [git_tag, target_src],
		"  git -C \"%s\" fetch --depth 1 --progress origin tag \"%s\"" % [target_src, git_tag],
		"  git -C \"%s\" checkout -f \"%s\"" % [target_src, git_tag],
		"else",
		"  mkdir -p \"%s\"" % target_src.get_base_dir(),
		"  echo '[Git] Cloning Godot %s into %s...'" % [git_tag, target_src],
		"  git clone --depth 1 --progress --branch \"%s\" https://github.com/godotengine/godot.git \"%s\"" % [git_tag, target_src],
		"fi",
		"echo '[Done] Godot source aligned to %s'" % git_tag,
	])


static func _shield_build_cmd(paths: EnvSyncPaths, contract: EnvSyncContract, platform: String, arch: String) -> String:
	var py_script: String = ProjectSettings.globalize_path("res://addons/shield_exporter/native/scripts/build_custom_templates.py")
	var key_path: String = paths.resolved_shield_key_path()
	var args: Array[String] = [
		"\"%s\"" % py_script,
		"--godot-src", "\"%s\"" % paths.resolved_godot_src(contract),
		"--branch", "\"%s\"" % contract.git_tag,
		"--clone",
		"--platform", "\"%s\"" % platform,
		"--out", "\"%s\"" % paths.resolved_shield_templates_dir(contract),
		"--key", "\"%s\"" % key_path,
		"--toolchain-root", "\"%s\"" % paths.resolved_toolchain_root(),
		"--android-sdk", "\"%s\"" % paths.resolved_android_sdk(),
	]
	if not arch.is_empty():
		args.append_array(["--arch", "\"%s\"" % arch])
	if not paths.java_sdk_path.is_empty():
		args.append_array(["--java-sdk", "\"%s\"" % paths.java_sdk_path])
	if platform == "macos" and not paths.vulkan_sdk_path.is_empty():
		args.append_array(["--vulkan-sdk", "\"%s\"" % paths.vulkan_sdk_path])
	return "\n".join([
		"set -e",
		"echo '[Build] Building %s Shield export template...'" % platform,
		"python3 %s" % " ".join(args),
	])


static func _sdkmanager_cmd(android_sdk: String, java_sdk: String, pkgs: Array[String]) -> String:
	var quoted: Array[String] = []
	for p: String in pkgs:
		if not p.is_empty():
			quoted.append("\"%s\"" % p)
	var sdkm: String = android_sdk.path_join("cmdline-tools/latest/bin/sdkmanager")
	var lines: Array[String] = [
		"set -e",
		"export ANDROID_HOME=\"%s\"" % android_sdk,
		"export ANDROID_SDK_ROOT=\"%s\"" % android_sdk,
	]
	if not java_sdk.is_empty():
		lines.append("export JAVA_HOME=\"%s\"" % java_sdk)
		lines.append("export PATH=\"%s/bin:$PATH\"" % java_sdk)
	lines.append("if [ ! -x \"%s\" ]; then echo '[Error] sdkmanager not found. Install Cmdline Tools first.'; exit 1; fi" % sdkm)
	var joined: String = " ".join(quoted)
	lines.append("echo '[SDKManager] Installing %s...'" % joined.replace("\"", ""))
	lines.append("(yes || true) | \"%s\" --sdk_root=\"%s\" --licenses >/dev/null 2>&1 || true" % [sdkm, android_sdk])
	lines.append("(yes || true) | \"%s\" --sdk_root=\"%s\" %s" % [sdkm, android_sdk, joined])
	return "\n".join(lines)
