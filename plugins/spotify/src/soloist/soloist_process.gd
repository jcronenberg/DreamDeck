class_name SoloistProcess
extends Node
## Runs Soloist in the background, restarts it after crashes and finds its WebSocket port.

signal status_changed
## Emitted once the process is gone.
signal process_exited

enum Status { STOPPED, STARTING, RUNNING, STOPPING, EXPIRED, FAILED }

const EXIT_CODE_FAILURE: int = 1
## The WebSocket API has no authentication, so it must only listen locally.
const WS_ADDRESS: String = "127.0.0.1"
const POLL_INTERVAL: float = 0.2
const PORT_FILE_TIMEOUT_MS: int = 15000
const STOP_TIMEOUT_MS: int = 3000
const RESTART_DELAYS: Array[float] = [1.0, 5.0, 30.0]
## A run this long counts as stable, so the next crash starts the restart backoff over.
const STABLE_RUN_MS: int = 60000
const KEPT_OUTPUT_LINES: int = 20
const READ_CHUNK_SIZE: int = 4096
const LOG_PREFIX: String = "[Soloist] "

# Path of a setpriv that supports --pdeathsig, empty if there is none. Null until looked up.
static var _setpriv_path: Variant = null

var status: Status = Status.STOPPED
## Why Soloist failed, for showing to the user. Set with [constant Status.FAILED].
var error_text: String = ""
## Where the WebSocket API listens, set while [constant Status.RUNNING].
var ws_url: String = ""

var _binary_path: String = ""
var _data_dir: String = ""
var _arguments: PackedStringArray = []
# Whether Soloist should be running; start() and stop() can overlap while waiting for an exit
var _should_run: bool = false
var _pid: int = -1
var _stdio: FileAccess = null
var _stderr: FileAccess = null
# Output after the last line break, per stream
var _stdio_partial: PackedByteArray = []
var _stderr_partial: PackedByteArray = []
var _recent_lines: PackedStringArray = []
var _started_ticks: int = 0
var _stop_requested_ticks: int = 0
var _restart_attempt: int = 0
var _poll_timer: Timer = Timer.new()
var _restart_timer: Timer = Timer.new()
var _timestamp_regex: RegEx = RegEx.create_from_string("^\\d{4}-\\d\\d-\\d\\d [\\d:.]+: ")


func _ready() -> void:
	_poll_timer.wait_time = POLL_INTERVAL
	_poll_timer.timeout.connect(_poll)
	add_child(_poll_timer)
	_restart_timer.one_shot = true
	_restart_timer.timeout.connect(_on_restart_timer_timeout)
	add_child(_restart_timer)


func _exit_tree() -> void:
	# Soloist stops together with DreamDeck
	if _pid != -1:
		_terminate(_pid)
		_close_pipes()


## Starts Soloist with [param data_dir], [param cache_dir] and the extra [param arguments],
## restarting it if it's already running.
func start(
	binary_path: String, data_dir: String, cache_dir: String, arguments: PackedStringArray
) -> void:
	_binary_path = binary_path
	_data_dir = data_dir
	_arguments = _full_arguments(data_dir, cache_dir, arguments)
	_should_run = true
	_restart_attempt = 0
	_restart_timer.stop()
	if _pid != -1:
		await _stop_process()
	if _should_run and _pid == -1:
		_launch()


## Stops Soloist and waits for it to exit.
func stop() -> void:
	_should_run = false
	_restart_timer.stop()
	if _pid != -1:
		await _stop_process()
	elif status != Status.STOPPED:
		error_text = ""
		_set_status(Status.STOPPED)


## Whether Soloist is running or starting with exactly this setup.
func is_running_with(
	binary_path: String, data_dir: String, cache_dir: String, arguments: PackedStringArray
) -> bool:
	if not _should_run or status not in [Status.STARTING, Status.RUNNING]:
		return false
	return (
		binary_path == _binary_path
		and _full_arguments(data_dir, cache_dir, arguments) == _arguments
	)


static func _full_arguments(
	data_dir: String, cache_dir: String, arguments: PackedStringArray
) -> PackedStringArray:
	var full: PackedStringArray = [
		"--data-dir", data_dir, "--cache-dir", cache_dir, "--ws", WS_ADDRESS + ":0"
	]
	full.append_array(arguments)
	return full


func _launch() -> void:
	error_text = ""
	_set_status(Status.STARTING)
	await _stop_leftover()
	if not _should_run or _pid != -1:
		return

	ConfLib.ensure_dir_exists(_data_dir)
	# Left behind if Soloist got killed, they'd point to a dead port
	for file_name in ["ws.port", "ws.addr"]:
		if FileAccess.file_exists(_data_dir.path_join(file_name)):
			DirAccess.remove_absolute(_data_dir.path_join(file_name))

	var command: String = _binary_path
	var arguments: PackedStringArray = _arguments
	# Stopping Soloist in _exit_tree() misses crashes and kills, e.g. the editor's stop button.
	# The kernel's parent death signal covers those. It's tied to the thread that started the
	# process, which is the main thread here.
	if not _find_setpriv().is_empty():
		command = _find_setpriv()
		arguments = PackedStringArray(["--pdeathsig", "TERM", "--", _binary_path]) + _arguments
	var process: Dictionary = OS.execute_with_pipe(command, arguments, false)
	if process.is_empty():
		_should_run = false
		error_text = "Couldn't start %s." % _binary_path
		_set_status(Status.FAILED)
		return

	_pid = process["pid"]
	_stdio = process["stdio"]
	_stderr = process["stderr"]
	_recent_lines = []
	_started_ticks = Time.get_ticks_msec()
	_poll_timer.start()


func _stop_process() -> void:
	_set_status(Status.STOPPING)
	_stop_requested_ticks = Time.get_ticks_msec()
	_terminate(_pid)
	while _pid != -1:
		await process_exited


# A Soloist left running by a crashed DreamDeck holds the data dir's lock, so a new one couldn't
# start. Stopping it rather than adopting it makes sure the current settings apply.
func _stop_leftover() -> void:
	var pid_path: String = _data_dir.path_join("soloist.pid")
	if not FileAccess.file_exists(pid_path):
		return
	var pid: int = FileAccess.get_file_as_string(pid_path).strip_edges().to_int()
	if pid <= 0 or pid == OS.get_process_id() or not _is_soloist_process(pid):
		return

	debug_log("Stopping Soloist left running by an earlier session (pid %d)" % pid)
	_terminate(pid)
	var deadline: int = Time.get_ticks_msec() + STOP_TIMEOUT_MS
	var killed: bool = false
	while _is_soloist_process(pid):
		if not killed and Time.get_ticks_msec() > deadline:
			OS.kill(pid)
			killed = true
		await get_tree().create_timer(POLL_INTERVAL).timeout


func _poll() -> void:
	_read_output()
	if _pid == -1:
		return
	if not OS.is_process_running(_pid):
		_read_output()
		_on_process_exited(exit_code_of(_pid))
		return

	var now: int = Time.get_ticks_msec()
	match status:
		Status.STARTING:
			_check_port_file()
		Status.STOPPING:
			if now - _stop_requested_ticks > STOP_TIMEOUT_MS:
				_kill_process()
		Status.RUNNING:
			if _restart_attempt > 0 and now - _started_ticks > STABLE_RUN_MS:
				_restart_attempt = 0


func _check_port_file() -> void:
	var port_path: String = _data_dir.path_join("ws.port")
	if FileAccess.file_exists(port_path):
		# May still be empty if Soloist is mid-write, then the next poll tries again
		var port: int = FileAccess.get_file_as_string(port_path).strip_edges().to_int()
		if port > 0:
			ws_url = "ws://%s:%d" % [WS_ADDRESS, port]
			_set_status(Status.RUNNING)
			return

	if Time.get_ticks_msec() - _started_ticks > PORT_FILE_TIMEOUT_MS:
		debug_log("No WebSocket port after %d ms, stopping" % PORT_FILE_TIMEOUT_MS)
		_should_run = false
		error_text = "Soloist started, but its WebSocket API never came up."
		_kill_process()


# OS.kill() also reaps the process, so it's gone right away and can't be polled anymore.
func _kill_process() -> void:
	OS.kill(_pid)
	_read_output()
	_on_process_exited(-1)


func _on_process_exited(exit_code: int) -> void:
	_close_pipes()
	_poll_timer.stop()
	_pid = -1
	ws_url = ""

	if status == Status.STOPPING or not _should_run:
		if error_text.is_empty():
			_set_status(Status.STOPPED)
		else:
			_set_status(Status.FAILED)
	else:
		debug_log("Exited with code %d" % exit_code)
		if exit_code == SoloistBinary.EXIT_CODE_EXPIRED:
			_should_run = false
			_set_status(Status.EXPIRED)
		elif exit_code == EXIT_CODE_FAILURE:
			# A setup problem, restarting won't help
			_should_run = false
			error_text = _output_summary()
			_set_status(Status.FAILED)
		elif _restart_attempt < RESTART_DELAYS.size():
			_restart_timer.start(RESTART_DELAYS[_restart_attempt])
			_restart_attempt += 1
			_set_status(Status.STARTING)
		else:
			_should_run = false
			error_text = "Soloist keeps crashing.\n" + _output_summary()
			_set_status(Status.FAILED)
	process_exited.emit()


func _on_restart_timer_timeout() -> void:
	if _should_run and _pid == -1:
		_launch()


func _set_status(new_status: Status) -> void:
	if new_status == status:
		return
	status = new_status
	status_changed.emit()


# The lines starting with "Error:", or the last few lines if there are none.
func _output_summary() -> String:
	var errors: PackedStringArray = []
	for line in _recent_lines:
		if line.begins_with("Error:"):
			errors.append(line)
	if errors.is_empty():
		errors = _recent_lines.slice(-3)
	return "\n".join(errors)


# Soloist logs to its pipes, which must be drained or it blocks once they're full.
func _read_output() -> void:
	_stdio_partial = _read_lines(_stdio, _stdio_partial)
	_stderr_partial = _read_lines(_stderr, _stderr_partial)


# Handles every complete line in the stream, returns what's left after the last line break.
func _read_lines(stream: FileAccess, partial: PackedByteArray) -> PackedByteArray:
	if not stream:
		return partial
	var buffer: PackedByteArray = partial
	while true:
		var chunk: PackedByteArray = stream.get_buffer(READ_CHUNK_SIZE)
		buffer.append_array(chunk)
		if chunk.size() < READ_CHUNK_SIZE:
			break

	var last_line_break: int = buffer.rfind(0x0A)
	if last_line_break == -1:
		return buffer
	for line in buffer.slice(0, last_line_break).get_string_from_utf8().split("\n", false):
		_handle_output_line(line.strip_edges())
	return buffer.slice(last_line_break + 1)


func _handle_output_line(line: String) -> void:
	if line.is_empty():
		return
	debug_log(line)
	_recent_lines.append(_timestamp_regex.sub(line, ""))
	if _recent_lines.size() > KEPT_OUTPUT_LINES:
		_recent_lines.remove_at(0)


func _close_pipes() -> void:
	for stream in [_stdio, _stderr]:
		if stream:
			stream.close()
	_stdio = null
	_stderr = null
	_stdio_partial = []
	_stderr_partial = []


## Prints [param message] with [constant LOG_PREFIX], only in DreamDeck's debug mode. Failures
## also show up in the Soloist settings, so nothing is lost without it.
static func debug_log(message: String) -> void:
	if ConfigLoader.get_config()["debug"]:
		print(LOG_PREFIX + message)


## Like [method OS.get_process_exit_code].
static func exit_code_of(pid: int) -> int:
	var code: int = OS.get_process_exit_code(pid)
	# Guards against getting the raw wait status, which holds the exit code in its second byte
	if code > 255 and code & 0x7F == 0:
		code = code >> 8
	return code


# setpriv is part of util-linux, --pdeathsig was added in 2.33.
static func _find_setpriv() -> String:
	if _setpriv_path == null:
		_setpriv_path = ""
		if OS.get_name() == "Linux":
			var path: String = SoloistBinary.find_in_path("setpriv")
			var output: Array = []
			if not path.is_empty() and OS.execute(path, ["--help"], output) == 0:
				if "--pdeathsig" in str(output):
					_setpriv_path = path
	return _setpriv_path


# Lets Soloist shut down cleanly, it leaves Spotify Connect and removes its port files.
static func _terminate(pid: int) -> void:
	if OS.get_name() == "Windows":
		OS.kill(pid)
	else:
		# OS.kill() would send SIGKILL
		OS.execute("kill", ["-TERM", str(pid)])


# Checks the process name, since a pid from a stale pid file may belong to anything by now.
static func _is_soloist_process(pid: int) -> bool:
	var process_name: String = ""
	match OS.get_name():
		"Windows":
			var output: Array = []
			OS.execute("tasklist", ["/FI", "PID eq %d" % pid, "/NH", "/FO", "CSV"], output)
			if not output.is_empty():
				process_name = str(output[0]).strip_edges().get_slice(",", 0).trim_prefix('"')
		"Linux":
			# /proc files report a length of 0, so they're read by line
			var comm: FileAccess = FileAccess.open("/proc/%d/comm" % pid, FileAccess.READ)
			if comm:
				process_name = comm.get_line().strip_edges()
		_:
			var output: Array = []
			OS.execute("ps", ["-p", str(pid), "-o", "comm="], output)
			if not output.is_empty():
				process_name = str(output[0]).strip_edges().get_file()
	return process_name.to_lower().begins_with("soloist")
