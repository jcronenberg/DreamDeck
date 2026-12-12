class_name SpotifyDiskCache
extends RefCounted
## Files in one directory, named after their keys. Kept below a size limit by deleting the least
## recently written files, in a worker thread. Not trimmed until [method set_max_bytes] got called.

# Trims again once this share of the limit got written, rather than after every write
const TRIM_AFTER_RATIO: float = 0.1
# Trims a bit below the limit, so the next few writes don't trigger it again
const TRIM_TO_RATIO: float = 0.9

var _enabled: bool = true
var _dir: String
var _max_bytes: int = 0
var _written_bytes: int = 0
var _trim_task: int = -1


func _init(dir: String) -> void:
	_dir = dir


## While disabled it holds no files: they get deleted, nothing gets read or written.
func set_enabled(enabled: bool) -> void:
	_enabled = enabled
	if not enabled:
		clear()


func set_max_bytes(max_bytes: int) -> void:
	# Waits for a running trim, which would skip the new limit
	finish()
	_max_bytes = max_bytes
	_start_trim()


func path_for(key: String) -> String:
	return _dir.path_join(key.md5_text())


func has(key: String) -> bool:
	return _enabled and FileAccess.file_exists(path_for(key))


## Empty if there's no file for [param key].
func read_text(key: String) -> String:
	var path: String = path_for(key)
	return FileAccess.get_file_as_string(path) if has(key) else ""


func write(key: String, data: PackedByteArray) -> void:
	if not _enabled:
		return
	var file: FileAccess = FileAccess.open(path_for(key), FileAccess.WRITE)
	if not file:
		return
	file.store_buffer(data)
	file.close()
	_written_bytes += data.size()
	if _max_bytes > 0 and _written_bytes > _max_bytes * TRIM_AFTER_RATIO:
		_start_trim()


func clear() -> void:
	finish()
	for path in ConfLib.list_files_in_dir(_dir):
		DirAccess.remove_absolute(path)


## Waits for a running trim, call before freeing.
func finish() -> void:
	if _trim_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_trim_task)
		_trim_task = -1


func _start_trim() -> void:
	if _trim_task >= 0:
		if not WorkerThreadPool.is_task_completed(_trim_task):
			return
		WorkerThreadPool.wait_for_task_completion(_trim_task)
	_written_bytes = 0
	_trim_task = WorkerThreadPool.add_task(_trim.bind(_dir, _max_bytes))


# Runs in a worker thread. Reads racing a deletion just find no file.
static func _trim(dir_path: String, max_bytes: int) -> void:
	var dir: DirAccess = DirAccess.open(dir_path)
	if not dir:
		return
	var files: Array[Array] = []  # [modified time, size, path]
	var total: int = 0
	for file_name in dir.get_files():
		var path: String = dir_path.path_join(file_name)
		var file: FileAccess = FileAccess.open(path, FileAccess.READ)
		if not file:
			continue
		var file_size: int = file.get_length()
		file.close()
		files.append([FileAccess.get_modified_time(path), file_size, path])
		total += file_size
	if total <= max_bytes:
		return
	files.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	for entry in files:
		if total <= max_bytes * TRIM_TO_RATIO:
			break
		DirAccess.remove_absolute(entry[2])
		total -= entry[1]
