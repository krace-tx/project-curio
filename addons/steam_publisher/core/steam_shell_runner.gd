@tool
class_name SteamShellRunner
extends RefCounted

## 跨平台非阻塞后台管道执行器与系统交互终端拉起器

const EXIT_MARKER: String = "__STEAM_PUB_EXIT:"


class Update extends RefCounted:
	var lines: PackedStringArray = PackedStringArray()
	var finished: bool = false
	var exit_code: int = 0


var _thread: Thread = null
var _mutex: Mutex = Mutex.new()
var _pending_lines: Array[String] = []
var _running: bool = false
var _active_pid: int = -1
var _last_exit_code: int = 0
var _finished_pending: bool = false


func is_running() -> bool:
	_mutex.lock()
	var state: bool = _running
	_mutex.unlock()
	return state


func start_pipe(shell_script: String) -> bool:
	if is_running():
		return false
	_reap_thread()
	_mutex.lock()
	_pending_lines.clear()
	_running = true
	_active_pid = -1
	_last_exit_code = -1
	_finished_pending = false
	_mutex.unlock()

	_thread = Thread.new()
	if _thread.start(_thread_entry.bind(shell_script)) != OK:
		_mutex.lock()
		_running = false
		_mutex.unlock()
		return false
	return true


func stop() -> void:
	_mutex.lock()
	var pid: int = _active_pid
	_mutex.unlock()
	if pid <= 0:
		return
	var unused: Array = []
	if SteamCmdLocator.is_windows_host():
		OS.execute("taskkill", PackedStringArray(["/T", "/F", "/PID", str(pid)]), unused, false)
	elif FileAccess.file_exists("/usr/bin/pkill"):
		OS.execute("/usr/bin/pkill", PackedStringArray(["-TERM", "-P", str(pid)]), unused, false)
	OS.kill(pid)
	_push_line(SteamEditorI18n.t(&"log.aborted"))


func poll_updates() -> Update:
	var out := Update.new()
	_mutex.lock()
	for line: String in _pending_lines:
		out.lines.append(line)
	_pending_lines.clear()
	if _finished_pending:
		out.finished = true
		out.exit_code = _last_exit_code
		_finished_pending = false
	_mutex.unlock()

	if out.finished:
		_reap_thread()
	return out


func shutdown() -> void:
	stop()
	_reap_thread()


static func launch_interactive_terminal(
	project_root: String,
	command_line: String,
	post_success_url: String
) -> bool:
	var gen_dir: String = project_root.path_join(SteamVdfRenderer.GENERATED_REL_DIR)
	DirAccess.make_dir_recursive_absolute(gen_dir)

	if SteamCmdLocator.is_windows_host():
		var bat_path: String = gen_dir.path_join("run_steam_upload.bat")
		var open_cmd: String = ""
		if not post_success_url.is_empty():
			open_cmd = "    start \"\" \"%s\"" % post_success_url
		var body: String = "\r\n".join([
			"@echo off",
			"chcp 65001 >nul",
			"cd /d \"%s\"" % project_root,
			command_line,
			"set EXIT_CODE=%ERRORLEVEL%",
			"if %EXIT_CODE% equ 0 (",
			"    echo.",
			"    echo SteamPipe 上传完成。",
			open_cmd,
			")",
			"echo.",
			"pause",
			"exit /b %EXIT_CODE%",
		])
		_write_script(bat_path, body)
		return OS.create_process("cmd.exe", PackedStringArray(["/c", "start", "", bat_path])) > 0

	if SteamCmdLocator.is_macos_host():
		var cmd_file: String = gen_dir.path_join("run_steam_upload.command")
		var web_cmd: String = ""
		if not post_success_url.is_empty():
			web_cmd = "    open '%s'" % post_success_url
		var sh_body: String = "\n".join([
			"#!/usr/bin/env bash",
			"cd '%s'" % project_root.replace("'", "'\"'\"'"),
			command_line,
			"EXIT_CODE=$?",
			"if [ $EXIT_CODE -eq 0 ]; then",
			"    echo ''",
			"    echo 'SteamPipe 上传完成。'",
			web_cmd,
			"fi",
			"echo ''",
			"read -n 1 -s -r -p '按任意键关闭终端...'",
			"exit $EXIT_CODE",
		])
		_write_script(cmd_file, sh_body)
		var unused: Array = []
		OS.execute("/bin/chmod", PackedStringArray(["+x", cmd_file]), unused, false)
		return OS.create_process("/usr/bin/open", PackedStringArray([cmd_file])) > 0

	var linux_sh: String = gen_dir.path_join("run_steam_upload.sh")
	_write_script(linux_sh, "#!/usr/bin/env bash\n" + command_line + "\nread -p 'Press Enter...' _\n")
	var dummy: Array = []
	OS.execute("/bin/chmod", PackedStringArray(["+x", linux_sh]), dummy, false)
	return OS.create_process("x-terminal-emulator", PackedStringArray(["-e", linux_sh])) > 0


static func _write_script(path: String, body: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_buffer(body.to_utf8_buffer())
		f.close()


func _reap_thread() -> void:
	if _thread != null and _thread.is_started():
		_thread.wait_to_finish()
		_thread = null


func _thread_entry(shell_script: String) -> void:
	var pipe: Dictionary = _spawn_pipe(shell_script)
	if pipe.is_empty() or not pipe.has("stdio"):
		_push_line(SteamEditorI18n.t(&"err.pipe_fail"))
		_finish_with_code(1)
		return
	_mutex.lock()
	_active_pid = int(pipe.get("pid", -1))
	_mutex.unlock()

	var stdio: FileAccess = pipe["stdio"] as FileAccess
	var rc: int = _drain_pipe(stdio)
	if stdio != null:
		stdio.close()
	_finish_with_code(rc)


func _spawn_pipe(shell_script: String) -> Dictionary:
	if SteamCmdLocator.is_windows_host():
		var ps_body: String = (
			"$ErrorActionPreference = 'Stop'\n$rc = 0\ntry {\n"
			+ shell_script
			+ "\n  if ($null -ne $LASTEXITCODE -and $LASTEXITCODE -ne 0) { $rc = $LASTEXITCODE }\n} catch {\n  Write-Output $_.Exception.Message\n  $rc = 1\n}\nWrite-Output ('"
			+ EXIT_MARKER
			+ "' + $rc)"
		)
		return OS.execute_with_pipe(
			"powershell.exe",
			PackedStringArray(["-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", ps_body])
		)
	var wrapped: String = "(\n" + shell_script + "\n) 2>&1\nprintf '\\n" + EXIT_MARKER + "%d\\n' $?"
	return OS.execute_with_pipe("/bin/bash", PackedStringArray(["-c", wrapped]))


func _drain_pipe(stdio: FileAccess) -> int:
	var state: Dictionary = {"exit_code": 1, "saw_marker": false}
	var buf := PackedByteArray()
	while stdio != null and stdio.is_open():
		var b: int = stdio.get_8()
		if stdio.get_error() != OK:
			break
		if b == 10 or b == 13:
			_consume_line(buf, state)
			if bool(state["saw_marker"]):
				break
		else:
			buf.append(b)
	if not bool(state["saw_marker"]):
		_consume_line(buf, state)
	return int(state["exit_code"])


func _consume_line(buf: PackedByteArray, state: Dictionary) -> void:
	if buf.is_empty():
		return
	var text: String = buf.get_string_from_utf8().strip_edges()
	buf.clear()
	if text.begins_with(EXIT_MARKER):
		state["exit_code"] = int(text.substr(EXIT_MARKER.length()).strip_edges())
		state["saw_marker"] = true
	elif not text.is_empty():
		_push_line(text)


func _push_line(line: String) -> void:
	_mutex.lock()
	_pending_lines.append(line)
	_mutex.unlock()


func _finish_with_code(code: int) -> void:
	_mutex.lock()
	_active_pid = -1
	_running = false
	_last_exit_code = code
	_finished_pending = true
	_mutex.unlock()
