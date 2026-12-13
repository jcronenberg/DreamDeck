class_name PluginInstaller
extends Node
## Installs, updates, removes and loads the plugins in [method get_installs_dir].
##
## Every installed plugin's pack is mounted at startup, its native libraries only once it's
## activated. A plugin that isn't loaded is installed and loaded right away. Packs and native
## libraries can't be unloaded, so updating or removing a loaded plugin is staged and applied at
## the next start by [method InstalledPlugins.apply_pending].

## Emitted when an install, update or removal of [param dir_name] started or ended.
signal changed(dir_name: String)
## Emitted when [param dir_name] was installed and needs loading, see [method mount_all].
signal installed(dir_name: String)

# In the installs dir, starting with "." so they aren't taken for plugins.
const DOWNLOAD_DIR: String = ".download"
const STAGING_DIR: String = ".staging"
const DOWNLOAD_CHUNK_SIZE: int = 1 << 19
# For the whole download, so a stalled one ends.
const DOWNLOAD_TIMEOUT: float = 600.0
# For builds whose size the index doesn't state.
const MAX_DOWNLOAD_SIZE: int = 256 << 20

## The plugin dir of the last [method install_file] that got far enough to know it.
var last_installed_dir: String = ""

# Running downloads and their expected sizes by plugin dir name.
var _downloads: Dictionary[String, HTTPRequest] = {}
var _download_sizes: Dictionary[String, int] = {}
# The error of the last failed install, update or removal by plugin dir name.
var _errors: Dictionary[String, String] = {}
# Dir names of the installed plugins whose packs are mounted. Packs can't be unmounted.
var _mounted: Array[String] = []
# Why installed plugins weren't mounted, by dir name, so they're only tried once.
var _load_problems: Dictionary[String, String] = {}
# Whether the libraries of an installed plugin loaded, by dir name, so they're only tried once.
var _libraries_loaded: Dictionary[String, bool] = {}


# Runs before the plugins are discovered.
func _ready() -> void:
	ConfLib.ensure_dir_exists(get_installs_dir())
	InstalledPlugins.apply_pending(get_installs_dir())
	for leftover in [DOWNLOAD_DIR, STAGING_DIR]:
		var path: String = get_installs_dir().path_join(leftover)
		if DirAccess.dir_exists_absolute(path):
			InstalledPlugins.remove_recursive(path)


## The dir plugins are installed to.
func get_installs_dir() -> String:
	return ArgumentParser.get_conf_dir().path_join("plugins")


## Mounts the installed plugins that weren't tried yet into [constant PluginCoordinator.PLUGINS_DIR].
func mount_all() -> void:
	var plugins_dir: String = PluginCoordinator.PLUGINS_DIR
	for dir_name in InstalledPlugins.list(get_installs_dir()):
		if dir_name in _mounted or _load_problems.has(dir_name):
			continue
		# A checkout of the plugins repo takes precedence, so the code being worked on is used.
		var problem: String = (
			"The checkout in %s is used instead" % plugins_dir.path_join(dir_name)
			if FileAccess.file_exists(plugins_dir.path_join(dir_name).path_join("plugin.json"))
			else InstalledPlugins.mount(get_installs_dir().path_join(dir_name))
		)
		if problem.is_empty():
			_mounted.append(dir_name)
		else:
			_load_problems[dir_name] = problem
			push_warning("Plugin %s: Not loading the installed version: %s" % [dir_name, problem])


## Whether the pack of the installed plugin [param dir_name] is loaded.
func is_mounted(dir_name: String) -> bool:
	return dir_name in _mounted


## Loads the GDExtension libraries of the mounted plugin [param dir_name], when it's activated.
## Returns false if they failed to load, see [method get_error].
func load_libraries(dir_name: String) -> bool:
	if not _libraries_loaded.has(dir_name):
		var install_dir: String = get_installs_dir().path_join(dir_name)
		var problem: String = InstalledPlugins.load_libraries(install_dir)
		_libraries_loaded[dir_name] = problem.is_empty()
		_fail(dir_name, problem)
	return _libraries_loaded[dir_name]


## Why the installed plugin [param dir_name] wasn't loaded, empty if it was or isn't installed.
func get_load_problem(dir_name: String) -> String:
	return _load_problems.get(dir_name, "")


## The installed plugins that weren't loaded, other than those replaced by a checkout.
func get_unloaded() -> Array[String]:
	var dir_names: Array[String] = []
	for dir_name in _load_problems:
		# Removing one that isn't loaded deletes it right away.
		if not PluginCoordinator.find_plugin_by_dir(dir_name) and is_installed(dir_name):
			dir_names.append(dir_name)
	return dir_names


## Restarts DreamDeck with the same arguments, to apply staged updates and removals.
func restart() -> void:
	OS.set_restart_on_exit(true, _get_restart_arguments())
	get_tree().quit()


## Downloads and installs the newest release of [param entry] this DreamDeck can use. Returns an
## error message, empty on success.
func install(entry: PluginIndex.Entry) -> String:
	var release: PluginIndex.Release = entry.get_installable()
	if not release:
		return _fail(entry.dir_name, entry.get_unavailable_reason())
	if is_downloading(entry.dir_name):
		return "%s is already being downloaded" % entry.plugin_name
	_errors.erase(entry.dir_name)

	var asset: Dictionary = release.find_asset()
	var download_dir: String = get_installs_dir().path_join(DOWNLOAD_DIR)
	ConfLib.ensure_dir_exists(download_dir)
	var zip_path: String = download_dir.path_join(entry.dir_name + ".zip")

	var size: int = int(asset.get("size", 0))
	var http: HTTPRequest = HTTPRequest.new()
	http.download_file = zip_path
	http.download_chunk_size = DOWNLOAD_CHUNK_SIZE
	http.timeout = DOWNLOAD_TIMEOUT
	# The size limit only applies to the compressed body.
	http.accept_gzip = false
	http.body_size_limit = size if size > 0 else MAX_DOWNLOAD_SIZE
	add_child(http)
	_downloads[entry.dir_name] = http
	_download_sizes[entry.dir_name] = size
	changed.emit(entry.dir_name)

	var error: String = ""
	var err: Error = http.request(asset["url"])
	if err != OK:
		error = "Couldn't start the download (%s)" % error_string(err)
	else:
		var response: Array = await http.request_completed
		error = _check_download(response[0], response[1], zip_path, asset["sha256"])

	_downloads.erase(entry.dir_name)
	_download_sizes.erase(entry.dir_name)
	http.queue_free()

	if error.is_empty():
		error = install_file(zip_path, entry.dir_name, entry.index_url)
	if FileAccess.file_exists(zip_path):
		DirAccess.remove_absolute(zip_path)
	return _fail(entry.dir_name, error)


## Installs the plugin archive at [param zip_path], as built by the plugins repo. If
## [param expected_dir] is set, the archive has to contain that plugin. [param source] is the URL
## of the index it came from, updates are only offered from there. Returns an error message, empty
## on success.
func install_file(zip_path: String, expected_dir: String = "", source: String = "") -> String:
	last_installed_dir = ""
	var staging_dir: String = get_installs_dir().path_join(STAGING_DIR)
	if DirAccess.dir_exists_absolute(staging_dir):
		InstalledPlugins.remove_recursive(staging_dir)

	var info: Dictionary = {}
	var error: String = _unpack(zip_path, staging_dir, info)
	var dir_name: String = ""
	if error.is_empty():
		dir_name = InstalledPlugins.get_pack_dir_name(
			staging_dir.path_join(InstalledPlugins.PACK_FILE)
		)
		error = _check_staged(staging_dir, dir_name, expected_dir)
	if error.is_empty():
		last_installed_dir = dir_name
		info["source"] = source
		var file: FileAccess = FileAccess.open(
			staging_dir.path_join(InstalledPlugins.INSTALL_INFO_FILE), FileAccess.WRITE
		)
		if not file or not file.store_string(JSON.stringify(info, "  ")):
			error = "Couldn't write %s" % InstalledPlugins.INSTALL_INFO_FILE
	if error.is_empty():
		error = _move_into_place(staging_dir, dir_name)

	if DirAccess.dir_exists_absolute(staging_dir):
		InstalledPlugins.remove_recursive(staging_dir)
	if not last_installed_dir.is_empty():
		_errors.erase(dir_name)
		changed.emit(dir_name)
	return error


## Removes the installed plugin [param dir_name], at the next start if it's loaded. Returns an
## error message, empty on success.
func remove(dir_name: String) -> String:
	_errors.erase(dir_name)
	var installs_dir: String = get_installs_dir()
	var error: String = ""
	if is_mounted(dir_name):
		if InstalledPlugins.stage_removal(installs_dir, dir_name) != OK:
			error = "Couldn't stage the removal"
	elif InstalledPlugins.clear_pending(installs_dir, dir_name) != OK:
		error = "Couldn't discard the staged update"
	elif InstalledPlugins.remove_recursive(installs_dir.path_join(dir_name)) != OK:
		error = "Couldn't remove the plugin"
	changed.emit(dir_name)
	return _fail(dir_name, error)


## Discards the update or removal staged for [param dir_name].
func cancel_pending(dir_name: String) -> void:
	_errors.erase(dir_name)
	if InstalledPlugins.clear_pending(get_installs_dir(), dir_name) != OK:
		_fail(dir_name, "Couldn't discard the staged change")
	changed.emit(dir_name)


func get_pending(dir_name: String) -> InstalledPlugins.Pending:
	return InstalledPlugins.get_pending(get_installs_dir(), dir_name)


## The version staged as an update of [param dir_name], empty if there's none.
func get_pending_version(dir_name: String) -> String:
	var info: Dictionary = InstalledPlugins.read_install_info(
		get_installs_dir().path_join(InstalledPlugins.PENDING_DIR).path_join(dir_name)
	)
	return str(info.get("version", ""))


## Whether [param dir_name] is installed in the config dir.
func is_installed(dir_name: String) -> bool:
	return DirAccess.dir_exists_absolute(get_installs_dir().path_join(dir_name))


## The contents of the install.json of [param dir_name], empty if it isn't installed.
func get_install_info(dir_name: String) -> Dictionary:
	return InstalledPlugins.read_install_info(get_installs_dir().path_join(dir_name))


func is_downloading(dir_name: String) -> bool:
	return _downloads.has(dir_name)


## The download progress of [param dir_name] from 0 to 1, or -1 if it's unknown.
func get_progress(dir_name: String) -> float:
	if not _downloads.has(dir_name):
		return -1.0
	var size: int = _downloads[dir_name].get_body_size()
	if size <= 0:
		size = _download_sizes[dir_name]
	if size <= 0:
		return -1.0
	return clampf(float(_downloads[dir_name].get_downloaded_bytes()) / size, 0.0, 1.0)


## The error of the last failed install, update or removal of [param dir_name], empty if there's
## none.
func get_error(dir_name: String) -> String:
	return _errors.get(dir_name, "")


func _fail(dir_name: String, error: String) -> String:
	if not error.is_empty():
		_errors[dir_name] = error
		push_warning("Plugin %s: %s" % [dir_name, error])
		changed.emit(dir_name)
	return error


# OS.get_cmdline_args() lacks the arguments Godot handles itself, like --main-pack.
static func _get_restart_arguments() -> PackedStringArray:
	var file: FileAccess = (
		FileAccess.open("/proc/self/cmdline", FileAccess.READ) if OS.get_name() == "Linux" else null
	)
	if file:
		var data: PackedByteArray = file.get_buffer(1 << 20)
		var arguments: PackedStringArray = []
		var start: int = 0
		for i in data.size():
			if data[i] == 0:
				arguments.append(data.slice(start, i).get_string_from_utf8())
				start = i + 1
		# The first one is the executable.
		return arguments.slice(1)

	var arguments: PackedStringArray = OS.get_cmdline_args()
	if not OS.get_cmdline_user_args().is_empty():
		arguments.append("--")
		arguments.append_array(OS.get_cmdline_user_args())
	return arguments


func _check_download(result: int, response_code: int, zip_path: String, sha256: String) -> String:
	if result != HTTPRequest.RESULT_SUCCESS:
		var errors: Dictionary[int, String] = {
			HTTPRequest.RESULT_CANT_CONNECT: "Couldn't reach the server",
			HTTPRequest.RESULT_CANT_RESOLVE: "Couldn't reach the server",
			HTTPRequest.RESULT_TIMEOUT: "The download timed out",
			HTTPRequest.RESULT_BODY_SIZE_LIMIT_EXCEEDED: "The download is larger than stated",
		}
		return errors.get(result, "The download failed (error %d)" % result)
	if response_code != HTTPClient.RESPONSE_OK:
		return "The download failed, the server answered %d" % response_code
	if FileAccess.get_sha256(zip_path) != sha256.to_lower():
		return "The download is damaged, its checksum doesn't match"
	return ""


# Unpacks the archive at zip_path into staging_dir and fills info with its install.json.
func _unpack(zip_path: String, staging_dir: String, info: Dictionary) -> String:
	var zip: ZIPReader = ZIPReader.new()
	if zip.open(zip_path) != OK:
		return "Not a plugin archive"

	var files: PackedStringArray = zip.get_files()
	var error: String = ""
	for file in files:
		if not file.ends_with("/") and not _is_archive_file_allowed(file):
			error = "Not a plugin archive, it contains %s" % file
			break
	for required in [InstalledPlugins.PACK_FILE, InstalledPlugins.INSTALL_INFO_FILE]:
		if error.is_empty() and required not in files:
			error = "Not a plugin archive, %s is missing" % required

	if error.is_empty():
		var parsed: Variant = JSON.parse_string(
			zip.read_file(InstalledPlugins.INSTALL_INFO_FILE).get_string_from_utf8()
		)
		if typeof(parsed) != TYPE_DICTIONARY:
			error = "Not a plugin archive, %s is invalid" % InstalledPlugins.INSTALL_INFO_FILE
		else:
			info.merge(parsed)
			error = _check_install_info(info)

	if error.is_empty():
		error = _extract(zip, staging_dir)
	zip.close()
	return error


func _extract(zip: ZIPReader, target_dir: String) -> String:
	for file in zip.get_files():
		if file.ends_with("/"):
			continue
		var path: String = target_dir.path_join(file)
		ConfLib.ensure_dir_exists(path.get_base_dir())
		var out: FileAccess = FileAccess.open(path, FileAccess.WRITE)
		if not out or not out.store_buffer(zip.read_file(file)):
			return "Couldn't unpack %s" % file
	return ""


# An archive holds the pack, install.json and the native libraries directly in lib/.
func _is_archive_file_allowed(file: String) -> bool:
	if file in [InstalledPlugins.PACK_FILE, InstalledPlugins.INSTALL_INFO_FILE]:
		return true
	var parts: PackedStringArray = file.split("/")
	return (
		parts.size() == 2
		and parts[0] == InstalledPlugins.LIB_DIR
		and parts[1].is_valid_filename()
		and not parts[1].begins_with(".")
	)


func _check_install_info(info: Dictionary) -> String:
	var platform: String = str(info.get("platform", ""))
	if platform not in ["any", PluginIndex.get_platform()]:
		return "It was built for %s, this is %s" % [platform, PluginIndex.get_platform()]
	var godot_version: String = str(info.get("godot_version", ""))
	if not InstalledPlugins.is_godot_version_compatible(godot_version):
		var engine: Dictionary = Engine.get_version_info()
		return (
			"It was built for Godot %s, this is Godot %d.%d"
			% [godot_version, engine["major"], engine["minor"]]
		)
	var min_api_version: String = str(info.get("min_api_version", ""))
	if not PluginCoordinator.is_api_compatible(min_api_version):
		return "It needs DreamDeck %s or newer" % min_api_version
	return ""


func _check_staged(staging_dir: String, dir_name: String, expected_dir: String) -> String:
	var pack_path: String = staging_dir.path_join(InstalledPlugins.PACK_FILE)
	var problem: String = _check_dir_name(dir_name, expected_dir)
	if problem.is_empty():
		problem = InstalledPlugins.check_pack(pack_path, dir_name)
	if problem.is_empty():
		problem = _check_plugin_json(pack_path, dir_name)
	return problem


func _check_dir_name(dir_name: String, expected_dir: String) -> String:
	if dir_name.is_empty():
		return "Its pack doesn't contain exactly one plugin"
	if not expected_dir.is_empty() and dir_name != expected_dir:
		return "The archive contains the plugin %s instead of %s" % [dir_name, expected_dir]
	if not InstalledPlugins.is_valid_dir_name(dir_name):
		return "Its plugin dir %s may only contain a-z, 0-9 and _" % dir_name
	return ""


func _check_plugin_json(pack_path: String, dir_name: String) -> String:
	var plugin_json: Dictionary = InstalledPlugins.read_pack_plugin_json(pack_path, dir_name)
	if typeof(plugin_json.get("plugin_name")) != TYPE_STRING:
		return "Its pack has no valid plugin.json"
	var names: Array[String] = [plugin_json["plugin_name"]]
	if typeof(plugin_json.get("previous_names")) == TYPE_ARRAY:
		for previous_name in plugin_json["previous_names"]:
			names.append(str(previous_name))
	var conflict: PluginCoordinator.Plugin = PluginCoordinator.find_name_conflict(dir_name, names)
	if conflict:
		return "It has the same name as %s, which is already present" % conflict.plugin_name
	return ""


# A loaded plugin gets staged as an update, any other one is installed and loaded right away.
func _move_into_place(staging_dir: String, dir_name: String) -> String:
	if is_mounted(dir_name):
		if InstalledPlugins.stage_update(get_installs_dir(), staging_dir, dir_name) != OK:
			return "Couldn't stage the update"
		return ""

	var error: String = _replace_install(staging_dir, dir_name)
	if not error.is_empty():
		return error
	_load_problems.erase(dir_name)
	# The coordinator mounts and discovers it right away.
	installed.emit(dir_name)
	var problem: String = get_load_problem(dir_name)
	return "It was installed, but not loaded: %s" % problem if not problem.is_empty() else ""


func _replace_install(staging_dir: String, dir_name: String) -> String:
	if InstalledPlugins.clear_pending(get_installs_dir(), dir_name) != OK:
		return "Couldn't discard the previously staged change"
	var target: String = get_installs_dir().path_join(dir_name)
	if DirAccess.dir_exists_absolute(target) and InstalledPlugins.remove_recursive(target) != OK:
		return "Couldn't remove the old version"
	if DirAccess.rename_absolute(staging_dir, target) != OK:
		return "Couldn't move the plugin into place"
	return ""
