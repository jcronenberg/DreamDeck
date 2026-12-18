class_name OnscreenKeyboardKeys
extends VBoxContainer
## The keys of the on-screen keyboard, used by the [OnscreenKeyboardWindow] and
## keyboard panels. Input is fed in by the owner via [method pointer_down] and
## [method pointer_up].
##
## Modifiers latch for the next key on the first tap, lock on the second and
## release on the third. Held down while other keys are pressed, a modifier turns
## off once let go. Fn is one too, but isn't sent: it switches some keys to
## F1-F12, navigation, system and media keys. Esc, Tab, Enter, Backspace and
## Space keep working, the other keys go blank.[br]
## Pointers (touches and the mouse) are tracked here instead of in the keys: the
## key a pointer first pressed owns it until its release, wherever Godot routes
## later events.

## Emitted for every key press and release, modifiers included.
signal key_event(event: InputEventKey)

enum ModifierState { OFF, LATCHED, LOCKED }

const SEPARATION: int = 6
# Godot has no keycode for Fn, and it's never sent.
const KEY_FN: Key = KEY_UNKNOWN
const MODIFIERS: Array[Key] = [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META, KEY_FN]
const MOUSE_POINTER: int = -1

var _modifier_states: Dictionary[Key, ModifierState] = {}
var _modifier_keys: Dictionary[Key, OnscreenKeyboardKey] = {}
var _keys: Array[OnscreenKeyboardKey] = []
# Touch index (or MOUSE_POINTER) to the key it pressed.
var _pointers: Dictionary[int, OnscreenKeyboardKey] = {}
# Held keys to the keycode their press sent, so the release matches even if Fn
# changed meanwhile.
var _sent_keycodes: Dictionary[OnscreenKeyboardKey, Key] = {}
# Held modifiers another key was pressed with, which turn off when let go.
var _used_modifiers: Array[Key] = []
# Held keys to the modifiers that were latched when they were pressed, which their
# release turns off.
var _latched_at_press: Dictionary[OnscreenKeyboardKey, Array] = {}


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", SEPARATION)

	for modifier in MODIFIERS:
		_modifier_states[modifier] = ModifierState.OFF

	for row_keys in _layout():
		var row: HBoxContainer = HBoxContainer.new()
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_theme_constant_override("separation", SEPARATION)
		row.size_flags_vertical = Control.SIZE_EXPAND_FILL
		add_child(row)
		for key in row_keys:
			row.add_child(key)
			_keys.append(key)
			if key.keycode in MODIFIERS:
				_modifier_keys[key.keycode] = key


## Presses the key at [param pointer_position] (canvas coordinates) for the
## pointer [param index]. Returns false if there's no key there.
func pointer_down(index: int, pointer_position: Vector2) -> bool:
	if _pointers.has(index):
		# A second mouse press means its release got lost somewhere.
		if index == MOUSE_POINTER:
			pointer_up(index)
		# Touch plugin versions before 0.3.0 repeat presses while a finger rests, possibly
		# over a neighbour.
		else:
			return true

	var key: OnscreenKeyboardKey = _key_at(pointer_position)
	if not key:
		return false

	_pointers[index] = key
	if not key.held:
		key.held = true
		_on_key_down(key)
	return true


## Releases the key held by the pointer [param index], if any.
func pointer_up(index: int) -> void:
	if not _pointers.has(index):
		return

	var key: OnscreenKeyboardKey = _pointers[index]
	_pointers.erase(index)
	if key not in _pointers.values():
		key.held = false
		_on_key_up(key)


## Releases all held keys and modifiers, so nothing stays pressed.
func release_all() -> void:
	for index in _pointers.keys():
		pointer_up(index)
	for modifier in MODIFIERS:
		_set_modifier_state(modifier, ModifierState.OFF)
	_used_modifiers.clear()


# US QWERTY, 15 units wide.
func _layout() -> Array[Array]:
	var rows: Array[Array] = [[], [], [], [], []]

	rows[0].append(_char_key("`~"))
	var pairs: Array[String] = [
		"1!", "2@", "3#", "4$", "5%", "6^", "7&", "8*", "9(", "0)", "-_", "=+"
	]
	for i in pairs.size():
		var key: OnscreenKeyboardKey = _char_key(pairs[i])
		_set_fn(key, (KEY_F1 + i) as Key, "F%d" % (i + 1))
		rows[0].append(key)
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
	rows[3].append(_arrow_key(KEY_UP, OnscreenKeyboardKey.Arrow.UP, KEY_PAGEUP, "PgUp"))
	var delete: OnscreenKeyboardKey = OnscreenKeyboardKey.new(KEY_DELETE, "Del")
	_set_fn(delete, KEY_INSERT, "Ins")
	rows[3].append(delete)

	rows[4].append(OnscreenKeyboardKey.new(KEY_CTRL, "Ctrl", 1.25))
	rows[4].append(OnscreenKeyboardKey.new(KEY_META, "Super", 1.25))
	rows[4].append(OnscreenKeyboardKey.new(KEY_ALT, "Alt", 1.25))
	var space: OnscreenKeyboardKey = OnscreenKeyboardKey.new(KEY_SPACE, "", 7.25)
	space.text_char = " "
	space.shift_text_char = " "
	rows[4].append(space)
	rows[4].append(OnscreenKeyboardKey.new(KEY_FN, "Fn"))
	rows[4].append(_arrow_key(KEY_LEFT, OnscreenKeyboardKey.Arrow.LEFT, KEY_HOME, "Home"))
	rows[4].append(_arrow_key(KEY_DOWN, OnscreenKeyboardKey.Arrow.DOWN, KEY_PAGEDOWN, "PgDn"))
	rows[4].append(_arrow_key(KEY_RIGHT, OnscreenKeyboardKey.Arrow.RIGHT, KEY_END, "End"))

	# Print Screen, Scroll Lock and Pause sit top right as on a full-size keyboard,
	# media keys on the bottom row.
	var fn_keys: Dictionary[String, Array] = {
		"[": [KEY_PRINT, "PrtSc"],
		"]": [KEY_SCROLLLOCK, "ScrLk"],
		"\\": [KEY_PAUSE, "Pause"],
		"v": [KEY_MEDIAPREVIOUS, "Prev"],
		"b": [KEY_MEDIAPLAY, "Play"],
		"n": [KEY_MEDIANEXT, "Next"],
		"m": [KEY_MEDIASTOP, "Stop"],
		",": [KEY_VOLUMEMUTE, "Mute"],
		".": [KEY_VOLUMEDOWN, "Vol-"],
		"/": [KEY_VOLUMEUP, "Vol+"],
	}
	for row in rows:
		for key: OnscreenKeyboardKey in row:
			if fn_keys.has(key.text_char):
				var fn_key: Array = fn_keys[key.text_char]
				_set_fn(key, fn_key[0], fn_key[1])
			elif key.keycode in [KEY_ESCAPE, KEY_TAB, KEY_ENTER, KEY_BACKSPACE, KEY_SPACE]:
				_set_fn(key, key.keycode, key.label)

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


func _arrow_key(
	keycode: Key, arrow: OnscreenKeyboardKey.Arrow, fn_keycode: Key, fn_label: String
) -> OnscreenKeyboardKey:
	var key: OnscreenKeyboardKey = OnscreenKeyboardKey.new(keycode)
	key.arrow = arrow
	_set_fn(key, fn_keycode, fn_label)
	return key


func _set_fn(key: OnscreenKeyboardKey, fn_keycode: Key, fn_label: String) -> void:
	key.fn_keycode = fn_keycode
	key.fn_label = fn_label


func _key_at(pointer_position: Vector2) -> OnscreenKeyboardKey:
	for key in _keys:
		if key.get_global_rect().has_point(pointer_position):
			return key
	return null


func _on_key_down(key: OnscreenKeyboardKey) -> void:
	if key.keycode in MODIFIERS:
		_cycle_modifier(key.keycode)
		return

	var keycode: Key = key.fn_keycode if _is_on(KEY_FN) else key.keycode
	if keycode == KEY_NONE:
		return

	_sent_keycodes[key] = keycode
	var latched: Array[Key] = []
	for modifier in MODIFIERS:
		if _modifier_keys[modifier].held and modifier not in _used_modifiers:
			_used_modifiers.append(modifier)
		if _modifier_states[modifier] == ModifierState.LATCHED:
			latched.append(modifier)
	_latched_at_press[key] = latched

	var event: InputEventKey = _make_event(keycode, true)
	var character: String = key.shift_text_char if _is_on(KEY_SHIFT) else key.text_char
	# Like a physical keyboard, Ctrl/Alt/Super combinations don't type text.
	var combination: bool = _is_on(KEY_CTRL) or _is_on(KEY_ALT) or _is_on(KEY_META)
	# Only a key's own function types text, so Space still does on the Fn layer.
	if keycode == key.keycode and character != "" and not combination:
		event.unicode = character.unicode_at(0)
	key_event.emit(event)


func _on_key_up(key: OnscreenKeyboardKey) -> void:
	if key.keycode in MODIFIERS:
		if key.keycode in _used_modifiers:
			_used_modifiers.erase(key.keycode)
			_set_modifier_state(key.keycode, ModifierState.OFF)
		return

	# Blank keys do nothing.
	if not _sent_keycodes.has(key):
		return

	key_event.emit(_make_event(_sent_keycodes[key], false))
	_sent_keycodes.erase(key)
	for modifier: Key in _latched_at_press[key]:
		var latched: bool = _modifier_states[modifier] == ModifierState.LATCHED
		if latched and not _modifier_keys[modifier].held:
			_set_modifier_state(modifier, ModifierState.OFF)
	_latched_at_press.erase(key)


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
		if modifier != KEY_FN:
			key_event.emit(_make_event(modifier, is_on))
		if modifier in [KEY_SHIFT, KEY_FN]:
			# Modifier keys keep their label, it shows whether they're locked.
			for key in _keys:
				if key.keycode not in MODIFIERS:
					key.show_layer(_is_on(KEY_SHIFT), _is_on(KEY_FN))

	var modifier_key: OnscreenKeyboardKey = _modifier_keys.get(modifier)
	if modifier_key:
		modifier_key.active = is_on
		var label: String = modifier_key.label
		modifier_key.text = "[%s]" % label if state == ModifierState.LOCKED else label


func _is_on(modifier: Key) -> bool:
	return _modifier_states[modifier] != ModifierState.OFF


func _make_event(keycode: Key, pressed: bool) -> InputEventKey:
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
