class_name SpotifyTapButton
extends Button
## A button for list rows and tiles that ignores presses which were really a scroll drag.
## Its background only shows on hover and press, see [constant SpotifyBrowserWindow.ROW_BUTTON].

## Emitted on a press that didn't move further than [constant DRAG_THRESHOLD].
signal tapped

const DRAG_THRESHOLD: float = 16.0

## The press of the last tap, for its modifier keys. Touch sends it as an emulated mouse press
## ([constant InputEvent.DEVICE_ID_EMULATION]).
var press_event: InputEventMouseButton = InputEventMouseButton.new()

var _down_position: Vector2 = Vector2.ZERO
var _dragged: bool = false


func _ready() -> void:
	theme_type_variation = SpotifyBrowserWindow.ROW_BUTTON
	focus_mode = Control.FOCUS_NONE
	# Lets a drag starting on the button still scroll the surrounding ScrollContainer
	mouse_filter = Control.MOUSE_FILTER_PASS
	gui_input.connect(_on_gui_input)
	pressed.connect(_on_pressed)


# Event positions, the touch plugin can't move the mouse cursor
func _on_gui_input(event: InputEvent) -> void:
	var button: InputEventMouseButton = event as InputEventMouseButton
	if button and button.button_index == MOUSE_BUTTON_LEFT and button.pressed:
		press_event = button
		_down_position = button.global_position
		_dragged = false
	var motion: InputEventMouseMotion = event as InputEventMouseMotion
	if (
		motion
		and motion.button_mask & MOUSE_BUTTON_MASK_LEFT
		and motion.global_position.distance_to(_down_position) > DRAG_THRESHOLD
	):
		_dragged = true


func _on_pressed() -> void:
	if not _dragged:
		tapped.emit()


## Makes [param control] and its children let input through to this button.
static func pass_input_through(control: Control) -> void:
	control.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for child in control.get_children():
		if child is Control:
			pass_input_through(child)


## A label that trims long text with "…". [method keep_full_width] makes it keep its full text
## instead.
static func create_label(label_text: String, font_size: int, alpha: float) -> Label:
	var label: Label = Label.new()
	label.text = label_text
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.add_theme_font_size_override("font_size", font_size)
	label.modulate.a = alpha
	return label


## Makes [param label] (see [method create_label]) always show its whole text. A trimming label's
## minimum width collapses, so next to an expanding control it would get squeezed away.
static func keep_full_width(label: Label) -> void:
	label.clip_text = false
	label.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
