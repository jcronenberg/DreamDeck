class_name EditOverlay
extends Control
## Edit mode overlay with settings, add and delete buttons, centered and as big as fits.
##
## With blur enabled it covers whatever is below it and blocks input to it. Without blur only
## the buttons take input.

signal settings_pressed
signal add_pressed
signal delete_pressed

const BLUR_SHADER: Shader = preload("res://src/layout/edit_overlay_blur.gdshader")
const SETTINGS_ICON: Texture2D = preload("res://resources/icons/wrench.svg")
const ADD_ICON: Texture2D = preload("res://resources/icons/add_circle.svg")
const DELETE_ICON: Texture2D = preload("res://resources/icons/trash_large.svg")

## Gap between buttons, relative to the button size.
const GAP_RATIO: float = 0.25
## Smallest button size that is still easy to hit on a touchscreen.
const MIN_BUTTON_SIZE: float = 48.0
## Upper limit for the button size, so they don't get gigantic on big panels.
const MAX_BUTTON_SIZE: float = 128.0
const DEFAULT_MARGIN: float = 12.0

## Space kept free around the buttons.
var margin: float = DEFAULT_MARGIN:
	set = set_margin
## Drawn behind the buttons when blur is disabled.
var background_color: Color = Color.TRANSPARENT:
	set = set_background_color

var _back_buffer: BackBufferCopy = BackBufferCopy.new()
var _blur: ColorRect = ColorRect.new()
var _buttons: BoxContainer = BoxContainer.new()
var _settings_button: TextureButton
var _add_button: TextureButton
var _delete_button: TextureButton


func _init() -> void:
	set_anchors_preset(PRESET_FULL_RECT)

	# Without it the screen texture would only hold what was drawn before the first overlay.
	# Viewport mode, since the Compatibility renderer copies a vertically flipped area in rect mode.
	_back_buffer.copy_mode = BackBufferCopy.COPY_MODE_VIEWPORT
	add_child(_back_buffer)

	var blur_material: ShaderMaterial = ShaderMaterial.new()
	blur_material.shader = BLUR_SHADER
	_blur.material = blur_material
	_blur.mouse_filter = MOUSE_FILTER_IGNORE
	_blur.set_anchors_preset(PRESET_FULL_RECT)
	add_child(_blur)

	_buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	_buttons.mouse_filter = MOUSE_FILTER_IGNORE
	_buttons.set_anchors_preset(PRESET_FULL_RECT)
	add_child(_buttons)

	_settings_button = _create_button(SETTINGS_ICON, "Settings", settings_pressed)
	_add_button = _create_button(ADD_ICON, "Add panel", add_pressed)
	_delete_button = _create_button(DELETE_ICON, "Delete", delete_pressed)

	resized.connect(_update_layout)
	set_blur_enabled(true)


func _draw() -> void:
	if background_color.a > 0.0:
		draw_rect(Rect2(Vector2.ZERO, size), background_color)


## Shows or hides the individual buttons.
func set_buttons_visible(settings: bool, add: bool, delete: bool) -> void:
	_settings_button.visible = settings
	_add_button.visible = add
	_delete_button.visible = delete
	_update_layout()


## Size needed to fit the shown buttons side by side at [constant MIN_BUTTON_SIZE].
func get_buttons_minimum_size() -> Vector2:
	var count: int = _get_shown_buttons().size()
	if count == 0:
		return Vector2.ZERO

	var length: float = MIN_BUTTON_SIZE * (count + (count - 1) * GAP_RATIO)
	return Vector2(length, MIN_BUTTON_SIZE) + Vector2(2.0 * margin, 2.0 * margin)


func set_blur_enabled(enabled: bool) -> void:
	_back_buffer.visible = enabled
	_blur.visible = enabled
	mouse_filter = MOUSE_FILTER_STOP if enabled else MOUSE_FILTER_IGNORE


func set_margin(value: float) -> void:
	margin = value
	_update_layout()


func set_background_color(value: Color) -> void:
	background_color = value
	queue_redraw()


func _create_button(texture: Texture2D, tooltip: String, pressed_signal: Signal) -> TextureButton:
	var button: TextureButton = TextureButton.new()
	button.texture_normal = texture
	button.ignore_texture_size = true
	button.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_CENTERED
	button.size_flags_horizontal = SIZE_SHRINK_CENTER
	button.size_flags_vertical = SIZE_SHRINK_CENTER
	button.tooltip_text = tooltip
	button.pressed.connect(pressed_signal.emit)
	_buttons.add_child(button)
	return button


func _get_shown_buttons() -> Array[TextureButton]:
	var shown: Array[TextureButton] = []
	for button in [_settings_button, _add_button, _delete_button]:
		if button.visible:
			shown.append(button)
	return shown


# Lines the buttons up along the longer side and makes them as big as fits.
func _update_layout() -> void:
	var shown: Array[TextureButton] = _get_shown_buttons()
	if shown.is_empty():
		return

	var vertical: bool = size.y > size.x
	_buttons.vertical = vertical
	var main_length: float = (size.y if vertical else size.x) - 2.0 * margin
	var cross_length: float = (size.x if vertical else size.y) - 2.0 * margin
	var count: int = shown.size()
	var button_size: float = minf(main_length / (count + (count - 1) * GAP_RATIO), cross_length)
	button_size = floorf(clampf(button_size, 0.0, MAX_BUTTON_SIZE))

	_buttons.add_theme_constant_override("separation", int(button_size * GAP_RATIO))
	for button in shown:
		button.custom_minimum_size = Vector2(button_size, button_size)
