class_name InstalledPlugins
extends RefCounted
## Plugins installed into the config dir.
##
## Each installed plugin has its own dir, named like the plugin's dir in `res://plugins`, containing
## the exported pack ([constant PACK_FILE]), [constant INSTALL_INFO_FILE] and optionally
## [constant LIB_DIR] with GDExtension libraries.[br]
## Packs and native libraries can't be unloaded, so updates and removals are staged in
## [constant PENDING_DIR] and applied by [method apply_pending] at the next start.

const PACK_FILE: String = "plugin.zip"
const INSTALL_INFO_FILE: String = "install.json"
const LIB_DIR: String = "lib"
## A staged update is a complete plugin dir, a staged removal an empty "<dir>.remove" file.
const PENDING_DIR: String = ".pending"
const REMOVE_SUFFIX: String = ".remove"

# A pack may only contain its own plugin dir, its imported resources and the caches Godot merges
# after mounting a pack.
const ALLOWED_PACK_PREFIXES: Array[String] = [".godot/imported/", ".godot/exported/"]
const ALLOWED_PACK_FILES: Array[String] = [
	".godot/global_script_class_cache.cfg", ".godot/uid_cache.bin"
]


enum Pending { NONE, UPDATE, REMOVE }


## Returns the dir names of the plugins installed in [param installs_dir].
static func list(installs_dir: String) -> Array[String]:
	var dir_names: Array[String] = []
	for dir_name in DirAccess.get_directories_at(installs_dir):
		if not dir_name.begins_with("."):
			dir_names.append(dir_name)
	return dir_names


## Applies the updates and removals staged in [param installs_dir]. Must run before any installed
## plugin is mounted.
static func apply_pending(installs_dir: String) -> void:
	var pending_dir: String = installs_dir.path_join(PENDING_DIR)
	if not DirAccess.dir_exists_absolute(pending_dir):
		return

	for file_name in DirAccess.get_files_at(pending_dir):
		if not file_name.ends_with(REMOVE_SUFFIX):
			continue
		var dir_name: String = file_name.trim_suffix(REMOVE_SUFFIX)
		var target: String = installs_dir.path_join(dir_name)
		if DirAccess.dir_exists_absolute(target) and remove_recursive(target) != OK:
			push_error("Failed to remove plugin %s" % dir_name)
			continue
		DirAccess.remove_absolute(pending_dir.path_join(file_name))

	for dir_name in DirAccess.get_directories_at(pending_dir):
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


## Loads the installed plugin in [param install_dir]: its GDExtension libraries, then its pack.
## Returns why it can't be used, empty on success.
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
	var disallowed: String = find_disallowed_pack_file(pack_path, dir_name)
	if not disallowed.is_empty():
		return "Its pack contains %s, which doesn't belong to the plugin" % disallowed

	var lib_dir: String = install_dir.path_join(LIB_DIR)
	if DirAccess.dir_exists_absolute(lib_dir):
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

	# Godot merges a pack's class and UID caches only from its own copies, which are only read
	# if they replace the existing ones.
	if not ProjectSettings.load_resource_pack(pack_path, true):
		return "Its pack failed to load"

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


## The first file in the pack at [param pack_path] that doesn't belong to plugin
## [param dir_name], empty if there's none. The pack itself if it can't be opened.
# Packs are mounted with replace_files, so a pack containing anything outside its plugin could
# replace core files.
static func find_disallowed_pack_file(pack_path: String, dir_name: String) -> String:
	var zip: ZIPReader = ZIPReader.new()
	if zip.open(pack_path) != OK:
		return pack_path

	var plugin_prefix: String = "plugins/%s/" % dir_name
	var disallowed: String = ""
	for file in zip.get_files():
		if file.ends_with("/"):
			continue
		if ".." in file.split("/") or not _is_pack_file_allowed(file, plugin_prefix):
			disallowed = file
			break

	zip.close()
	return disallowed


static func _is_pack_file_allowed(file: String, plugin_prefix: String) -> bool:
	if file.begins_with(plugin_prefix) or file in ALLOWED_PACK_FILES:
		return true
	for prefix in ALLOWED_PACK_PREFIXES:
		if file.begins_with(prefix):
			return true
	return false
