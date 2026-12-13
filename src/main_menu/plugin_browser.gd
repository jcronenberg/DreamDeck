class_name PluginBrowser
extends VBoxContainer
## Lists the plugins offered by the plugin indexes, to install them.

const ICON_SIZE: Vector2i = Vector2i(32, 32)
const DEFAULT_ICON: Texture2D = preload("res://resources/icons/dreamdeck.png")
const ERROR_COLOR: Color = Color(1, 0.4, 0.4)

var _entries: Array[PluginIndex.Entry] = []
# Kept while the search hides the plugin, so it's selected again afterwards.
var _selected_dir: String = ""
var _shown_dir: String = ""
var _message: String = ""
var _message_is_error: bool = false

var _status_label: Label = Label.new()
var _search_edit: LineEdit = LineEdit.new()
# Shown in the popup's tab bar while this tab is selected.
var _tab_bar_buttons: HBoxContainer = HBoxContainer.new()
var _refresh_button: Button = Button.new()
var _list: ItemList = ItemList.new()
var _detail: VBoxContainer = VBoxContainer.new()
var _name_label: Label = Label.new()
var _version_label: Label = Label.new()
var _icon_rect: TextureRect = TextureRect.new()
var _description_label: RichTextLabel = RichTextLabel.new()
var _actions: PluginInstallActions = PluginInstallActions.new()
var _file_dialog: FileDialog = FileDialog.new()


func _init() -> void:
	add_theme_constant_override("separation", 10)

	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_status_label)

	_tab_bar_buttons.add_theme_constant_override("separation", 8)
	var file_button: Button = Button.new()
	file_button.text = "Install from file"
	file_button.pressed.connect(_file_dialog.show)
	_refresh_button.text = "Refresh"
	_refresh_button.pressed.connect(PluginCoordinator.plugin_index.fetch)
	for button in [file_button, _refresh_button]:
		button.theme_type_variation = &"TabBarButton"
		button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_tab_bar_buttons.add_child(button)

	var hbox: HBoxContainer = HBoxContainer.new()
	hbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	hbox.add_theme_constant_override("separation", 20)
	add_child(hbox)

	var sidebar: VBoxContainer = VBoxContainer.new()
	sidebar.custom_minimum_size = Vector2(250, 0)
	sidebar.add_theme_constant_override("separation", 10)
	hbox.add_child(sidebar)
	_search_edit.placeholder_text = "Search"
	_search_edit.clear_button_enabled = true
	_search_edit.text_changed.connect(_populate.unbind(1))
	sidebar.add_child(_search_edit)
	var list_scroll: ScrollContainer = ScrollContainer.new()
	list_scroll.custom_minimum_size = Vector2(250, 0)
	list_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sidebar.add_child(list_scroll)
	_list.custom_minimum_size = Vector2(250, 0)
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.theme_type_variation = &"SimpleSelectionItemList"
	_list.auto_height = true
	_list.fixed_icon_size = ICON_SIZE
	_list.item_selected.connect(_on_item_selected)
	list_scroll.add_child(_list)

	var detail_scroll: ScrollContainer = ScrollContainer.new()
	detail_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hbox.add_child(detail_scroll)
	_detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_detail.add_theme_constant_override("separation", 20)
	detail_scroll.add_child(_detail)

	var header: VBoxContainer = VBoxContainer.new()
	header.add_theme_constant_override("separation", 8)
	_name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	header.add_child(_name_label)
	_version_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_version_label.add_theme_font_size_override("font_size", 12)
	header.add_child(_version_label)
	_detail.add_child(header)

	_icon_rect.custom_minimum_size = Vector2(200, 200)
	_icon_rect.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_icon_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_icon_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_detail.add_child(_icon_rect)

	_description_label.bbcode_enabled = true
	_description_label.fit_content = true
	_description_label.scroll_active = false
	_detail.add_child(_description_label)

	_actions.hint_installed = true
	_detail.add_child(_actions)

	_file_dialog.use_native_dialog = true
	_file_dialog.force_native = true
	_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_file_dialog.filters = ["*.zip;Plugin archive"]
	_file_dialog.title = "Choose a plugin archive"
	_file_dialog.size = Vector2(1000, 600)
	_file_dialog.initial_position = Window.WINDOW_INITIAL_POSITION_CENTER_PRIMARY_SCREEN
	_file_dialog.file_selected.connect(_on_file_selected)
	add_child(_file_dialog)


# In 4.7 the TabBar's parent is an HBoxContainer spanning the tab row, so the buttons line up
# right of the tabs.
func _enter_tree() -> void:
	var tab_container: Node = get_parent()
	while tab_container and not tab_container is TabContainer:
		tab_container = tab_container.get_parent()
	if tab_container:
		tab_container.get_tab_bar().get_parent().add_child(_tab_bar_buttons)
	_tab_bar_buttons.visible = is_visible_in_tree()


# The popup keeps its tab bar, while its tabs get removed, e.g. for a nested popup level.
func _exit_tree() -> void:
	# On free, the predelete notification below comes first.
	if is_instance_valid(_tab_bar_buttons) and _tab_bar_buttons.get_parent():
		_tab_bar_buttons.get_parent().remove_child(_tab_bar_buttons)


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED:
		_tab_bar_buttons.visible = is_visible_in_tree()
	elif what == NOTIFICATION_PREDELETE:
		_tab_bar_buttons.free()


func _ready() -> void:
	PluginCoordinator.plugin_index.changed.connect(_populate)
	PluginCoordinator.plugin_index.icon_loaded.connect(_on_icon_loaded)
	PluginCoordinator.plugin_installer.changed.connect(_on_installer_changed)
	PluginCoordinator.plugins_changed.connect(_populate)
	PluginCoordinator.plugin_index.fetch()
	_populate()


## Whether a plugin named [param plugin_name] matches the search [param query].
static func matches_search(query: String, plugin_name: String, description: String) -> bool:
	query = query.strip_edges()
	return query.is_empty() or plugin_name.containsn(query) or description.containsn(query)


func _populate() -> void:
	_entries = PluginCoordinator.plugin_index.get_entries().filter(
		func(entry: PluginIndex.Entry) -> bool:
			return matches_search(_search_edit.text, entry.plugin_name, entry.description)
	)
	_list.clear()
	for entry in _entries:
		var icon: Texture2D = PluginCoordinator.plugin_index.get_icon(entry.icon_url)
		_list.add_item(_get_item_text(entry), icon if icon else DEFAULT_ICON)

	var selected: int = _entries.find_custom(
		func(entry: PluginIndex.Entry) -> bool: return entry.dir_name == _selected_dir
	)
	if selected == -1 and not _entries.is_empty():
		selected = 0
	if selected != -1:
		_list.select(selected)
	_show_entry(_entries[selected] if selected != -1 else null)
	_update_status()


func _get_item_text(entry: PluginIndex.Entry) -> String:
	var suffix: String = PluginInstallActions.get_list_suffix(entry.dir_name)
	if suffix.is_empty() and PluginCoordinator.find_plugin_by_dir(entry.dir_name):
		suffix = "installed"
	return entry.plugin_name + (" (%s)" % suffix if not suffix.is_empty() else "")


func _show_entry(entry: PluginIndex.Entry) -> void:
	_detail.visible = entry != null
	if not entry:
		return

	_shown_dir = entry.dir_name
	_name_label.text = entry.plugin_name
	var release: PluginIndex.Release = entry.get_installable()
	var details: Array[String] = []
	if release:
		details.append("v%s" % release.version)
	if not entry.is_official():
		details.append("from %s" % PluginIndex.get_host(entry.index_url))
	_version_label.text = ", ".join(details)
	_version_label.visible = not details.is_empty()
	var icon: Texture2D = PluginCoordinator.plugin_index.get_icon(entry.icon_url)
	_icon_rect.texture = icon if icon else DEFAULT_ICON
	# Third-party descriptions are plain text.
	_description_label.text = (
		"[center][b]Description:[/b]\n%s[/center]" % entry.description.replace("[", "[lb]")
	)
	_actions.set_plugin(entry.dir_name)


func _update_status() -> void:
	var index: PluginIndex = PluginCoordinator.plugin_index
	var lines: Array[String] = []
	if not _message.is_empty():
		lines.append(_message)
	if index.is_fetching() and index.has_data():
		lines.append("Checking for updates...")
	elif index.is_fetching():
		lines.append("Loading the plugin list...")
	else:
		lines.append_array(index.get_errors().values())
		if index.has_data() and _entries.is_empty() and _search_edit.text.strip_edges().is_empty():
			lines.append("No plugins available.")

	_status_label.text = "\n".join(lines)
	_status_label.visible = not _status_label.text.is_empty()
	var is_error: bool = (
		_message_is_error or (not index.is_fetching() and not index.get_errors().is_empty())
	)
	if is_error:
		_status_label.add_theme_color_override("font_color", ERROR_COLOR)
	else:
		_status_label.remove_theme_color_override("font_color")
	_refresh_button.disabled = index.is_fetching()


func _on_item_selected(index: int) -> void:
	_selected_dir = _entries[index].dir_name
	_show_entry(_entries[index])


func _on_icon_loaded(url: String) -> void:
	for i in _entries.size():
		if _entries[i].icon_url == url:
			_list.set_item_icon(i, PluginCoordinator.plugin_index.get_icon(url))
			if _entries[i].dir_name == _shown_dir:
				_icon_rect.texture = PluginCoordinator.plugin_index.get_icon(url)


func _on_installer_changed(dir_name: String) -> void:
	for i in _entries.size():
		if _entries[i].dir_name == dir_name:
			_list.set_item_text(i, _get_item_text(_entries[i]))


func _on_file_selected(path: String) -> void:
	var installer: PluginInstaller = PluginCoordinator.plugin_installer
	var error: String = installer.install_file(path)
	_message_is_error = not error.is_empty()
	if _message_is_error:
		_message = "%s: %s" % [path.get_file(), error]
	elif installer.get_pending(installer.last_installed_dir) == InstalledPlugins.Pending.UPDATE:
		_message = "Updated %s, restart DreamDeck to apply" % path.get_file()
	else:
		_message = "Installed %s, activate it in the Installed tab" % path.get_file()
	_update_status()
