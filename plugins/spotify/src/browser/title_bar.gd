class_name SpotifyTitleBar
extends HBoxContainer
## The browser's title bar, in place of Godot's: that one handles every click itself, so it can't
## have a maximize button. Dragging it moves the window, a double tap maximizes it.

signal maximize_pressed
signal close_pressed
## A drag started on it, [param pointer] is in DreamDeck's window.
signal drag_started(pointer: Vector2)
signal dragged(pointer: Vector2)

const LOGO_SIZE: int = 26
const LOGO_TITLE_GAP: int = 10
# Same size as the theme's close icon
const BUTTON_SIZE: float = 48.0

## Shows the restore symbol instead of maximize.
var maximized: bool = false:
	set(value):
		maximized = value
		_maximize_button.maximized = value

var _maximize_button: MaximizeButton = MaximizeButton.new()
var _dragging: bool = false


func _init(
	window_title: String,
	logo: Texture2D,
	height: float,
	font: Font,
	font_size: int,
	font_color: Color,
	close_icon: Texture2D,
	close_pressed_icon: Texture2D
) -> void:
	custom_minimum_size.y = height
	mouse_filter = Control.MOUSE_FILTER_STOP
	add_theme_constant_override("separation", 0)

	# The same inset from the top and the left
	var inset: Control = Control.new()
	inset.custom_minimum_size.x = (height - LOGO_SIZE) / 2.0
	inset.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(inset)
	var logo_image: Image = logo.get_image()
	# The logo has no mipmaps, it would look jagged scaled down while drawing
	logo_image.resize(LOGO_SIZE, LOGO_SIZE, Image.INTERPOLATE_LANCZOS)
	var logo_rect: TextureRect = TextureRect.new()
	logo_rect.texture = ImageTexture.create_from_image(logo_image)
	logo_rect.self_modulate = SpotifyTheme.ACCENT_COLOR
	logo_rect.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	logo_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(logo_rect)
	var title_label: Label = Label.new()
	title_label.text = window_title
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title_label.clip_text = true
	title_label.add_theme_font_override("font", font)
	title_label.add_theme_font_size_override("font_size", font_size)
	title_label.add_theme_color_override("font_color", font_color)
	var gap: Control = Control.new()
	gap.custom_minimum_size.x = LOGO_TITLE_GAP
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(gap)
	add_child(title_label)

	_maximize_button.custom_minimum_size = Vector2(BUTTON_SIZE, BUTTON_SIZE)
	_maximize_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_maximize_button.focus_mode = Control.FOCUS_NONE
	_maximize_button.pressed.connect(maximize_pressed.emit)
	add_child(_maximize_button)
	var close_button: TextureButton = TextureButton.new()
	close_button.texture_normal = close_icon
	close_button.texture_pressed = close_pressed_icon
	close_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	close_button.focus_mode = Control.FOCUS_NONE
	close_button.pressed.connect(close_pressed.emit)
	add_child(close_button)


func _gui_input(event: InputEvent) -> void:
	var button: InputEventMouseButton = event as InputEventMouseButton
	if button and button.button_index == MOUSE_BUTTON_LEFT:
		_dragging = button.pressed and not button.double_click
		if button.double_click:
			maximize_pressed.emit()
		elif _dragging:
			drag_started.emit(_get_pointer(button))
		accept_event()
	elif event is InputEventMouseMotion and _dragging:
		# The release may have happened outside of the window
		if not event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			_dragging = false
			return
		dragged.emit(_get_pointer(event))
		accept_event()


# In DreamDeck's window, the title bar's own coordinates move along with the window. From the
# event, the OS cursor may not follow touches.
func _get_pointer(event: InputEventMouse) -> Vector2:
	return Vector2(get_window().position) + event.global_position


class MaximizeButton:
	extends BaseButton
	## A gray circle like the theme's red close icon, with a square, or two for restoring.

	const RADIUS: float = 16.0
	const SQUARE_SIZE: float = 10.0
	const STROKE_WIDTH: float = 2.0
	const COLOR: Color = Color(1, 1, 1, 0.15)
	const HOVER_COLOR: Color = Color(1, 1, 1, 0.25)
	const PRESSED_COLOR: Color = Color(1, 1, 1, 0.1)

	var maximized: bool = false:
		set(value):
			maximized = value
			queue_redraw()

	func _draw() -> void:
		var center: Vector2 = size / 2.0
		var color: Color = COLOR
		match get_draw_mode():
			DRAW_HOVER:
				color = HOVER_COLOR
			DRAW_PRESSED, DRAW_HOVER_PRESSED:
				color = PRESSED_COLOR
		draw_circle(center, RADIUS, color)
		var square_size: Vector2 = Vector2.ONE * SQUARE_SIZE
		var square: Rect2 = Rect2(center - square_size / 2.0, square_size)
		if maximized:
			# The front square of two, with the back one's top and right edges peeking out
			square.position += Vector2(-1.5, 1.5)
			var back: Rect2 = Rect2(square.position + Vector2(3.0, -3.0), square_size)
			var outline: PackedVector2Array = [
				Vector2(back.position.x, square.position.y),
				back.position,
				Vector2(back.end.x, back.position.y),
				back.end,
				Vector2(square.end.x, back.end.y),
			]
			draw_polyline(outline, Color.WHITE, STROKE_WIDTH)
		draw_rect(square, Color.WHITE, false, STROKE_WIDTH)
