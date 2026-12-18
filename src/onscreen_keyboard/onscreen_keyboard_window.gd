class_name OnscreenKeyboardWindow
extends Window
## The custom on-screen keyboard: an always-on-top native window that never takes
## focus, so typing goes to whatever had focus before. Managed by [OnscreenKeyboard].
##
## Pointers (touches and the mouse) on the header are tracked here, the ones on
## keys by [OnscreenKeyboardKeys]: the control a pointer first pressed owns it
## until its release, wherever Godot routes later events.

## Emitted for every key press and release, modifiers included.
signal key_event(event: InputEventKey)
## Emitted after the window was dragged, with its offset from the screen's origin.
signal moved(offset: Vector2i)

const HEIGHT_RATIO: float = 0.4
const SEPARATION: int = OnscreenKeyboardKeys.SEPARATION
const HEADER_RATIO: float = 0.6
const CLOSE_ICON: Texture2D = preload("res://resources/icons/window_close.svg")
const MOUSE_POINTER: int = OnscreenKeyboardKeys.MOUSE_POINTER

var _screen_rect: Rect2i
var _keys: OnscreenKeyboardKeys = OnscreenKeyboardKeys.new()
var _handle: OnscreenKeyboardDragHandle = OnscreenKeyboardDragHandle.new()
var _close_button: OnscreenKeyboardKey = OnscreenKeyboardKey.new()
# Touch index (or MOUSE_POINTER) to the header control it pressed; key pointers
# are tracked by _keys.
var _header_pointers: Dictionary[int, Control] = {}
var _drag_anchor: Vector2 = Vector2.ZERO


## [param offset] is the position relative to [param screen]'s origin, null for
## the default (bottom of the screen).
func _init(screen: int, offset: Variant) -> void:
	# force_native can't be changed while visible, and a new Window starts visible.
	visible = false
	title = "DreamDeck - On-screen keyboard"
	borderless = true
	always_on_top = true
	unresizable = true
	unfocusable = true
	# Independent of the project's embed_subwindows setting, so it can float over
	# other applications.
	force_native = true

	_screen_rect = Rect2i(
		DisplayServer.screen_get_position(screen), DisplayServer.screen_get_size(screen)
	)
	size = Vector2i(_screen_rect.size.x, roundi(_screen_rect.size.y * HEIGHT_RATIO))
	if offset is Vector2i:
		_set_offset(offset)
	else:
		_set_offset(Vector2i(0, _screen_rect.size.y - size.y))

	_build()


## Releases all held keys and modifiers, so nothing stays pressed after closing.
func release_all() -> void:
	for index in _header_pointers.keys():
		_pointer_up(index, Vector2.ZERO, true)
	_keys.release_all()


func _build() -> void:
	var background: PanelContainer = PanelContainer.new()
	background.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(background)

	var margin: MarginContainer = MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, SEPARATION)
	background.add_child(margin)

	var rows: VBoxContainer = VBoxContainer.new()
	rows.add_theme_constant_override("separation", SEPARATION)
	margin.add_child(rows)

	rows.add_child(_build_header())
	_keys.key_event.connect(key_event.emit)
	_keys.size_flags_vertical = Control.SIZE_EXPAND_FILL
	# One per key row, so the header keeps its size relative to a row.
	_keys.size_flags_stretch_ratio = _keys.get_child_count()
	rows.add_child(_keys)


func _build_header() -> HBoxContainer:
	var header: HBoxContainer = HBoxContainer.new()
	header.add_theme_constant_override("separation", SEPARATION)
	header.size_flags_vertical = Control.SIZE_EXPAND_FILL
	header.size_flags_stretch_ratio = HEADER_RATIO

	header.add_child(_handle)

	_close_button.icon = CLOSE_ICON
	_close_button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_close_button.expand_icon = true
	_close_button.size_flags_horizontal = Control.SIZE_FILL
	_close_button.custom_minimum_size.x = 80
	header.add_child(_close_button)

	return header


func _ready() -> void:
	get_tree().root.window_input.connect(_on_main_window_input)


func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		if event.pressed:
			_pointer_down(event.index, event.position)
		else:
			_pointer_up(event.index, event.position)
	elif event is InputEventScreenDrag:
		_pointer_moved(event.index, event.position)
	elif event is InputEventMouse:
		# Mouse events emulated from touch would duplicate the touch events.
		if event.device == InputEvent.DEVICE_ID_EMULATION:
			pass
		elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				_pointer_down(MOUSE_POINTER, event.position)
			else:
				_pointer_up(MOUSE_POINTER, event.position)
		elif event is InputEventMouseMotion:
			_pointer_moved(MOUSE_POINTER, event.position)
	else:
		return
	set_input_as_handled()


func _pointer_down(index: int, pointer_position: Vector2) -> void:
	if _header_pointers.has(index):
		# A second mouse press means its release got lost somewhere.
		if index == MOUSE_POINTER:
			_pointer_up(index, pointer_position, true)
		# Touch plugin versions before 0.3.0 repeat presses while a finger rests.
		else:
			return

	if _keys.pointer_down(index, pointer_position):
		return

	var control: Control = _header_control_at(pointer_position)
	# One pointer drags at a time, a second would move the window by its own offsets.
	if not control or control in _header_pointers.values():
		return

	_header_pointers[index] = control
	if control == _handle:
		_drag_anchor = pointer_position
	else:
		_close_button.held = true


## [param cancel] releases without acting on it, e.g. not closing the window.
func _pointer_up(index: int, pointer_position: Vector2, cancel: bool = false) -> void:
	if not _header_pointers.has(index):
		_keys.pointer_up(index)
		return

	var control: Control = _header_pointers[index]
	_header_pointers.erase(index)
	if control == _handle:
		moved.emit(position - _screen_rect.position)
	else:
		_close_button.held = false
		if not cancel and _close_button.get_global_rect().has_point(pointer_position):
			close_requested.emit()


# Godot's X11 backend sends mouse releases to the focused window, which the
# keyboard never is, so they arrive at the main window while it has focus.
func _on_main_window_input(event: InputEvent) -> void:
	var mouse_button: InputEventMouseButton = event as InputEventMouseButton
	if (
		not mouse_button
		or mouse_button.pressed
		or mouse_button.button_index != MOUSE_BUTTON_LEFT
		or mouse_button.device == InputEvent.DEVICE_ID_EMULATION
	):
		return

	var main_window: Window = get_tree().root
	var offset: Vector2 = Vector2(main_window.position - position)
	_pointer_up(MOUSE_POINTER, mouse_button.position + offset)


func _pointer_moved(index: int, pointer_position: Vector2) -> void:
	if _header_pointers.get(index) == _handle:
		_drag_to(pointer_position)


func _header_control_at(pointer_position: Vector2) -> Control:
	for control: Control in [_handle, _close_button]:
		if control.get_global_rect().has_point(pointer_position):
			return control
	return null


# The pointer's screen position is the window's position plus the window-local
# one, which stays valid while the window moves underneath the pointer.
func _drag_to(pointer_position: Vector2) -> void:
	var new_position: Vector2 = Vector2(position) + pointer_position - _drag_anchor
	_set_offset(Vector2i(new_position.round()) - _screen_rect.position)


func _set_offset(offset: Vector2i) -> void:
	offset = offset.clamp(Vector2i.ZERO, _screen_rect.size - size)
	position = _screen_rect.position + offset
