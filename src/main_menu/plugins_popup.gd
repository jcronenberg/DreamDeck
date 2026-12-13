class_name PluginsPopup
extends Control
## The popup where users can activate and configure plugins

var _plugins: Array[PluginCoordinator.Plugin]
# Dir names of the installed plugins that failed to load, listed after the plugins.
var _unloaded: Array[String] = []
# The names of all list items.
var _names: Array[String] = []
var _current_plugin: int = -1
# Kept while the search hides the plugin, so it's selected again afterwards.
var _selected_name: String = ""
var _source_label: Label = Label.new()
var _install_actions: PluginInstallActions = PluginInstallActions.new()


func _ready() -> void:
	_source_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_source_label.add_theme_font_size_override("font_size", 12)
	%PluginVersion.get_parent().add_sibling(_source_label)
	%SettingsButton.add_sibling(_install_actions)
	%PluginSelectorList.fixed_icon_size = PluginBrowser.ICON_SIZE

	PluginCoordinator.plugins_changed.connect(populate_plugins)
	PluginCoordinator.plugin_index.changed.connect(_update_item_texts)
	# Removing a plugin that failed to load takes it off the list.
	PluginCoordinator.plugin_installer.changed.connect(populate_plugins.unbind(1))
	populate_plugins()


func populate_plugins() -> void:
	%PluginSelectorList.clear()

	_plugins.clear()
	for plugin in PluginCoordinator.get_plugins():
		if PluginBrowser.matches_search(
			%SearchEdit.text, plugin.plugin_name, plugin.plugin_description
		):
			_plugins.append(plugin)

	_unloaded.clear()
	for dir_name in PluginCoordinator.plugin_installer.get_unloaded():
		if PluginBrowser.matches_search(%SearchEdit.text, _get_unloaded_name(dir_name), ""):
			_unloaded.append(dir_name)

	for plugin in _plugins:
		%PluginSelectorList.add_item(plugin.plugin_name, plugin.get_icon())
	for dir_name in _unloaded:
		%PluginSelectorList.add_item("", PluginBrowser.DEFAULT_ICON)
	_update_item_texts()

	_names.clear()
	for plugin in _plugins:
		_names.append(plugin.plugin_name)
	for dir_name in _unloaded:
		_names.append(_get_unloaded_name(dir_name))
	var selected: int = maxi(_names.find(_selected_name), 0)
	%PluginPanelMargin.visible = not _names.is_empty()
	_current_plugin = -1
	if _names.is_empty():
		return
	%PluginSelectorList.select(selected)
	_show_item(selected)


func _update_item_texts() -> void:
	for i in _plugins.size():
		var suffix: String = ""
		if _plugins[i].source != PluginCoordinator.Plugin.Source.BUNDLED:
			suffix = PluginInstallActions.get_list_suffix(_plugins[i].base_dir.get_file())
		%PluginSelectorList.set_item_text(
			i, _plugins[i].plugin_name + (" (%s)" % suffix if not suffix.is_empty() else "")
		)
	for i in _unloaded.size():
		var suffix: String = PluginInstallActions.get_list_suffix(_unloaded[i])
		%PluginSelectorList.set_item_text(
			_plugins.size() + i,
			"%s (%s)" % [_get_unloaded_name(_unloaded[i]), suffix if suffix else "not loaded"]
		)


# The name from the plugin's pack, as it isn't loaded.
func _get_unloaded_name(dir_name: String) -> String:
	var installs_dir: String = PluginCoordinator.plugin_installer.get_installs_dir()
	var plugin_json: Dictionary = InstalledPlugins.read_pack_plugin_json(
		installs_dir.path_join(dir_name).path_join(InstalledPlugins.PACK_FILE), dir_name
	)
	return str(plugin_json.get("plugin_name", dir_name))


func populate_plugin_panel(plugin: PluginCoordinator.Plugin) -> void:
	%PluginName.text = plugin.plugin_name
	%PluginVersion.text = (
		"v%s" % plugin.plugin_version if not plugin.plugin_version.is_empty() else ""
	)
	%PluginVersionWarning.visible = not plugin.is_api_compatible()
	%PluginVersionWarning.text = " Requires DreamDeck >= %s" % plugin.min_api_version
	%PluginIcon.texture = plugin.get_icon()
	%PluginDescription.text = (
		"[center][b]Description:[/b]\n%s[/center]" % [plugin.plugin_description]
	)
	%PluginDescription.visible = true
	%ActivateCheckButton.visible = true
	%ActivateCheckButton.set_pressed_no_signal(plugin.is_activated())
	%SettingsButton.visible = plugin.show_settings_button()

	match plugin.source:
		PluginCoordinator.Plugin.Source.BUNDLED:
			_source_label.text = "Bundled with DreamDeck"
		PluginCoordinator.Plugin.Source.INSTALLED:
			_source_label.text = _get_install_source(plugin.base_dir.get_file())
		PluginCoordinator.Plugin.Source.DEV:
			_source_label.text = ""
	_source_label.visible = not _source_label.text.is_empty()
	_install_actions.visible = plugin.source != PluginCoordinator.Plugin.Source.BUNDLED
	_install_actions.set_plugin(plugin.base_dir.get_file())

	for toggled_con in %ActivateCheckButton.get_signal_connection_list("toggled"):
		%ActivateCheckButton.disconnect("toggled", toggled_con["callable"])

	%ActivateCheckButton.connect("toggled", plugin.set_activated)
	%ActivateCheckButton.connect("toggled", _on_activate_check_button_toggled)


# Shows only what's known without loading it, and the button to remove it.
func _populate_unloaded_panel(dir_name: String) -> void:
	var install_info: Dictionary = PluginCoordinator.plugin_installer.get_install_info(dir_name)
	%PluginName.text = _get_unloaded_name(dir_name)
	%PluginVersion.text = "v%s" % install_info["version"] if install_info.has("version") else ""
	%PluginVersionWarning.visible = false
	%PluginIcon.texture = PluginBrowser.DEFAULT_ICON
	%PluginDescription.visible = false
	%ActivateCheckButton.visible = false
	%SettingsButton.visible = false
	_source_label.text = _get_install_source(dir_name)
	_source_label.visible = not _source_label.text.is_empty()
	_install_actions.visible = true
	_install_actions.set_plugin(dir_name)


func _get_install_source(dir_name: String) -> String:
	var install_info: Dictionary = PluginCoordinator.plugin_installer.get_install_info(dir_name)
	var index_url: String = str(install_info.get("source", ""))
	if index_url.is_empty() or index_url == PluginIndex.OFFICIAL_URL:
		return ""
	return "From %s" % PluginIndex.get_host(index_url)


func _show_item(index: int) -> void:
	if index < _plugins.size():
		populate_plugin_panel(_plugins[index])
		_current_plugin = index
	elif index - _plugins.size() < _unloaded.size():
		_populate_unloaded_panel(_unloaded[index - _plugins.size()])
		_current_plugin = -1


func _on_search_edit_text_changed(_new_text: String) -> void:
	populate_plugins()


func _on_plugin_selector_list_item_selected(index: int) -> void:
	_show_item(index)
	_selected_name = _names[index]


func _on_activate_check_button_toggled(_toggled: bool) -> void:
	# Activating fails if the plugin's native libraries don't load.
	%ActivateCheckButton.set_pressed_no_signal(_plugins[_current_plugin].is_activated())
	%SettingsButton.visible = _plugins[_current_plugin].show_settings_button()
	PluginCoordinator.save_activated_plugins()


func _on_settings_button_pressed() -> void:
	var plugin: PluginCoordinator.Plugin = _plugins[_current_plugin]
	var stack_size: int = PopupManager.get_stack_size()
	plugin.get_loader()._on_settings_button_pressed()
	# Only if the loader opened its settings in the popup
	if PopupManager.get_stack_size() > stack_size:
		PopupManager.set_title("%s settings" % plugin.plugin_name)
