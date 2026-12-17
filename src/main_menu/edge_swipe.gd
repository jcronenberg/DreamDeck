class_name EdgeSwipe
extends Control
## Invisible strip along the menu's screen edge: swiping inward from it opens the menu, so the menu
## stays reachable on touch-only devices without a button taking up space.

## Strip width and the inward swipe distance that opens the menu, as fractions of the window width.
const STRIP_RATIO: float = 1.0 / 30.0
const OPEN_DISTANCE_RATIO: float = 1.0 / 8.0
## Presses shorter and stiller than this are passed on as taps to what lies underneath.
const TAP_TIME_MSEC: int = 400
const TAP_SLOP: float = 20.0

const NO_POINTER: int = -2
const MOUSE_POINTER: int = -1

# First-launch hint: a hand swiping in from the edge once every period, until the menu opens.
const HINT_PERIOD: float = 2.5
const HINT_SWIPE_TIME: float = 1.0
const HINT_HAND: Texture2D = preload("res://resources/icons/swipe_hand.svg")
const HINT_HAND_HEIGHT: float = 64.0
## Where the fingertip is in the hand texture, in its pixels.
const HINT_FINGERTIP: Vector2 = Vector2(38, 12)
const HINT_EDGE_INSET: float = 12.0

# 1.0 when the menu sits on the left edge, -1.0 when on the right.
var _dir: float = 1.0
var _pointer: int = NO_POINTER
var _start: Vector2
var _start_time: int
var _opened: bool = false
# While a passed-on tap is in flight the strip lets presses through, until this pointer's release.
var _passing_pointer: int = NO_POINTER
# Seconds into the hint's current period, negative while it's off.
var _hint_time: float = -1.0


func _ready() -> void:
	mouse_filter = MOUSE_FILTER_STOP
	ConfigLoader.config.config_changed.connect(_apply_config)
	get_viewport().size_changed.connect(_apply_config)
	_apply_config()

	set_process(false)
	if ConfigLoader.first_launch:
		_hint_time = 0.0
		set_process(true)
		GlobalSignals.menu_opened.connect(_hide_hint, CONNECT_ONE_SHOT)


func _apply_config() -> void:
	var left: bool = ConfigLoader.get_config()["menu_side"] != Menu.Side.RIGHT
	_dir = 1.0 if left else -1.0
	var strip_width: float = get_viewport_rect().size.x * STRIP_RATIO
	set_anchors_and_offsets_preset(PRESET_LEFT_WIDE if left else PRESET_RIGHT_WIDE)
	if left:
		offset_right = strip_width
	else:
		offset_left = -strip_width


func _process(delta: float) -> void:
	_hint_time = fmod(_hint_time + delta, HINT_PERIOD)
	queue_redraw()


func _draw() -> void:
	if _hint_time < 0.0 or _hint_time > HINT_SWIPE_TIME:
		return
	var t: float = _hint_time / HINT_SWIPE_TIME
	var distance: float = get_viewport_rect().size.x * OPEN_DISTANCE_RATIO
	var start_x: float = HINT_EDGE_INSET if _dir > 0 else size.x - HINT_EDGE_INSET
	var start: Vector2 = Vector2(start_x, size.y / 2.0)
	var tip: Vector2 = start + Vector2(_dir * distance * ease(t, 0.4), 0.0)
	var alpha: float = sin(PI * t)
	draw_line(start, tip, Color(1, 1, 1, 0.4 * alpha), 3.0, true)
	var hand_scale: float = HINT_HAND_HEIGHT / HINT_HAND.get_height()
	var hand_pos: Vector2 = tip - HINT_FINGERTIP * hand_scale
	var hand_rect: Rect2 = Rect2(hand_pos, HINT_HAND.get_size() * hand_scale)
	draw_texture_rect(HINT_HAND, hand_rect, false, Color(1, 1, 1, alpha))


func _hide_hint() -> void:
	_hint_time = -1.0
	set_process(false)
	queue_redraw()


func _has_point(point: Vector2) -> bool:
	if _passing_pointer != NO_POINTER or not Rect2(Vector2.ZERO, size).has_point(point):
		return false
	return not _is_over_editing_board(get_global_transform() * point)


# Button editing needs drags anywhere on the board, and its Done bar leads out, so the strip can step
# aside there without locking anyone out of the menu.
func _is_over_editing_board(global_point: Vector2) -> bool:
	for board: Node in get_tree().get_nodes_in_group("macroboards"):
		if (
			board is Control
			and board.get("force_edit_mode")
			and board.get_viewport() == get_viewport()
			and board.is_visible_in_tree()
			and board.get_global_rect().has_point(global_point)
		):
			return true
	return false


func _input(event: InputEvent) -> void:
	if _passing_pointer == NO_POINTER:
		return
	var released: int = NO_POINTER
	if event is InputEventScreenTouch and not event.pressed:
		released = event.index
	elif (
		event is InputEventMouseButton
		and not event.pressed
		and event.device != InputEvent.DEVICE_ID_EMULATION
	):
		released = MOUSE_POINTER
	if released == _passing_pointer:
		# Deferred, so the strip stays out of the way until the replayed tap is fully handled.
		_end_pass_through.call_deferred()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		_on_pointer_button(event.index, event.pressed, event.canceled, event.position)
	elif event is InputEventScreenDrag:
		_on_pointer_moved(event.index, event.position)
	# Mouse events emulated from touch would duplicate the touch events.
	elif event is InputEventMouse and event.device != InputEvent.DEVICE_ID_EMULATION:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			_on_pointer_button(MOUSE_POINTER, event.pressed, event.canceled, event.position)
		elif event is InputEventMouseMotion:
			_on_pointer_moved(MOUSE_POINTER, event.position)
	accept_event()


func _on_pointer_button(pointer: int, pressed: bool, canceled: bool, pos: Vector2) -> void:
	if pressed:
		if _pointer != NO_POINTER:
			return
		_pointer = pointer
		_start = pos
		_start_time = Time.get_ticks_msec()
		_opened = false
	elif pointer == _pointer:
		_pointer = NO_POINTER
		var is_tap: bool = (
			Time.get_ticks_msec() - _start_time <= TAP_TIME_MSEC
			and pos.distance_to(_start) <= TAP_SLOP
		)
		if not _opened and not canceled and is_tap:
			_pass_tap(pointer, get_global_transform_with_canvas() * _start)


func _on_pointer_moved(pointer: int, pos: Vector2) -> void:
	if pointer != _pointer or _opened:
		return
	var delta: Vector2 = pos - _start
	var inward: float = delta.x * _dir
	var open_distance: float = get_viewport_rect().size.x * OPEN_DISTANCE_RATIO
	if inward >= open_distance and inward > absf(delta.y):
		_opened = true
		GlobalSignals.menu_open_requested.emit()


# Replays a tap at [param pos] (viewport coordinates) with the strip out of the way.
func _pass_tap(pointer: int, pos: Vector2) -> void:
	_passing_pointer = pointer
	Input.parse_input_event(_create_tap_event(pointer, pos, true))
	Input.parse_input_event(_create_tap_event(pointer, pos, false))


func _create_tap_event(pointer: int, pos: Vector2, pressed: bool) -> InputEvent:
	if pointer == MOUSE_POINTER:
		var mouse_event: InputEventMouseButton = InputEventMouseButton.new()
		mouse_event.button_index = MOUSE_BUTTON_LEFT
		mouse_event.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
		mouse_event.pressed = pressed
		mouse_event.position = pos
		mouse_event.global_position = pos
		return mouse_event

	var touch_event: InputEventScreenTouch = InputEventScreenTouch.new()
	touch_event.index = pointer
	touch_event.pressed = pressed
	touch_event.position = pos
	return touch_event


func _end_pass_through() -> void:
	_passing_pointer = NO_POINTER
