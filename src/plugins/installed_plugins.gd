class_name InstalledPlugins
extends RefCounted
## Plugins installed into the config dir.
##
## Each installed plugin has its own dir, named like the plugin's dir in `res://plugins`, containing
## the exported pack ([constant PACK_FILE]), [constant INSTALL_INFO_FILE] and optionally
## [constant LIB_DIR] with GDExtension libraries.[br]
## Packs and native libraries can't be unloaded, so updates and removals are staged in
## [constant PENDING_DIR] and applied by [method apply_pending] at the next start.

enum Pending { NONE, UPDATE, REMOVE }

const PACK_FILE: String = "plugin.zip"
const INSTALL_INFO_FILE: String = "install.json"
const LIB_DIR: String = "lib"
## A staged update is a complete plugin dir, a staged removal an empty "<dir>.remove" file.
const PENDING_DIR: String = ".pending"
const REMOVE_SUFFIX: String = ".remove"

# A pack may only contain its own plugin dir, its imported resources and the caches Godot merges
# after mounting a pack.
const ALLOWED_PACK_PREFIXES: Array[String] = [".godot/imported/", ".godot/exported/"]
const CLASS_CACHE_FILE: String = ".godot/global_script_class_cache.cfg"
const UID_CACHE_FILE: String = ".godot/uid_cache.bin"

# The path of each global class by name, from before the first pack was mounted and from the
# mounted packs. Godot only keeps the class list of the last mounted pack.
static var _class_paths: Dictionary[String, String] = {}


## Whether [param dir_name] can be the dir of an installed plugin. Only lowercase, so two names
## can't refer to the same dir on case-insensitive file systems.
static func is_valid_dir_name(dir_name: String) -> bool:
	return RegEx.create_from_string("^[a-z0-9_]+$").search(dir_name) != null


## Returns the dir names of the plugins installed in [param installs_dir].
static func list(installs_dir: String) -> Array[String]:
	var dir_names: Array[String] = []
	for dir_name in DirAccess.get_directories_at(installs_dir):
		if is_valid_dir_name(dir_name):
			dir_names.append(dir_name)
	return dir_names


## Applies the updates and removals staged in [param installs_dir]. Must run before any installed
## plugin is mounted.
# Possible issue on Windows: Godot starts the restarted instance before the old one unloads its
# GDExtension DLLs, so removing an old version's lib/ can fail after its other files are gone.
static func apply_pending(installs_dir: String) -> void:
	var pending_dir: String = installs_dir.path_join(PENDING_DIR)
	if not DirAccess.dir_exists_absolute(pending_dir):
		return

	for file_name in DirAccess.get_files_at(pending_dir):
		if not file_name.ends_with(REMOVE_SUFFIX):
			continue
		var dir_name: String = file_name.trim_suffix(REMOVE_SUFFIX)
		if not is_valid_dir_name(dir_name):
			continue
		var target: String = installs_dir.path_join(dir_name)
		if DirAccess.dir_exists_absolute(target) and remove_recursive(target) != OK:
			push_error("Failed to remove plugin %s" % dir_name)
			continue
		DirAccess.remove_absolute(pending_dir.path_join(file_name))

	for dir_name in DirAccess.get_directories_at(pending_dir):
		if not is_valid_dir_name(dir_name):
			continue
		var target: String = installs_dir.path_join(dir_name)
		if DirAccess.dir_exists_absolute(target) and remove_recursive(target) != OK:
			push_error("Failed to remove the old version of plugin %s" % dir_name)
			continue
		if DirAccess.rename_absolute(pending_dir.path_join(dir_name), target) != OK:
			push_error("Failed to update plugin %s" % dir_name)


## Returns the change staged for [param dir_name] in [param installs_dir].
static func get_pending(installs_dir: String, dir_name: String) -> Pending:
	var pending_dir: String = installs_dir.path_join(PENDING_DIR)
	if FileAccess.file_exists(pending_dir.path_join(dir_name + REMOVE_SUFFIX)):
		return Pending.REMOVE
	if DirAccess.dir_exists_absolute(pending_dir.path_join(dir_name)):
		return Pending.UPDATE
	return Pending.NONE


## Discards the change staged for [param dir_name] in [param installs_dir].
static func clear_pending(installs_dir: String, dir_name: String) -> Error:
	var pending_dir: String = installs_dir.path_join(PENDING_DIR)
	var marker: String = pending_dir.path_join(dir_name + REMOVE_SUFFIX)
	if FileAccess.file_exists(marker):
		var err: Error = DirAccess.remove_absolute(marker)
		if err != OK:
			return err
	if DirAccess.dir_exists_absolute(pending_dir.path_join(dir_name)):
		return remove_recursive(pending_dir.path_join(dir_name))
	return OK


## Stages the plugin dir [param staged_dir] as the update of [param dir_name].
static func stage_update(installs_dir: String, staged_dir: String, dir_name: String) -> Error:
	var err: Error = clear_pending(installs_dir, dir_name)
	if err != OK:
		return err
	var pending_dir: String = installs_dir.path_join(PENDING_DIR)
	ConfLib.ensure_dir_exists(pending_dir)
	return DirAccess.rename_absolute(staged_dir, pending_dir.path_join(dir_name))


## Stages the removal of [param dir_name].
static func stage_removal(installs_dir: String, dir_name: String) -> Error:
	var err: Error = clear_pending(installs_dir, dir_name)
	if err != OK:
		return err
	ConfLib.ensure_dir_exists(installs_dir.path_join(PENDING_DIR))
	var marker: FileAccess = FileAccess.open(
		installs_dir.path_join(PENDING_DIR).path_join(dir_name + REMOVE_SUFFIX), FileAccess.WRITE
	)
	return OK if marker else FileAccess.get_open_error()


## The plugin.json of plugin [param dir_name] in the pack at [param pack_path], empty if it's
## missing or invalid.
static func read_pack_plugin_json(pack_path: String, dir_name: String) -> Dictionary:
	var zip: ZIPReader = ZIPReader.new()
	if zip.open(pack_path) != OK:
		return {}
	var path: String = "plugins/%s/plugin.json" % dir_name
	var data: Variant = (
		JSON.parse_string(zip.read_file(path).get_string_from_utf8())
		if zip.file_exists(path)
		else null
	)
	zip.close()
	return data if typeof(data) == TYPE_DICTIONARY else {}


## Mounts the pack of the installed plugin in [param install_dir]. Its GDExtension libraries are
## loaded separately, see [method load_libraries]. Returns why it can't be used, empty on success.
static func mount(install_dir: String) -> String:
	var dir_name: String = install_dir.get_file()

	var godot_version: String = str(read_install_info(install_dir).get("godot_version", ""))
	if not godot_version.is_empty() and not is_godot_version_compatible(godot_version):
		var engine: Dictionary = Engine.get_version_info()
		return (
			"It was built for Godot %s, this is Godot %d.%d"
			% [godot_version, engine["major"], engine["minor"]]
		)

	var pack_path: String = install_dir.path_join(PACK_FILE)
	if not FileAccess.file_exists(pack_path):
		return "%s is missing" % PACK_FILE
	var problem: String = check_pack(pack_path, dir_name)
	if not problem.is_empty():
		return problem

	# Godot merges a pack's class and UID caches only from its own copies, which are only read
	# if they replace the existing ones.
	_get_class_paths()
	if not ProjectSettings.load_resource_pack(pack_path, true):
		return "Its pack failed to load"
	for global_class in ProjectSettings.get_global_class_list():
		_class_paths[str(global_class["class"])] = str(global_class["path"])

	return ""


## Loads the GDExtension libraries of the installed plugin in [param install_dir]. They can't be
## unloaded. Returns why they failed to load, empty on success.
static func load_libraries(install_dir: String) -> String:
	var lib_dir: String = install_dir.path_join(LIB_DIR)
	if not DirAccess.dir_exists_absolute(lib_dir):
		return ""
	# Godot resolves the library relative to the .gdextension, which breaks for a relative path.
	lib_dir = ConfLib.get_absolute_path(lib_dir)
	for file_name in DirAccess.get_files_at(lib_dir):
		if file_name.get_extension() != "gdextension":
			continue
		var status: GDExtensionManager.LoadStatus = GDExtensionManager.load_extension(
			lib_dir.path_join(file_name)
		)
		if (
			status != GDExtensionManager.LOAD_STATUS_OK
			and status != GDExtensionManager.LOAD_STATUS_ALREADY_LOADED
		):
			return "Its library %s failed to load (%d)" % [file_name, status]
	return ""


## Returns the contents of [constant INSTALL_INFO_FILE] in [param install_dir], empty if it's
## missing or invalid.
static func read_install_info(install_dir: String) -> Dictionary:
	var path: String = install_dir.path_join(INSTALL_INFO_FILE)
	if not FileAccess.file_exists(path):
		return {}
	var info: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(info) != TYPE_DICTIONARY:
		push_error("Failed to parse %s" % path)
		return {}
	return info


## Whether a pack exported with Godot [param version] ("major.minor") can be loaded: resources
## can only be read by the same or a newer minor version.
static func is_godot_version_compatible(version: String) -> bool:
	var parts: PackedStringArray = version.split(".")
	if parts.size() < 2:
		return false
	var engine: Dictionary = Engine.get_version_info()
	return int(parts[0]) == engine["major"] and int(parts[1]) <= engine["minor"]


## Removes [param path] with everything in it. Symlinks are removed, not followed.
static func remove_recursive(path: String) -> Error:
	var parent: DirAccess = DirAccess.open(path.get_base_dir())
	if parent and parent.is_link(path.get_file()):
		return parent.remove(path.get_file())
	var dir: DirAccess = DirAccess.open(path)
	if not dir:
		return DirAccess.get_open_error()
	dir.include_hidden = true

	for file_name in dir.get_files():
		var err: Error = dir.remove(file_name)
		if err != OK:
			return err
	for dir_name in dir.get_directories():
		var err: Error = (
			dir.remove(dir_name)
			if dir.is_link(dir_name)
			else remove_recursive(path.path_join(dir_name))
		)
		if err != OK:
			return err

	return DirAccess.remove_absolute(path)


## Returns the name of the plugin dir in the pack at [param pack_path], empty if there isn't
## exactly one.
static func get_pack_dir_name(pack_path: String) -> String:
	var zip: ZIPReader = ZIPReader.new()
	if zip.open(pack_path) != OK:
		return ""
	var dir_names: Array[String] = []
	for file in zip.get_files():
		var parts: PackedStringArray = file.split("/")
		if parts.size() > 2 and parts[0] == "plugins" and parts[1] not in dir_names:
			dir_names.append(parts[1])
	zip.close()
	return dir_names[0] if dir_names.size() == 1 else ""


## Why the pack at [param pack_path] can't be mounted as plugin [param dir_name], empty if it can.
# Packs are mounted with replace_files, so a pack containing anything outside its plugin could
# replace core files, and the caches Godot merges from it could redirect core classes and UIDs.
static func check_pack(pack_path: String, dir_name: String) -> String:
	var zip: ZIPReader = ZIPReader.new()
	if zip.open(pack_path) != OK:
		return "Its pack can't be opened"

	var plugin_prefix: String = "plugins/%s/" % dir_name
	var problem: String = ""
	for file in zip.get_files():
		if not _is_pack_file_allowed(file, plugin_prefix):
			problem = "Its pack contains %s, which doesn't belong to the plugin" % file
			break
	if problem.is_empty() and zip.file_exists(CLASS_CACHE_FILE):
		problem = _check_class_cache(zip.read_file(CLASS_CACHE_FILE), "res://" + plugin_prefix)
	if problem.is_empty() and zip.file_exists(UID_CACHE_FILE):
		problem = _check_uid_cache(zip.read_file(UID_CACHE_FILE), "res://" + plugin_prefix)

	zip.close()
	return problem


static func _is_pack_file_allowed(file: String, plugin_prefix: String) -> bool:
	# Godot cleans up the paths in a pack and cuts off long ones, so such a path could end up
	# anywhere.
	if "\\" in file or file.to_utf8_buffer().size() > 255:
		return false
	for part in file.trim_suffix("/").split("/"):
		if part in ["", ".", ".."]:
			return false
	# Zip tools add entries for the dirs leading to the files.
	if file.ends_with("/") and (plugin_prefix.begins_with(file) or file == ".godot/"):
		return true
	if file.begins_with(plugin_prefix) or file in [CLASS_CACHE_FILE, UID_CACHE_FILE]:
		return true
	for prefix in ALLOWED_PACK_PREFIXES:
		if file.begins_with(prefix):
			return true
	return false


static func _is_plugin_path(path: String, path_prefix: String) -> bool:
	return path.begins_with(path_prefix) and "\\" not in path and path.simplify_path() == path


static func _check_class_cache(data: PackedByteArray, path_prefix: String) -> String:
	var text: String = data.get_string_from_utf8()
	var cache: ConfigFile = ConfigFile.new()
	# Godot's parser would create objects stated in it.
	if "Object(" in text or cache.parse(text) != OK:
		return "Its class cache is invalid"
	var class_paths: Dictionary[String, String] = _get_class_paths()
	for global_class in cache.get_value("", "list", []):
		if typeof(global_class) != TYPE_DICTIONARY:
			return "Its class cache is invalid"
		var name_of_class: String = str(global_class.get("class", ""))
		var icon: String = str(global_class.get("icon", ""))
		if (
			not _is_plugin_path(str(global_class.get("path", "")), path_prefix)
			or not (icon.is_empty() or _is_plugin_path(icon, path_prefix))
		):
			return "Its class %s is outside of the plugin" % name_of_class
		if (
			ClassDB.class_exists(name_of_class)
			or (
				class_paths.has(name_of_class)
				and not class_paths[name_of_class].begins_with(path_prefix)
			)
		):
			return "Its class %s already exists" % name_of_class
	return ""


static func _check_uid_cache(data: PackedByteArray, path_prefix: String) -> String:
	if data.size() < 4:
		return "Its UID cache is invalid"
	var count: int = data.decode_u32(0)
	var offset: int = 4
	for i in count:
		if offset + 12 > data.size():
			return "Its UID cache is invalid"
		var id: int = data.decode_s64(offset)
		var length: int = data.decode_s32(offset + 8)
		offset += 12
		if length < 0 or offset + length > data.size():
			return "Its UID cache is invalid"
		var path: String = data.slice(offset, offset + length).get_string_from_utf8()
		offset += length
		if not _is_plugin_path(path, path_prefix):
			return "Its UID cache contains %s, which doesn't belong to the plugin" % path
		if ResourceUID.has_id(id) and not ResourceUID.get_id_path(id).begins_with(path_prefix):
			return "Its UID cache redirects %s" % ResourceUID.get_id_path(id)
	return ""


# Filled on first use, which is before the first pack is mounted.
static func _get_class_paths() -> Dictionary[String, String]:
	if _class_paths.is_empty():
		for global_class in ProjectSettings.get_global_class_list():
			_class_paths[str(global_class["class"])] = str(global_class["path"])
	return _class_paths
