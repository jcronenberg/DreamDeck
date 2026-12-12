class_name OnscreenKeyboardWindow
extends Window
## The custom on-screen keyboard: an always-on-top native window that never takes
## focus, so typing goes to whatever had focus before. Managed by [OnscreenKeyboard].
##
## Modifiers latch for the next key on the first tap, lock on the second and
## release on the third.[br]
## Pointers (touches and the mouse) are tracked here instead of in the keys: the
## control a pointer first pressed owns it until its release, wherever Godot
## routes later events.

## Emitted for every key press and release, modifiers included.
signal key_event(event: InputEventKey)
## Emitted after the window was dragged, with its offset from the screen's origin.
signal moved(offset: Vector2i)

enum ModifierState { OFF, LATCHED, LOCKED }

const HEIGHT_RATIO: float = 0.4
const SEPARATION: int = 6
const HEADER_RATIO: float = 0.6
const CLOSE_ICON: Texture2D = preload("res://resources/icons/window_close.svg")
const MODIFIERS: Array[Key] = [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META]
const MOUSE_POINTER: int = -1

var _screen_rect: Rect2i
var _modifier_states: Dictionary[Key, ModifierState] = {}
var _modifier_keys: Dictionary[Key, OnscreenKeyboardKey] = {}
var _keys: Array[OnscreenKeyboardKey] = []
var _handle: OnscreenKeyboardDragHandle = OnscreenKeyboardDragHandle.new()
var _close_button: OnscreenKeyboardKey = OnscreenKeyboardKey.new()
# Touch index (or MOUSE_POINTER) to the control it pressed.
var _pointers: Dictionary[int, Control] = {}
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

	for modifier in MODIFIERS:
		_modifier_states[modifier] = ModifierState.OFF

	_build()


## Releases all held keys and modifiers, so nothing stays pressed after closing.
func release_all() -> void:
	for index in _pointers.keys():
		_pointer_up(index, Vector2.ZERO, true)
	for modifier in MODIFIERS:
		_set_modifier_state(modifier, ModifierState.OFF)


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
	for row_keys in _layout():
		var row: HBoxContainer = HBoxContainer.new()
		row.add_theme_constant_override("separation", SEPARATION)
		row.size_flags_vertical = Control.SIZE_EXPAND_FILL
		rows.add_child(row)
		for key in row_keys:
			row.add_child(key)
			_keys.append(key)
			if key.keycode in MODIFIERS:
				_modifier_keys[key.keycode] = key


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


# US QWERTY, 15 units wide.
func _layout() -> Array[Array]:
	var rows: Array[Array] = [[], [], [], [], []]

	for pair in ["`~", "1!", "2@", "3#", "4$", "5%", "6^", "7&", "8*", "9(", "0)", "-_", "=+"]:
		rows[0].append(_char_key(pair))
	rows[0].append(OnscreenKeyboardKey.new(KEY_BACKSPACE, "Backspace", 2.0))

	rows[1].append(OnscreenKeyboardKey.new(KEY_TAB, "Tab", 1.5))
	for pair in ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p", "[{", "]}"]:
		rows[1].append(_char_key(pair))
	rows[1].append(_char_key("\\|", 1.5))

	rows[2].append(OnscreenKeyboardKey.new(KEY_ESCAPE, "Esc", 1.75))
	for pair in ["a", "s", "d", "f", "g", "h", "j", "k", "l", ";:", "'\""]:
		rows[2].append(_char_key(pair))
	rows[2].append(OnscreenKeyboardKey.new(KEY_ENTER, "Enter", 2.25))

	rows[3].append(OnscreenKeyboardKey.new(KEY_SHIFT, "Shift", 3.0))
	for pair in ["z", "x", "c", "v", "b", "n", "m", ",<", ".>", "/?"]:
		rows[3].append(_char_key(pair))
	rows[3].append(_arrow_key(KEY_UP, OnscreenKeyboardKey.Arrow.UP))
	rows[3].append(OnscreenKeyboardKey.new(KEY_DELETE, "Del"))

	rows[4].append(OnscreenKeyboardKey.new(KEY_CTRL, "Ctrl", 1.25))
	rows[4].append(OnscreenKeyboardKey.new(KEY_META, "Super", 1.25))
	rows[4].append(OnscreenKeyboardKey.new(KEY_ALT, "Alt", 1.25))
	var space: OnscreenKeyboardKey = OnscreenKeyboardKey.new(KEY_SPACE, "", 8.25)
	space.text_char = " "
	space.shift_text_char = " "
	rows[4].append(space)
	rows[4].append(_arrow_key(KEY_LEFT, OnscreenKeyboardKey.Arrow.LEFT))
	rows[4].append(_arrow_key(KEY_DOWN, OnscreenKeyboardKey.Arrow.DOWN))
	rows[4].append(_arrow_key(KEY_RIGHT, OnscreenKeyboardKey.Arrow.RIGHT))

	return rows


# [param chars] is the unshifted character followed by the shifted one; letters
# give only the lowercase one.
func _char_key(chars: String, width: float = 1.0) -> OnscreenKeyboardKey:
	var unshifted: String = chars[0]
	var shifted: String = chars[1] if chars.length() > 1 else unshifted.to_upper()
	# Godot's keycodes for ASCII keys are their (uppercase) character codes.
	var key: OnscreenKeyboardKey = OnscreenKeyboardKey.new(
		unshifted.to_upper().unicode_at(0) as Key, unshifted, width
	)
	key.shift_label = shifted
	key.text_char = unshifted
	key.shift_text_char = shifted
	return key


func _arrow_key(keycode: Key, arrow: OnscreenKeyboardKey.Arrow) -> OnscreenKeyboardKey:
	var key: OnscreenKeyboardKey = OnscreenKeyboardKey.new(keycode)
	key.arrow = arrow
	return key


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
	if _pointers.has(index):
		# A second mouse press means its release got lost somewhere.
		if index == MOUSE_POINTER:
			_pointer_up(index, pointer_position, true)
		# The Touch plugin repeats presses while a finger rests, possibly over a neighbour.
		else:
			return

	var control: Control = _control_at(pointer_position)
	if not control:
		return

	_pointers[index] = control
	if control == _handle:
		_drag_anchor = pointer_position
	elif control == _close_button:
		_close_button.held = true
	elif not (control as OnscreenKeyboardKey).held:
		(control as OnscreenKeyboardKey).held = true
		_on_key_down(control)


## [param cancel] releases without acting on it, e.g. not closing the window.
func _pointer_up(index: int, pointer_position: Vector2, cancel: bool = false) -> void:
	if not _pointers.has(index):
		return

	var control: Control = _pointers[index]
	_pointers.erase(index)
	if control == _handle:
		moved.emit(position - _screen_rect.position)
	elif control == _close_button:
		_close_button.held = false
		if not cancel and _close_button.get_global_rect().has_point(pointer_position):
			close_requested.emit()
	elif control not in _pointers.values():
		(control as OnscreenKeyboardKey).held = false
		_on_key_up(control)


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
	if _pointers.get(index) == _handle:
		_drag_to(pointer_position)


func _control_at(pointer_position: Vector2) -> Control:
	for control: Control in [_handle, _close_button] + _keys:
		if control.get_global_rect().has_point(pointer_position):
			return control
	return null


func _on_key_down(key: OnscreenKeyboardKey) -> void:
	if key.keycode in MODIFIERS:
		_cycle_modifier(key.keycode)
		return

	key_event.emit(_make_event(key, true))


func _on_key_up(key: OnscreenKeyboardKey) -> void:
	# Modifiers change state on tap.
	if key.keycode in MODIFIERS:
		return

	key_event.emit(_make_event(key, false))
	for modifier in MODIFIERS:
		if _modifier_states[modifier] == ModifierState.LATCHED:
			_set_modifier_state(modifier, ModifierState.OFF)


func _cycle_modifier(modifier: Key) -> void:
	match _modifier_states[modifier]:
		ModifierState.OFF:
			_set_modifier_state(modifier, ModifierState.LATCHED)
		ModifierState.LATCHED:
			_set_modifier_state(modifier, ModifierState.LOCKED)
		ModifierState.LOCKED:
			_set_modifier_state(modifier, ModifierState.OFF)


func _set_modifier_state(modifier: Key, state: ModifierState) -> void:
	var was_on: bool = _modifier_states[modifier] != ModifierState.OFF
	_modifier_states[modifier] = state
	var is_on: bool = state != ModifierState.OFF

	if was_on != is_on:
		key_event.emit(_make_base_event(modifier, is_on))
		if modifier == KEY_SHIFT:
			for key in _keys:
				key.set_shifted(is_on)

	var modifier_key: OnscreenKeyboardKey = _modifier_keys.get(modifier)
	if modifier_key:
		modifier_key.active = is_on
		var label: String = modifier_key.label
		modifier_key.text = "[%s]" % label if state == ModifierState.LOCKED else label


func _is_on(modifier: Key) -> bool:
	return _modifier_states[modifier] != ModifierState.OFF


func _make_event(key: OnscreenKeyboardKey, pressed: bool) -> InputEventKey:
	var event: InputEventKey = _make_base_event(key.keycode, pressed)
	var character: String = key.shift_text_char if _is_on(KEY_SHIFT) else key.text_char
	# Like a physical keyboard, Ctrl/Alt/Super combinations don't type text.
	var combination: bool = _is_on(KEY_CTRL) or _is_on(KEY_ALT) or _is_on(KEY_META)
	if pressed and character != "" and not combination:
		event.unicode = character.unicode_at(0)
	return event


func _make_base_event(keycode: Key, pressed: bool) -> InputEventKey:
	var event: InputEventKey = InputEventKey.new()
	event.keycode = keycode
	event.physical_keycode = keycode
	event.key_label = keycode
	event.pressed = pressed
	event.shift_pressed = _is_on(KEY_SHIFT)
	event.ctrl_pressed = _is_on(KEY_CTRL)
	event.alt_pressed = _is_on(KEY_ALT)
	event.meta_pressed = _is_on(KEY_META)
	if keycode in MODIFIERS:
		event.location = KEY_LOCATION_LEFT
	return event


# The pointer's screen position is the window's position plus the window-local
# one, which stays valid while the window moves underneath the pointer.
func _drag_to(pointer_position: Vector2) -> void:
	var new_position: Vector2 = Vector2(position) + pointer_position - _drag_anchor
	_set_offset(Vector2i(new_position.round()) - _screen_rect.position)


func _set_offset(offset: Vector2i) -> void:
	offset = offset.clamp(Vector2i.ZERO, _screen_rect.size - size)
	position = _screen_rect.position + offset
