class_name SpotifyTrackRow
extends SpotifyTapButton
## A touch sized list row for a track: optional cover, title, artists, duration and a menu button.

## [param anchor] is the global rect to place the menu at: the menu button's, or a zero size one
## at the cursor for a right click.
signal menu_requested(row: SpotifyTrackRow, anchor: Rect2)

const ROW_HEIGHT: float = 64.0
const COVER_SIZE: float = 48.0
# Lighter than a hovered or pressed row, so it still stands out under the cursor
const SELECTED_COLOR: Color = Color(1, 1, 1, 0.14)

# Shared by all selected rows
static var _selected_style: StyleBoxFlat = null

var track: Dictionary
## The track's position in the list it's shown in.
var index: int
## Whether the row is selected, see [method SpotifyBrowserWindow.create_track_row]. Shown with a
## lighter background.
var selected: bool = false:
	set(value):
		selected = value
		for style_name in ["normal", "hover", "pressed", "hover_pressed"]:
			if selected:
				add_theme_stylebox_override(style_name, _get_selected_style())
			else:
				remove_theme_stylebox_override(style_name)

var _title_label: Label
var _status_label: Label = create_label("", 14, 0.8)


func _init(
	row_track: Dictionary, row_index: int, show_cover: bool, image_cache: SpotifyImageCache
) -> void:
	track = row_track
	index = row_index
	custom_minimum_size.y = ROW_HEIGHT
	size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var margin: MarginContainer = MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 8)
	margin.add_theme_constant_override("margin_right", 4)
	add_child(margin)
	var hbox: HBoxContainer = HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 12)
	margin.add_child(hbox)

	if show_cover:
		var cover: TextureRect = TextureRect.new()
		cover.custom_minimum_size = Vector2(COVER_SIZE, COVER_SIZE)
		cover.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		cover.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		cover.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		hbox.add_child(cover)
		image_cache.fetch_into(SpotifyItems.cover_url(track, int(COVER_SIZE)), cover)

	var text_box: VBoxContainer = VBoxContainer.new()
	text_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_box.alignment = BoxContainer.ALIGNMENT_CENTER
	text_box.add_theme_constant_override("separation", 0)
	hbox.add_child(text_box)
	_title_label = create_label(str(track.get("name", "")), 18, 1.0)
	text_box.add_child(_title_label)
	text_box.add_child(create_label(SpotifyItems.artist_names(track), 14, 0.6))

	keep_full_width(_status_label)
	_status_label.visible = false
	hbox.add_child(_status_label)

	var duration: Label = create_label(
		SpotifyItems.format_duration(int(track.get("duration_ms", 0))), 14, 0.6
	)
	duration.size_flags_horizontal = Control.SIZE_SHRINK_END
	keep_full_width(duration)
	hbox.add_child(duration)

	pass_input_through(margin)

	var menu_button: Button = Button.new()
	menu_button.text = "..."
	menu_button.flat = true
	menu_button.focus_mode = Control.FOCUS_NONE
	menu_button.custom_minimum_size = Vector2(56, 0)
	menu_button.pressed.connect(
		func() -> void: menu_requested.emit(self, menu_button.get_global_rect())
	)
	hbox.add_child(menu_button)

	if not SpotifyItems.is_playable(track):
		modulate.a = 0.4


## Shows [param status_text] next to the duration (hidden if empty), and the title in the accent
## color with [param highlight].
func set_status(status_text: String, highlight: bool) -> void:
	_status_label.text = status_text
	_status_label.visible = not status_text.is_empty()
	if highlight:
		_title_label.add_theme_color_override("font_color", SpotifyTheme.ACCENT_COLOR)
	else:
		_title_label.remove_theme_color_override("font_color")


static func _get_selected_style() -> StyleBoxFlat:
	if not _selected_style:
		_selected_style = StyleBoxFlat.new()
		_selected_style.bg_color = SELECTED_COLOR
		_selected_style.set_corner_radius_all(SpotifyBrowserWindow.CORNER_RADIUS)
	return _selected_style


# Opens on release like desktop context menus, so the release can't pick a menu item
func _gui_input(event: InputEvent) -> void:
	var mouse_event: InputEventMouseButton = event as InputEventMouseButton
	if mouse_event and mouse_event.button_index == MOUSE_BUTTON_RIGHT and not mouse_event.pressed:
		accept_event()
		menu_requested.emit(self, Rect2(mouse_event.global_position, Vector2.ZERO))
