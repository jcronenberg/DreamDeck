class_name SoloistSettings
extends VBoxContainer
## Settings tab for Soloist: getting the executable, the API key, pairing and its options.

const SECTION_SEPARATION: int = 20
const ROW_SEPARATION: int = 10

var _controller: SpotifyController

var _status_section: VBoxContainer
var _status_label: Label = Label.new()
var _binary_label: Label = Label.new()
var _import_button: Button = Button.new()
var _import_dialog: FileDialog = FileDialog.new()
var _import_message_label: Label = Label.new()
var _api_key_label: Label = Label.new()
var _api_key_edit: LineEdit = LineEdit.new()
var _api_key_button: Button = Button.new()
var _api_key_message_label: Label = Label.new()
var _config_editor: Config.ConfigEditor


func _init(controller: SpotifyController) -> void:
	_controller = controller
	name = "Soloist"
	theme = SpotifyTheme.create()
	add_theme_constant_override("separation", SECTION_SEPARATION)

	_status_section = _create_section("Status", [_status_label])
	add_child(_status_section)

	var download_button: Button = Button.new()
	download_button.text = "Open download page"
	download_button.pressed.connect(func() -> void: OS.shell_open(SoloistBinary.DOWNLOAD_PAGE_URL))
	_import_button.text = "Import downloaded archive"
	_import_button.pressed.connect(_on_import_button_pressed)
	for button: Button in [download_button, _import_button, _api_key_button]:
		button.theme_type_variation = SpotifyTheme.PADDED_BUTTON
	var binary_buttons: HBoxContainer = HBoxContainer.new()
	binary_buttons.add_theme_constant_override("separation", ROW_SEPARATION)
	binary_buttons.add_child(download_button)
	binary_buttons.add_child(_import_button)
	_import_message_label.visible = false
	add_child(_create_section("Soloist", [_binary_label, binary_buttons, _import_message_label]))

	_import_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_import_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_import_dialog.title = "Select the downloaded Soloist archive"
	_import_dialog.filters = SoloistBinary.ARCHIVE_FILTERS
	_import_dialog.use_native_dialog = true
	_import_dialog.force_native = true
	_import_dialog.size = Vector2i(1000, 600)
	_import_dialog.file_selected.connect(_on_archive_selected)
	add_child(_import_dialog)

	_api_key_edit.secret = true
	_api_key_edit.placeholder_text = "Soloist API key"
	_api_key_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_api_key_edit.text_submitted.connect(_on_api_key_submitted)
	_api_key_button.text = "Save key"
	_api_key_button.pressed.connect(func() -> void: _on_api_key_submitted(_api_key_edit.text))
	var api_key_row: HBoxContainer = HBoxContainer.new()
	api_key_row.add_theme_constant_override("separation", ROW_SEPARATION)
	api_key_row.add_child(_api_key_edit)
	api_key_row.add_child(_api_key_button)
	_api_key_message_label.visible = false
	add_child(_create_section("API key", [_api_key_label, api_key_row, _api_key_message_label]))

	_config_editor = _controller.config.generate_editor()
	add_child(_create_section("Options", [_config_editor]))

	_controller.soloist_state_changed.connect(_update_status)
	_update_status()
	_update_binary_info()


func _enter_tree() -> void:
	_controller.set_soloist_settings_open(true)


func _exit_tree() -> void:
	if is_instance_valid(_controller):
		_controller.set_soloist_settings_open(false)


## Applies and saves the options, which restarts Soloist if they changed.
func apply() -> void:
	_config_editor.apply()
	_config_editor.save()


func _create_section(title: String, children: Array[Control]) -> VBoxContainer:
	var section: VBoxContainer = VBoxContainer.new()
	section.add_theme_constant_override("separation", ROW_SEPARATION)
	var title_label: Label = Label.new()
	title_label.text = title
	title_label.theme_type_variation = &"HeaderSmall"
	section.add_child(title_label)
	for child in children:
		if child is Label:
			(child as Label).autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		section.add_child(child)
	return section


# The status only shows while something needs attention, not once Soloist is ready.
func _update_status() -> void:
	var device_name: String = _controller.get_soloist_device_name()
	_status_label.text = ""
	match _controller.get_soloist_state():
		SpotifyController.SoloistState.DISABLED:
			_status_label.text = (
				'Soloist is turned off. Turn on "Enable Soloist" below to play Spotify on this '
				+ "device."
			)
		SpotifyController.SoloistState.NO_BINARY:
			_status_label.text = "Soloist isn't installed yet, see below."
		SpotifyController.SoloistState.NO_API_KEY:
			_status_label.text = "Soloist needs its API key, see below."
		SpotifyController.SoloistState.STARTING:
			_status_label.text = "Starting Soloist..."
		SpotifyController.SoloistState.NOT_PAIRED:
			_status_label.text = (
				(
					"Soloist is running, but not activated yet. Open an official Spotify app on a phone "
					+ 'or computer on the same network and pick "%s" as the playback device. This '
					+ "is only needed once."
				)
				% device_name
			)
		SpotifyController.SoloistState.EXPIRED:
			_status_label.text = (
				(
					"This Soloist build has expired, Spotify only lets each build run for %d days. "
					+ "Download the latest one and import it below."
				)
				% SoloistBinary.BUILD_LIFETIME_DAYS
			)
		SpotifyController.SoloistState.FAILED:
			_status_label.text = (
				"Soloist stopped with an error:\n" + _controller.soloist_process.error_text
			)

	if _controller.soloist_busy:
		_status_label.text = "Soloist is stopped while its setup changes..."
	_status_section.visible = not _status_label.text.is_empty()
	_import_button.disabled = _controller.soloist_busy
	_api_key_button.disabled = _controller.soloist_busy
	if _controller.has_soloist_api_key():
		_api_key_label.text = "An API key is saved, enter a new one to replace it."
	else:
		_api_key_label.text = "No API key saved yet."


func _update_binary_info() -> void:
	var binary: String = _controller.get_soloist_binary()
	if binary.is_empty():
		_binary_label.text = (
			(
				"Soloist isn't bundled with DreamDeck. Download the archive for %s (%s) from Spotify's "
				+ "Soloist page, then import it here. If a soloist executable is in PATH, it gets used "
				+ "as well, an imported one takes priority."
			)
			% [OS.get_name(), Engine.get_architecture_name()]
		)
		return

	var lines: PackedStringArray = []
	if binary.get_base_dir() == _controller.get_soloist_install_dir():
		lines.append("Using the imported Soloist.")
	else:
		lines.append("Using Soloist from PATH: %s" % binary)

	var probe: Dictionary = SoloistBinary.probe(binary)
	var version: String = probe["version"]
	if version.is_empty():
		if probe["exit_code"] == SoloistBinary.EXIT_CODE_EXPIRED:
			lines.append("This build has expired.")
		else:
			lines.append("It doesn't run (exit code %d)." % probe["exit_code"])
	else:
		lines.append(version)
		var expiry: int = SoloistBinary.expiry_time(version)
		if expiry > 0:
			var days_left: int = SoloistBinary.days_left(expiry)
			if days_left < 0:
				lines.append("This build has expired.")
			else:
				lines.append("Expires in about %d days." % days_left)
	_binary_label.text = "\n".join(lines)


func _on_import_button_pressed() -> void:
	_import_dialog.current_dir = OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS)
	_import_dialog.show()


func _on_archive_selected(path: String) -> void:
	_show_message(_import_message_label, "Importing %s..." % path.get_file())
	_controller.import_soloist_archive(path, _on_import_finished)


func _on_import_finished(error: String) -> void:
	_show_message(_import_message_label, error if error else "Soloist got imported.")
	_update_binary_info()
	_update_status()


func _on_api_key_submitted(api_key: String) -> void:
	if api_key.strip_edges().is_empty():
		_show_message(_api_key_message_label, "Enter the API key first.")
		return
	_show_message(_api_key_message_label, "Saving...")
	_controller.set_soloist_api_key(api_key, _on_api_key_saved)


func _on_api_key_saved(error: String) -> void:
	if error.is_empty():
		_api_key_edit.clear()
	_show_message(_api_key_message_label, error if error else "The API key got saved.")
	_update_status()


func _show_message(label: Label, text: String) -> void:
	label.text = text
	label.visible = true
