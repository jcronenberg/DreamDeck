class_name PluginInstallActions
extends VBoxContainer
## Shows the install state of a plugin with the buttons to install, update or remove it.

const ERROR_COLOR: Color = Color(1, 0.4, 0.4)

## Points to the Installed tab once the plugin is installed, for the plugin browser.
var hint_installed: bool = false

var _dir_name: String = ""
var _status_label: Label = Label.new()
var _progress_bar: ProgressBar = ProgressBar.new()
var _install_button: Button = Button.new()
var _remove_button: Button = Button.new()
var _undo_button: Button = Button.new()
var _restart_button: Button = Button.new()


func _init() -> void:
	add_theme_constant_override("separation", 10)

	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_status_label)

	_progress_bar.custom_minimum_size = Vector2(300, 0)
	_progress_bar.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_progress_bar.max_value = 1.0
	add_child(_progress_bar)

	var buttons: HBoxContainer = HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	buttons.add_theme_constant_override("separation", 10)
	for button in [_install_button, _remove_button, _undo_button, _restart_button]:
		button.custom_minimum_size = Vector2(150, 0)
		buttons.add_child(button)
	add_child(buttons)

	_remove_button.text = "Remove"
	_undo_button.text = "Undo"
	_restart_button.text = "Restart now"
	_install_button.pressed.connect(_on_install_button_pressed)
	_remove_button.pressed.connect(_on_remove_button_pressed)
	_undo_button.pressed.connect(_on_undo_button_pressed)
	_restart_button.pressed.connect(PluginCoordinator.restart)


func _ready() -> void:
	PluginCoordinator.plugin_index.changed.connect(refresh)
	PluginCoordinator.plugin_installer.changed.connect(_on_installer_changed)
	PluginCoordinator.plugins_changed.connect(refresh)
	refresh()


func _process(_delta: float) -> void:
	var progress: float = _installer().get_progress(_dir_name)
	_progress_bar.indeterminate = progress < 0.0
	_progress_bar.value = maxf(progress, 0.0)


## Shows the plugin in [param dir_name], the name of its dir in `res://plugins`.
func set_plugin(dir_name: String) -> void:
	_dir_name = dir_name
	refresh()


## A short state for plugin lists, e.g. "update available". Empty if there's nothing to point out.
static func get_list_suffix(dir_name: String) -> String:
	var installer: PluginInstaller = PluginCoordinator.plugin_installer
	if installer.get_pending(dir_name) != InstalledPlugins.Pending.NONE:
		return "restart to apply"
	if installer.is_downloading(dir_name):
		return "downloading"
	if not _get_update(dir_name).is_empty():
		return "update available"
	return ""


## The version [param dir_name] can be updated to, empty if there's none. Updates only come from
## the index the plugin was installed from.
static func _get_update(dir_name: String) -> String:
	var installer: PluginInstaller = PluginCoordinator.plugin_installer
	var entry: PluginIndex.Entry = PluginCoordinator.plugin_index.get_entry(dir_name)
	var plugin: PluginCoordinator.Plugin = PluginCoordinator.find_plugin_by_dir(dir_name)
	if not entry or not installer.is_installed(dir_name):
		return ""
	if plugin and plugin.source == PluginCoordinator.Plugin.Source.DEV:
		return ""
	var info: Dictionary = installer.get_install_info(dir_name)
	var source: String = str(info.get("source", ""))
	if (source if not source.is_empty() else PluginIndex.OFFICIAL_URL) != entry.index_url:
		return ""
	var release: PluginIndex.Release = entry.get_installable()
	if not release or PluginIndex.compare_versions(release.version, str(info.get("version"))) <= 0:
		return ""
	return release.version


## Updates the shown state.
func refresh() -> void:
	var installer: PluginInstaller = _installer()
	var entry: PluginIndex.Entry = PluginCoordinator.plugin_index.get_entry(_dir_name)
	var plugin: PluginCoordinator.Plugin = PluginCoordinator.find_plugin_by_dir(_dir_name)
	var installed: bool = installer.is_installed(_dir_name)
	var downloading: bool = installer.is_downloading(_dir_name)
	var pending: InstalledPlugins.Pending = installer.get_pending(_dir_name)
	var update: String = _get_update(_dir_name)

	var status: String = ""
	_install_button.visible = false
	_remove_button.visible = false
	_undo_button.visible = false
	_restart_button.visible = false

	if downloading:
		status = "Downloading..."
	elif plugin and plugin.source == PluginCoordinator.Plugin.Source.DEV:
		status = "Using the checkout in %s" % plugin.base_dir
	elif pending == InstalledPlugins.Pending.REMOVE:
		status = "Removed, restart DreamDeck to apply"
		_undo_button.visible = true
		_restart_button.visible = true
	elif pending == InstalledPlugins.Pending.UPDATE:
		status = (
			"Updated to v%s, restart DreamDeck to apply" % installer.get_pending_version(_dir_name)
		)
		_undo_button.visible = true
		_restart_button.visible = true
	elif installed:
		if not PluginCoordinator.is_install_mounted(_dir_name):
			var problem: String = PluginCoordinator.get_install_problem(_dir_name)
			status = "Not loaded: %s" % problem if not problem.is_empty() else "Not loaded"
		elif not update.is_empty():
			status = "Version %s is available" % update
		elif hint_installed and plugin and not plugin.is_activated():
			status = "Installed, activate it in the Installed tab"
		_install_button.visible = not update.is_empty()
		_install_button.text = "Update"
		_remove_button.visible = true
	elif entry:
		var conflict: PluginCoordinator.Plugin = PluginCoordinator.find_name_conflict(
			_dir_name, entry.get_names()
		)
		if conflict:
			status = "Can't be installed next to %s, which has the same name" % conflict.plugin_name
		elif entry.get_installable():
			_install_button.visible = true
			_install_button.text = "Install"
		else:
			status = entry.get_unavailable_reason()

	var error: String = installer.get_error(_dir_name)
	_status_label.text = error if not error.is_empty() else status
	_status_label.visible = not _status_label.text.is_empty()
	if error.is_empty():
		_status_label.remove_theme_color_override("font_color")
	else:
		_status_label.add_theme_color_override("font_color", ERROR_COLOR)
	_progress_bar.visible = downloading
	set_process(downloading)


func _on_install_button_pressed() -> void:
	var entry: PluginIndex.Entry = PluginCoordinator.plugin_index.get_entry(_dir_name)
	if entry:
		_installer().install(entry)


func _on_remove_button_pressed() -> void:
	_installer().remove(_dir_name)


func _on_undo_button_pressed() -> void:
	_installer().cancel_pending(_dir_name)


func _on_installer_changed(dir_name: String) -> void:
	if dir_name == _dir_name:
		refresh()


func _installer() -> PluginInstaller:
	return PluginCoordinator.plugin_installer
