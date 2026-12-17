class_name MacroActionButton
extends MacroButtonBase

## Emitted when a change to this button has happened.
signal button_changed

const LONG_PRESS_FILL_COLOR: Color = Color(1, 1, 1, 0.15)
## Part of the long press time that passes before the fill shows, so normal presses don't flash it.
const LONG_PRESS_FILL_DELAY: float = 0.75
# Icon-only padding, shrunk on small buttons where a fixed one would leave no room for the icon.
const ICON_PADDING: float = 20.0
const ICON_PADDING_RATIO: float = 0.15

## The [Macroboard] a button was/is being dragged on.
## Used by [Macroboard] to decide if button has moved from a different one.
var dragging_macroboard: Macroboard = null

## Set by the owning [Macroboard] while its buttons are being edited
## (open editor on click, allow dragging).
var force_edit_mode: bool = false

## The [Macroboard] this button is on, for its long press settings.
var macroboard: Macroboard = null

var _button_label: String = ""
var _icon_path: String = ""
var _show_button_label: bool = false
var _actions: Array[PluginCoordinator.PluginAction]

var _exec_thread: Thread = null

# Seconds held so far, -1 while no long press is running.
var _hold_time: float = -1.0
var _long_press_time: float = 0.0
var _long_press_fill: StyleBoxFlat
# Set when a long press opened the editor, so the release doesn't run the actions.
var _long_press_opened: bool = false


func _ready() -> void:
	# Required for dragging to work
	mouse_filter = Control.MOUSE_FILTER_PASS
	gui_input.connect(_on_gui_input)
	resized.connect(_update_icon_padding)

	apply_change()

	set_process(false)


func _process(delta: float) -> void:
	if _exec_thread and _exec_thread.is_started() and not _exec_thread.is_alive():
		_exec_thread.wait_to_finish()

	if _hold_time >= 0.0:
		_hold_time += delta
		queue_redraw()
		if _hold_time >= _long_press_time:
			_open_editor_on_long_press()

	if _hold_time < 0.0 and not (_exec_thread and _exec_thread.is_started()):
		set_process(false)


func _draw() -> void:
	if _hold_time < 0.0 or _long_press_time <= 0.0:
		return

	var fill_start: float = _long_press_time * LONG_PRESS_FILL_DELAY
	var progress: float = (_hold_time - fill_start) / (_long_press_time - fill_start)
	if progress <= 0.0:
		return
	# Grows from the center until it covers the button
	var fill_size: Vector2 = size * minf(progress, 1.0)
	draw_style_box(_long_press_fill, Rect2((size - fill_size) / 2.0, fill_size))


func deserialize(dict: Dictionary) -> void:
	_config.apply_dict(dict)

	_button_label = dict["button_label"]
	_icon_path = dict["icon_path"]
	_show_button_label = dict["show_button_label"]

	if dict.has("bg_color"):
		set_bg_color(Color.hex(dict["bg_color"]))
	else:
		set_bg_color(DEFAULT_BG_COLOR)

	if dict.has("pressed_color"):
		set_pressed_color(Color.hex(dict["pressed_color"]))
	else:
		set_pressed_color(DEFAULT_PRESSED_COLOR)

	if dict.has("font_color"):
		set_font_color(Color.hex(dict["font_color"]))
	else:
		set_font_color(DEFAULT_FONT_COLOR)

	if dict.has("font_pressed_color"):
		set_font_pressed_color(Color.hex(dict["font_pressed_color"]))
	else:
		set_font_pressed_color(DEFAULT_FONT_COLOR)

	if dict.has("actions"):
		_actions = []
		var dict_actions: Array = dict["actions"]
		for action_dict in dict_actions:
			var action: PluginCoordinator.PluginAction = PluginCoordinator.PluginAction.new()
			action.deserialize(action_dict)
			_actions.append(action)

	button_changed.emit()


func serialize() -> Dictionary:
	var serialized_actions: Array[Dictionary] = []
	for action in _actions:
		serialized_actions.append(action.serialize())

	var config_dict: Dictionary = _config.get_as_dict()
	config_dict["actions"] = serialized_actions
	return config_dict


func apply_change() -> void:
	set_image()

	if _show_button_label:
		show_name_with_icon()
	else:
		show_only_icon()


func set_image() -> void:
	if _icon_path:
		var absolute_icon_path: String = _icon_path
		if not absolute_icon_path.begins_with("/"):
			absolute_icon_path = ArgumentParser.get_conf_dir().path_join(_icon_path)
		var image: Image = Image.load_from_file(absolute_icon_path)
		$Icon.texture = ImageTexture.create_from_image(image)

		text = ""
	else:
		$Icon.texture = null
		text = _button_label


func show_only_icon() -> void:
	_update_icon_padding()
	$AppName.visible = false
	$AppName.set_autowrap_mode(true)


func show_name_with_icon() -> void:
	$Icon.offset_top = 20
	$Icon.offset_bottom = -50
	$Icon.offset_left = 35
	$Icon.offset_right = -35
	$AppName.text = _button_label
	$AppName.visible = true


func _update_icon_padding() -> void:
	if _show_button_label:
		return
	var padding: float = minf(ICON_PADDING, minf(size.x, size.y) * ICON_PADDING_RATIO)
	$Icon.offset_left = padding
	$Icon.offset_top = padding
	$Icon.offset_right = -padding
	$Icon.offset_bottom = -padding


func set_bg_color(bg_color: Color) -> void:
	if bg_color.to_rgba32() == DEFAULT_BG_COLOR.to_rgba32():
		remove_theme_stylebox_override("normal")
		remove_theme_stylebox_override("hover")
		return

	var bg_stylebox: StyleBoxFlat = get_theme_stylebox("normal").duplicate()
	bg_stylebox.bg_color = bg_color
	add_theme_stylebox_override("normal", bg_stylebox)
	add_theme_stylebox_override("hover", bg_stylebox)


func set_pressed_color(pressed_color: Color) -> void:
	if pressed_color.to_rgba32() == DEFAULT_PRESSED_COLOR.to_rgba32():
		remove_theme_stylebox_override("pressed")
		remove_theme_stylebox_override("disabled")
		return

	var pressed_stylebox: StyleBoxFlat = get_theme_stylebox("pressed").duplicate()
	pressed_stylebox.bg_color = pressed_color
	add_theme_stylebox_override("pressed", pressed_stylebox)
	add_theme_stylebox_override("disabled", pressed_stylebox)


func set_font_color(font_color: Color) -> void:
	if font_color.to_rgba32() == DEFAULT_FONT_COLOR.to_rgba32():
		remove_theme_color_override("font_color")
		remove_theme_color_override("font_focus_color")
		remove_theme_color_override("font_hover_color")
		return

	add_theme_color_override("font_color", font_color)
	add_theme_color_override("font_focus_color", font_color)
	add_theme_color_override("font_hover_color", font_color)


func set_font_pressed_color(font_pressed_color: Color) -> void:
	if font_pressed_color.to_rgba32() == DEFAULT_FONT_COLOR.to_rgba32():
		remove_theme_color_override("font_pressed_color")
		remove_theme_color_override("font_disabled_color")
		return

	add_theme_color_override("font_disabled_color", font_pressed_color)
	add_theme_color_override("font_pressed_color", font_pressed_color)


func _on_popup_confirmed() -> bool:
	_actions = _actions_editor.deserialize()
	_config_editor.apply()
	deserialize(_config.get_as_dict())
	apply_change()
	super()
	return true


func _on_pressed() -> void:
	if _long_press_opened:
		_long_press_opened = false
		return

	# If not in edit mode, start thread to execute all actions
	# It is moved to a thread to not block the whole main thread while
	# blocking actions get executed
	if not force_edit_mode:
		if not _exec_thread:
			_exec_thread = Thread.new()
		if _exec_thread.is_alive():
			# Shouldn't happen as button should be disabled
			push_error("Already executing")
			return
		if _exec_thread.is_started():
			_exec_thread.wait_to_finish()

		_exec_thread.start(_execute)
		set_process(true)
		disabled = true

		return

	open_editor()
	_actions_editor.populate_actions(_actions)


# Function for _exec_thread
func _execute() -> void:
	for action in _actions:
		await action.execute()

	call_deferred("set_pressed", false)
	call_deferred("set_disabled", false)


func _on_button_down() -> void:
	%AppName.theme_type_variation = "MacroButtonLabelPressed"
	_long_press_opened = false
	_start_long_press()


func _on_button_up() -> void:
	%AppName.theme_type_variation = "MacroButtonLabel"
	_stop_long_press()


# The pressed button keeps getting pointer motion, also from outside it.
func _on_gui_input(event: InputEvent) -> void:
	if _hold_time < 0.0:
		return
	if event is InputEventMouseMotion or event is InputEventScreenDrag:
		if not Rect2(Vector2.ZERO, size).has_point(event.position):
			_stop_long_press()


func _start_long_press() -> void:
	if force_edit_mode or not macroboard:
		return
	_long_press_time = macroboard.get_long_press_time()
	if _long_press_time <= 0.0:
		return

	# Same shape as the button, so the fill keeps its rounded corners
	var normal_style: StyleBox = get_theme_stylebox("normal")
	if normal_style is StyleBoxFlat:
		_long_press_fill = normal_style.duplicate() as StyleBoxFlat
		_long_press_fill.set_border_width_all(0)
	else:
		_long_press_fill = StyleBoxFlat.new()
	_long_press_fill.bg_color = LONG_PRESS_FILL_COLOR

	_hold_time = 0.0
	set_process(true)


func _stop_long_press() -> void:
	if _hold_time < 0.0:
		return
	_hold_time = -1.0
	queue_redraw()


func _open_editor_on_long_press() -> void:
	_stop_long_press()
	_long_press_opened = true
	# Toggling disabled drops the ongoing press, so letting go doesn't run the actions.
	disabled = true
	disabled = false
	%AppName.theme_type_variation = "MacroButtonLabel"
	button_pressed = true
	open_editor()
	_actions_editor.populate_actions(_actions)


# Handles if drag was successful or not
func _notification(notif: int) -> void:
	if notif == NOTIFICATION_DRAG_END:
		disabled = false
		if dragging_macroboard:
			dragging_macroboard.associate_signals(self)
			get_tree().call_group("macroboards", "reset_dragging_state")
			get_tree().call_group("macroboards", "save_layout")
			dragging_macroboard = null


func _get_drag_data(_at_position: Vector2) -> Variant:
	if not force_edit_mode:
		return

	var duplicated_node: Button = self.duplicate(0)
	# Anchors the button to the center
	duplicated_node.anchors_preset = 8
	duplicated_node.anchor_left = 0.5
	duplicated_node.anchor_top = 0.5
	duplicated_node.anchor_right = 0.5
	duplicated_node.anchor_bottom = 0.5
	duplicated_node.offset_left = -size.x / 2
	duplicated_node.offset_top = -size.y / 2
	duplicated_node.offset_right = size.x / 2
	duplicated_node.offset_bottom = size.y / 2
	var preview: Control = Control.new()
	preview.add_child(duplicated_node)

	var data: Dictionary = {"ref": self, "type": "macroboard_button", "preview": preview}

	set_drag_preview(preview)
	disabled = true

	return data
