@tool
class_name EnvWinCommandBuilder
extends RefCounted

## Windows PowerShell 平台安装与构建脚本生成器


static func build_for_item(item: EnvSyncReport.ComponentItem, contract: EnvSyncContract, paths: EnvSyncPaths) -> String:
	match item.action:
		EnvSyncReport.Action.ENABLE_ASTC:
			return "Write-Output 'ETC2 ASTC enabled in project.godot'"
		EnvSyncReport.Action.INSTALL_TEMPLATES:
			return _templates_cmd(contract)
		EnvSyncReport.Action.INSTALL_JDK:
			return "Write-Output '[Winget] Installing Microsoft OpenJDK %d...'\nwinget install --id Microsoft.OpenJDK.%d -e --accept-package-agreements --accept-source-agreements" % [contract.java_version, contract.java_version]
		EnvSyncReport.Action.INSTALL_CMDLINE:
			return _cmdline_tools_cmd(paths.resolved_android_sdk())
		EnvSyncReport.Action.INSTALL_ANDROID_PKG:
			var pkg: String = contract.android_package_for(item.id)
			return sdkmanager_cmd(paths.resolved_android_sdk(), paths.java_sdk_path, [pkg]) if not pkg.is_empty() else ""
		EnvSyncReport.Action.CREATE_KEYSTORE:
			return _keystore_cmd(paths.java_sdk_path, paths.resolved_keystore_path())
		EnvSyncReport.Action.INSTALL_MSVC:
			return "Write-Output '[Winget] Installing Visual Studio Build Tools...'\nwinget install --id Microsoft.VisualStudio.2022.BuildTools -e --override '--wait --passive --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended' --accept-package-agreements --accept-source-agreements"
		EnvSyncReport.Action.INSTALL_SCONS:
			return "Write-Output '[Pip] Installing scons...'\npython -m pip install --upgrade scons"
		EnvSyncReport.Action.INSTALL_EMSCRIPTEN:
			return _install_emscripten_cmd(paths.resolved_toolchain_root().path_join("emsdk"))
		EnvSyncReport.Action.SYNC_GODOT_SRC:
			return _sync_godot_src_cmd(paths.resolved_godot_src(contract), contract.git_tag)
		EnvSyncReport.Action.BUILD_SHIELD_WINDOWS:
			return _shield_build_cmd(paths, contract, "windows", "x86_64")
		EnvSyncReport.Action.BUILD_SHIELD_ANDROID:
			return _shield_build_cmd(paths, contract, "android", "")
		EnvSyncReport.Action.BUILD_SHIELD_WEB:
			return _shield_build_cmd(paths, contract, "web", "")
	return ""


static func sdkmanager_cmd(android_sdk: String, java_sdk: String, pkgs: Array[String]) -> String:
	var sdkm: String = android_sdk.path_join("cmdline-tools/latest/bin/sdkmanager.bat")
	var quoted: Array[String] = []
	for p: String in pkgs:
		if not p.is_empty():
			quoted.append("'%s'" % p)
	var lines: Array[String] = [
		"$env:ANDROID_HOME = '%s'" % android_sdk,
		"$env:ANDROID_SDK_ROOT = '%s'" % android_sdk,
	]
	if not java_sdk.is_empty():
		lines.append("$env:JAVA_HOME = '%s'" % java_sdk)
		lines.append("$env:PATH = '%s/bin;' + $env:PATH" % java_sdk)
	lines.append("if (!(Test-Path '%s')) { throw 'sdkmanager.bat not found. Install Cmdline Tools first.' }" % sdkm)
	lines.append("Write-Output '[SDKManager] Installing %s...'" % ", ".join(pkgs))
	lines.append("1..50 | ForEach-Object { 'y' } | & '%s' --sdk_root='%s' --licenses | Out-Null" % [sdkm, android_sdk])
	lines.append("1..50 | ForEach-Object { 'y' } | & '%s' --sdk_root='%s' %s" % [sdkm, android_sdk, " ".join(quoted)])
	return "\n".join(lines)


static func _templates_cmd(contract: EnvSyncContract) -> String:
	var url: String = "https://github.com/godotengine/godot-builds/releases/download/%s/Godot_v%s_export_templates.tpz" % [contract.git_tag, contract.git_tag]
	return "\n".join([
		"Write-Output '[Download] Fetching official export templates (%s)...'" % contract.git_tag,
		"$tmp = Join-Path $env:TEMP 'gd_tpz'",
		"New-Item -ItemType Directory -Force -Path '%s', $tmp | Out-Null" % contract.template_dir,
		"Invoke-WebRequest -Uri '%s' -OutFile (Join-Path $tmp 'tpl.zip')" % url,
		"Expand-Archive -Force -Path (Join-Path $tmp 'tpl.zip') -DestinationPath $tmp",
		"Copy-Item -Recurse -Force (Join-Path $tmp 'templates/*') '%s'" % contract.template_dir,
		"Remove-Item -Recurse -Force $tmp",
		"Write-Output '[Done] Official export templates installed'",
	])


static func _cmdline_tools_cmd(android_sdk: String) -> String:
	var url: String = "https://dl.google.com/android/repository/commandlinetools-win-11076708_latest.zip"
	return "\n".join([
		"Write-Output '[Download] Fetching Android cmdline-tools...'",
		"$tmp = Join-Path $env:TEMP 'gd_cmd'",
		"New-Item -ItemType Directory -Force -Path '%s/cmdline-tools', $tmp | Out-Null" % android_sdk,
		"Invoke-WebRequest -Uri '%s' -OutFile (Join-Path $tmp 'cmd.zip')" % url,
		"Expand-Archive -Force -Path (Join-Path $tmp 'cmd.zip') -DestinationPath $tmp",
		"if (Test-Path '%s/cmdline-tools/latest') { Remove-Item -Recurse -Force '%s/cmdline-tools/latest' }" % [android_sdk, android_sdk],
		"Move-Item -Path (Join-Path $tmp 'cmdline-tools') -Destination '%s/cmdline-tools/latest'" % android_sdk,
		"Remove-Item -Recurse -Force $tmp",
		"Write-Output '[Done] Android cmdline-tools installed'",
	])


static func _keystore_cmd(java_sdk: String, ks_path: String) -> String:
	var keytool_bin: String = java_sdk.path_join("bin/keytool.exe") if not java_sdk.is_empty() else "keytool"
	return "\n".join([
		"if (Test-Path '%s') { Write-Output '[Done] debug.keystore already exists'; exit 0 }" % ks_path,
		"Write-Output '[Keytool] Generating debug.keystore...'",
		"New-Item -ItemType Directory -Force -Path '%s' | Out-Null" % ks_path.get_base_dir(),
		"& '%s' -keyalg RSA -genkeypair -alias androiddebugkey -keypass android -keystore '%s' -storepass android -dname 'CN=Android Debug,O=Android,C=US' -validity 9999 -deststoretype pkcs12" % [keytool_bin, ks_path],
	])


static func _install_emscripten_cmd(emsdk_dir: String) -> String:
	var emsdk_bat: String = emsdk_dir.path_join("emsdk.bat")
	return "\n".join([
		"$emsdkDir = '%s'" % emsdk_dir,
		"$emsdkBat = '%s'" % emsdk_bat,
		"if (Test-Path $emsdkBat) {",
		"  Write-Output ('[Git] Updating emsdk in ' + $emsdkDir + '...')",
		"  git -C $emsdkDir pull --ff-only",
		"  if ($LASTEXITCODE -ne 0) { throw 'Failed to update emsdk' }",
		"} else {",
		"  if (Test-Path $emsdkDir) { Remove-Item -Recurse -Force $emsdkDir }",
		"  New-Item -ItemType Directory -Force -Path '%s' | Out-Null" % emsdk_dir.get_base_dir(),
		"  Write-Output ('[Git] Cloning emsdk into ' + $emsdkDir + '...')",
		"  git clone --depth 1 --progress https://github.com/emscripten-core/emsdk.git $emsdkDir",
		"  if ($LASTEXITCODE -ne 0) { throw 'Failed to clone emsdk' }",
		"}",
		"Write-Output '[Emsdk] Installing latest Emscripten SDK...'",
		"& $emsdkBat install latest",
		"if ($LASTEXITCODE -ne 0) { throw 'emsdk install latest failed' }",
		"& $emsdkBat activate latest --permanent",
		"if ($LASTEXITCODE -ne 0) { throw 'emsdk activate latest failed' }",
		"Write-Output ('[Done] Emscripten installed in ' + $emsdkDir)",
	])


static func _sync_godot_src_cmd(target_src: String, git_tag: String) -> String:
	return "\n".join([
		"$hasValidRepo = $false",
		"if (Test-Path '%s/.git') {" % target_src,
		"  $prevEap = $ErrorActionPreference",
		"  $ErrorActionPreference = 'Continue'",
		"  git -C '%s' rev-parse --verify HEAD *> $null" % target_src,
		"  $hasValidRepo = ($LASTEXITCODE -eq 0)",
		"  $ErrorActionPreference = $prevEap",
		"}",
		"if ($hasValidRepo) {",
		"  Write-Output '[Git] Fetching tag %s in %s...'" % [git_tag, target_src],
		"  git -C '%s' fetch --depth 1 --progress origin tag '%s'" % [target_src, git_tag],
		"  if ($LASTEXITCODE -ne 0) { throw 'git fetch failed' }",
		"  git -C '%s' checkout -f '%s'" % [target_src, git_tag],
		"  if ($LASTEXITCODE -ne 0) { throw 'git checkout failed' }",
		"} else {",
		"  if (Test-Path '%s') { Remove-Item -Recurse -Force '%s' }" % [target_src, target_src],
		"  New-Item -ItemType Directory -Force -Path '%s' | Out-Null" % target_src.get_base_dir(),
		"  Write-Output '[Git] Cloning Godot %s into %s...'" % [git_tag, target_src],
		"  git clone --depth 1 --progress --branch '%s' https://github.com/godotengine/godot.git '%s'" % [git_tag, target_src],
		"  if ($LASTEXITCODE -ne 0) { throw 'git clone failed' }",
		"}",
		"Write-Output '[Done] Godot source aligned to %s'" % git_tag,
	])


static func _shield_build_cmd(paths: EnvSyncPaths, contract: EnvSyncContract, platform: String, arch: String) -> String:
	var py_script: String = ProjectSettings.globalize_path("res://addons/shield_exporter/native/scripts/build_custom_templates.py")
	var key_path: String = paths.resolved_shield_key_path()
	var args: Array[String] = [
		"'%s'" % py_script,
		"--godot-src", "'%s'" % paths.resolved_godot_src(contract),
		"--branch", "'%s'" % contract.git_tag,
		"--clone",
		"--platform", "'%s'" % platform,
		"--out", "'%s'" % paths.resolved_shield_templates_dir(contract),
		"--key", "'%s'" % key_path,
		"--toolchain-root", "'%s'" % paths.resolved_toolchain_root(),
		"--android-sdk", "'%s'" % paths.resolved_android_sdk(),
	]
	if not arch.is_empty():
		args.append_array(["--arch", "'%s'" % arch])
	if not paths.java_sdk_path.is_empty():
		args.append_array(["--java-sdk", "'%s'" % paths.java_sdk_path])
	return "Write-Output '[Build] Building %s Shield export template...'\npython %s" % [platform, " ".join(args)]
