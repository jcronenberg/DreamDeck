class_name SoloistNoticeWindow
extends Window
## A dismissable window telling the user about a Soloist problem, e.g. an expiring build.
##
## An embedded subwindow like [SpotifyBrowserWindow], not a PopupManager popup, so it can't
## replace a popup the user has open.

## Emitted when the user asked for the plugin settings, the window hides itself.
signal settings_requested

const WINDOW_SIZE: Vector2i = Vector2i(560, 260)
const BACKGROUND_COLOR: Color = Color(0.09, 0.09, 0.09)

var _message_label: Label = Label.new()
var _download_button: Button = Button.new()


func _init() -> void:
	# Hidden until show_notice(), a new Window is visible by default
	visible = false
	title = "Soloist"
	min_size = Vector2i(320, 200)
	close_requested.connect(hide)
	theme = SpotifyTheme.create()
	_build_ui()


## Shows [param message], replacing a notice that's still open. [param show_download] adds a
## button opening Soloist's download page.
func show_notice(message: String, show_download: bool) -> void:
	_message_label.text = message
	_download_button.visible = show_download
	if not visible:
		var parent_size: Vector2i = get_parent().get_viewport().get_visible_rect().size
		popup_centered(WINDOW_SIZE.min(parent_size))
	grab_focus()


func _build_ui() -> void:
	var background: PanelContainer = PanelContainer.new()
	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = BACKGROUND_COLOR
	background.add_theme_stylebox_override("panel", style)
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(background)

	var margin: MarginContainer = MarginContainer.new()
	for side in ["margin_left", "margin_top", "margin_right", "margin_bottom"]:
		margin.add_theme_constant_override(side, 16)
	background.add_child(margin)
	var vbox: VBoxContainer = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 16)
	margin.add_child(vbox)

	_message_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_message_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_message_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_message_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_message_label.add_theme_font_size_override("font_size", 18)
	vbox.add_child(_message_label)

	var buttons: HBoxContainer = HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 12)
	vbox.add_child(buttons)
	_download_button.text = "Open download page"
	_download_button.pressed.connect(func() -> void: OS.shell_open(SoloistBinary.DOWNLOAD_PAGE_URL))
	buttons.add_child(_download_button)
	var settings_button: Button = Button.new()
	settings_button.text = "Open settings"
	settings_button.pressed.connect(
		func() -> void:
			hide()
			settings_requested.emit()
	)
	buttons.add_child(settings_button)
	var dismiss_button: Button = Button.new()
	dismiss_button.text = "Dismiss"
	dismiss_button.pressed.connect(hide)
	buttons.add_child(dismiss_button)
	for button: Button in [_download_button, settings_button, dismiss_button]:
		button.theme_type_variation = SpotifyTheme.PADDED_BUTTON
		button.focus_mode = Control.FOCUS_NONE
		button.custom_minimum_size.y = 48
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
