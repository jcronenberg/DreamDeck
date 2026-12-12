class_name SpotifyDeviceButton
extends Button
## A device dropdown with the OptionButton methods the panel and the mini player use. Its list
## marks the selected device with a background instead of PopupMenu's radio circle.

## Emitted when a different item than the selected one got picked, which is then selected.
signal item_selected(index: int)

const ROW_HEIGHT: float = 48.0
const FONT_SIZE: int = 20
const SELECTED_COLOR: Color = Color(SpotifyTheme.ACCENT_COLOR, 0.35)
const HOVER_COLOR: Color = Color(1, 1, 1, 0.06)
const PRESSED_COLOR: Color = Color(1, 1, 1, 0.1)
const CORNER_RADIUS: int = 8
const ROW_PADDING: float = 16.0
# Looks like an OptionButton, a type variation of that doesn't resolve for a Button
const STYLE_NAMES: Array[StringName] = [&"normal", &"hover", &"pressed", &"disabled", &"focus"]
const COLOR_NAMES: Array[StringName] = [
	&"font_color",
	&"font_hover_color",
	&"font_pressed_color",
	&"font_hover_pressed_color",
	&"font_focus_color",
	&"font_disabled_color",
]

## The selected item's index, -1 for none.
var selected: int = -1

var _items: PackedStringArray = []
var _disabled: Array[bool] = []
var _popup: PopupPanel = PopupPanel.new()
var _list: VBoxContainer = VBoxContainer.new()
# Process frame the list got hidden in, see _show_list()
var _hidden_frame: int = -1
# The arrow points where the list opens, see _opens_up()
var _arrow_down: Texture2D
var _arrow_up: Texture2D


func _init() -> void:
	clip_text = true
	text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	# Like OptionButton, so the press that closed the list can be told apart, see _show_list()
	action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS
	pressed.connect(_show_list)
	_popup.popup_hide.connect(func() -> void: _hidden_frame = Engine.get_process_frames())
	item_rect_changed.connect(_update_arrow)
	_list.add_theme_constant_override("separation", 0)
	_popup.add_child(_list)
	add_child(_popup)


# Overrides would notify a theme change again, so only when entering the tree
func _notification(what: int) -> void:
	if what != NOTIFICATION_ENTER_TREE:
		return
	for style_name in STYLE_NAMES:
		add_theme_stylebox_override(style_name, get_theme_stylebox(style_name, "OptionButton"))
	for color_name in COLOR_NAMES:
		add_theme_color_override(color_name, get_theme_color(color_name, "OptionButton"))
	_arrow_down = get_theme_icon("arrow", "OptionButton")
	var image: Image = _arrow_down.get_image()
	image.flip_y()
	_arrow_up = ImageTexture.create_from_image(image)
	icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_update_arrow()
	if not get_viewport().size_changed.is_connected(_update_arrow):
		get_viewport().size_changed.connect(_update_arrow)


func clear() -> void:
	_items.clear()
	_disabled.clear()
	select(-1)


## Adds an item, [param _id] is only there to match OptionButton.
func add_item(label: String, _id: int = -1) -> void:
	_items.append(label)
	_disabled.append(false)


func set_item_disabled(index: int, disabled: bool) -> void:
	_disabled[index] = disabled


func get_item_count() -> int:
	return _items.size()


func select(index: int) -> void:
	selected = index if index >= 0 and index < _items.size() else -1
	text = _items[selected] if selected >= 0 else ""


# Lists the items as they are now. Changes while it's open only show the next time, so nothing
# moves under the finger.
func _show_list() -> void:
	# A press on the button closes the open list instead. The list may have closed already from
	# the same press, as a click outside of it.
	if _popup.visible:
		_popup.hide()
		return
	if Engine.get_process_frames() - _hidden_frame <= 1:
		return
	for child in _list.get_children():
		_list.remove_child(child)
		child.queue_free()
	for i in _items.size():
		_list.add_child(_create_row(_items[i], _disabled[i], i == selected))
	if _items.is_empty():
		return
	_list.custom_minimum_size.x = size.x
	_popup.reset_size()

	var viewport_size: Vector2 = get_viewport_rect().size
	var rect: Rect2 = get_global_rect()
	var popup_size: Vector2 = Vector2(_popup.size)
	var popup_position: Vector2 = Vector2(
		rect.end.x - popup_size.x, rect.position.y - popup_size.y if _opens_up() else rect.end.y
	)
	var max_position: Vector2 = (viewport_size - popup_size).max(Vector2.ZERO)
	popup_position = popup_position.clamp(Vector2.ZERO, max_position)
	var popup_rect: Rect2i = Rect2i(Vector2i(popup_position), Vector2i(popup_size))
	if _popup.is_embedded():
		# Embedded popups are positioned in the embedder's coordinates, e.g. the browser's parent's
		var window: Window = get_window()
		if window.is_embedded():
			popup_rect.position += window.position
		_popup.popup(popup_rect)
	else:
		_popup.popup_on_parent(popup_rect)


# Towards the larger part of the window, so the arrow can show the way before the list is known.
func _opens_up() -> bool:
	return get_global_rect().get_center().y > get_viewport_rect().size.y / 2.0


func _update_arrow() -> void:
	if _arrow_down and is_inside_tree():
		icon = _arrow_up if _opens_up() else _arrow_down


func _create_row(label: String, disabled: bool, is_selected: bool) -> Button:
	var row: Button = Button.new()
	row.text = label
	row.disabled = disabled
	row.alignment = HORIZONTAL_ALIGNMENT_LEFT
	row.focus_mode = Control.FOCUS_NONE
	row.custom_minimum_size.y = ROW_HEIGHT
	row.add_theme_font_size_override("font_size", FONT_SIZE)
	var normal: Color = SELECTED_COLOR if is_selected else Color.TRANSPARENT
	for style_name in ["normal", "disabled", "focus"]:
		row.add_theme_stylebox_override(style_name, _create_style(normal))
	row.add_theme_stylebox_override(
		"hover", _create_style(SELECTED_COLOR if is_selected else HOVER_COLOR)
	)
	for style_name in ["pressed", "hover_pressed"]:
		row.add_theme_stylebox_override(style_name, _create_style(PRESSED_COLOR))
	row.pressed.connect(_on_row_pressed.bind(label))
	return row


func _create_style(color: Color) -> StyleBoxFlat:
	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = color
	style.set_corner_radius_all(CORNER_RADIUS)
	style.content_margin_left = ROW_PADDING
	style.content_margin_right = ROW_PADDING
	return style


# By label, the items may have changed while the list was open
func _on_row_pressed(label: String) -> void:
	_popup.hide()
	var index: int = _items.find(label)
	if index < 0 or index == selected or _disabled[index]:
		return
	select(index)
	item_selected.emit(index)
