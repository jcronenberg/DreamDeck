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


## Loads the installed plugin in [param install_dir]: its GDExtension libraries, then its pack.
## Returns false if the plugin can't be used.
static func mount(install_dir: String) -> bool:
	var dir_name: String = install_dir.get_file()

	var godot_version: String = str(read_install_info(install_dir).get("godot_version", ""))
	if not godot_version.is_empty() and not is_godot_version_compatible(godot_version):
		push_warning(
			(
				"Plugin %s: Not loading it, it was built for Godot %s but this is Godot %s"
				% [dir_name, godot_version, Engine.get_version_info()["string"]]
			)
		)
		return false

	var pack_path: String = install_dir.path_join(PACK_FILE)
	if not FileAccess.file_exists(pack_path):
		push_error("Plugin %s: Not loading it, %s is missing" % [dir_name, pack_path])
		return false
	if not _is_pack_allowed(pack_path, dir_name):
		return false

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
				push_error("Plugin %s: Failed to load %s (%d)" % [dir_name, file_name, status])
				return false

	# Godot merges a pack's class and UID caches only from its own copies, which are only read
	# if they replace the existing ones.
	if not ProjectSettings.load_resource_pack(pack_path, true):
		push_error("Plugin %s: Failed to load %s" % [dir_name, pack_path])
		return false

	return true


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


# Packs are mounted with replace_files, so a pack containing anything outside its plugin could
# replace core files.
static func _is_pack_allowed(pack_path: String, dir_name: String) -> bool:
	var zip: ZIPReader = ZIPReader.new()
	if zip.open(pack_path) != OK:
		push_error("Plugin %s: Failed to open %s" % [dir_name, pack_path])
		return false

	var plugin_prefix: String = "plugins/%s/" % dir_name
	var allowed: bool = true
	for file in zip.get_files():
		if file.ends_with("/"):
			continue
		if ".." in file.split("/") or not _is_pack_file_allowed(file, plugin_prefix):
			push_error("Plugin %s: Not loading it, its pack contains %s" % [dir_name, file])
			allowed = false
			break

	zip.close()
	return allowed


static func _is_pack_file_allowed(file: String, plugin_prefix: String) -> bool:
	if file.begins_with(plugin_prefix) or file in ALLOWED_PACK_FILES:
		return true
	for prefix in ALLOWED_PACK_PREFIXES:
		if file.begins_with(prefix):
			return true
	return false
