class_name SpotifyDragScroll
extends Node
## Scrolls a ScrollContainer vertically by dragging its content. Godot only does that itself when
## it detects a touchscreen, which the touch plugin's emulated mouse events don't count as.

## Whether the current or last press moved further than [constant SpotifyTapButton.DRAG_THRESHOLD].
var dragged: bool = false

var _scroll: ScrollContainer
# Godot scrolls by itself, only the drag gets tracked
var _native: bool = DisplayServer.is_touchscreen_available()
var _held: bool = false
var _press_position: Vector2 = Vector2.ZERO
var _drag_start_y: float = 0.0
var _drag_start_scroll: int = 0


## Adds drag scrolling to [param scroll].
static func attach(scroll: ScrollContainer) -> SpotifyDragScroll:
	var drag_scroll: SpotifyDragScroll = SpotifyDragScroll.new()
	drag_scroll._scroll = scroll
	scroll.gui_input.connect(drag_scroll._on_gui_input)
	scroll.add_child(drag_scroll)
	return drag_scroll


# Children pass their events up. Event positions are used, the touch plugin can't move the cursor.
func _on_gui_input(event: InputEvent) -> void:
	var button: InputEventMouseButton = event as InputEventMouseButton
	if button and button.button_index == MOUSE_BUTTON_LEFT:
		_held = button.pressed
		if button.pressed:
			dragged = false
			_press_position = button.global_position
		return
	var motion: InputEventMouseMotion = event as InputEventMouseMotion
	if not motion or not _held or not motion.button_mask & MOUSE_BUTTON_MASK_LEFT:
		return
	if not dragged:
		if motion.global_position.distance_to(_press_position) <= SpotifyTapButton.DRAG_THRESHOLD:
			return
		dragged = true
		# Starts from here, so the content doesn't jump by the threshold
		_drag_start_y = motion.global_position.y
		_drag_start_scroll = _scroll.scroll_vertical
	if _native:
		return
	_scroll.scroll_vertical = _drag_start_scroll - roundi(motion.global_position.y - _drag_start_y)
	_scroll.accept_event()
