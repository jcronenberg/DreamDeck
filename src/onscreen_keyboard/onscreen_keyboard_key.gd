class_name OnscreenKeyboardKey
extends Button
## A key of the on-screen keyboard. Only displays the key, input is handled by
## [OnscreenKeyboardKeys].

enum Arrow { NONE, LEFT, UP, RIGHT, DOWN }

var keycode: Key = KEY_NONE
var label: String = ""
var shift_label: String = ""
## The character typed, empty for keys that don't type any.
var text_char: String = ""
var shift_text_char: String = ""
## The key sent while Fn is on, KEY_NONE if the key does nothing then.
var fn_keycode: Key = KEY_NONE
var fn_label: String = ""
var width: float = 1.0
var arrow: Arrow = Arrow.NONE
## Whether a pointer currently holds the key down.
var held: bool = false:
	set(value):
		held = value
		_update_pressed()
## Shows the key as pressed while not held (e.g. a latched modifier).
var active: bool = false:
	set(value):
		active = value
		_update_pressed()

var _fn_shown: bool = false


func _init(init_keycode: Key = KEY_NONE, init_label: String = "", init_width: float = 1.0) -> void:
	keycode = init_keycode
	label = init_label
	shift_label = init_label
	width = init_width
	text = init_label

	toggle_mode = true
	focus_mode = Control.FOCUS_NONE
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip_text = true
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	size_flags_stretch_ratio = width


## Shows the label for the active Shift and Fn state.
func show_layer(shifted: bool, fn: bool) -> void:
	_fn_shown = fn
	if fn:
		text = fn_label
	else:
		text = shift_label if shifted else label
	queue_redraw()


func _draw() -> void:
	if arrow == Arrow.NONE or _fn_shown:
		return

	# The theme's font has no arrow glyphs.
	var center: Vector2 = size / 2
	var half: float = minf(size.x, size.y) * 0.18
	var points: PackedVector2Array
	match arrow:
		Arrow.LEFT:
			points = [Vector2(-half, 0), Vector2(half, -half), Vector2(half, half)]
		Arrow.RIGHT:
			points = [Vector2(half, 0), Vector2(-half, -half), Vector2(-half, half)]
		Arrow.UP:
			points = [Vector2(0, -half), Vector2(half, half), Vector2(-half, half)]
		Arrow.DOWN:
			points = [Vector2(0, half), Vector2(-half, -half), Vector2(half, -half)]

	for i in points.size():
		points[i] += center
	draw_colored_polygon(points, get_theme_color("font_color"))


func _update_pressed() -> void:
	set_pressed_no_signal(held or active)
