@tool
class_name EnvShellRunner
extends RefCounted

## 跨平台非阻塞后台 Shell 管道执行器

const EXIT_MARKER: String = "__ENV_SYNC_EXIT:"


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
	var running: bool = _running
	_mutex.unlock()
	return running


func start(shell_script: String) -> bool:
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
	var err: Error = _thread.start(_thread_entry.bind(shell_script))
	if err != OK:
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
	if EnvHostProfile.is_windows():
		OS.execute("taskkill", PackedStringArray(["/T", "/F", "/PID", str(pid)]), unused, false)
	elif FileAccess.file_exists("/usr/bin/pkill"):
		OS.execute("/usr/bin/pkill", PackedStringArray(["-TERM", "-P", str(pid)]), unused, false)
	OS.kill(pid)
	_push_line("[Aborted] Task stopped")


func poll_updates() -> Update:
	var update := Update.new()
	_mutex.lock()
	for line: String in _pending_lines:
		update.lines.append(line)
	_pending_lines.clear()
	if _finished_pending:
		update.finished = true
		update.exit_code = _last_exit_code
		_finished_pending = false
	_mutex.unlock()

	if update.finished:
		_reap_thread()
	return update


func shutdown() -> void:
	stop()
	_reap_thread()


func _reap_thread() -> void:
	if _thread != null and _thread.is_started():
		_thread.wait_to_finish()
		_thread = null


func _thread_entry(shell_script: String) -> void:
	var pipe: Dictionary = _spawn_shell_pipe(shell_script)
	if pipe.is_empty() or not pipe.has("stdio"):
		_push_line("[Error] Failed to spawn subprocess pipe")
		_finish_with_code(1)
		return

	_mutex.lock()
	_active_pid = int(pipe.get("pid", -1))
	_mutex.unlock()

	var stdio: FileAccess = pipe["stdio"] as FileAccess
	var parsed_exit: int = _drain_pipe(stdio)
	if stdio != null:
		stdio.close()
	_finish_with_code(parsed_exit)


func _spawn_shell_pipe(shell_script: String) -> Dictionary:
	if EnvHostProfile.is_windows():
		var ps_body: String = "$ErrorActionPreference = 'Stop'\n$rc = 0\ntry {\n" + shell_script + "\n  if ($null -ne $LASTEXITCODE -and $LASTEXITCODE -ne 0) { $rc = $LASTEXITCODE }\n} catch {\n  Write-Output $_.Exception.Message\n  $rc = 1\n}\nWrite-Output ('" + EXIT_MARKER + "' + $rc)"
		return OS.execute_with_pipe("powershell.exe", PackedStringArray(["-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", ps_body]))
	var wrapped: String = "(\n" + shell_script + "\n) 2>&1\nprintf '\\n" + EXIT_MARKER + "%d\\n' $?"
	return OS.execute_with_pipe("/bin/bash", PackedStringArray(["-c", wrapped]))


func _drain_pipe(stdio: FileAccess) -> int:
	var state: Dictionary = {"exit_code": 1, "saw_marker": false}
	var line_buf := PackedByteArray()
	while stdio != null and stdio.is_open():
		var b: int = stdio.get_8()
		if stdio.get_error() != OK:
			break
		if b == 10 or b == 13:
			_consume_buffer(line_buf, state)
			if bool(state["saw_marker"]):
				break
		else:
			line_buf.append(b)
	if not bool(state["saw_marker"]):
		_consume_buffer(line_buf, state)
	return int(state["exit_code"])


func _consume_buffer(line_buf: PackedByteArray, state: Dictionary) -> void:
	if line_buf.is_empty():
		return
	var text: String = line_buf.get_string_from_utf8().strip_edges()
	line_buf.clear()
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
