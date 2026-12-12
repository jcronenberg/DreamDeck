class_name OnscreenKeyboardDragHandle
extends Control
## Drag area of the [OnscreenKeyboardWindow]. Only draws the grip, input is
## handled by the window.


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL


func _draw() -> void:
	var color: Color = get_theme_color("font_color", "Button")
	var line_width: float = minf(size.x * 0.1, 80.0)
	var gap: float = size.y * 0.15
	for i in [-1, 0, 1]:
		var y: float = size.y / 2 + i * gap
		draw_line(
			Vector2(size.x / 2 - line_width / 2, y),
			Vector2(size.x / 2 + line_width / 2, y),
			color,
			2.0,
			true
		)
