extends Node
## Gives native windows back the touches Godot's X11 backend sends to the main window.
##
## The backend assigns every native touch to the main window, in the coordinates of
## the window that was actually touched. The event alone can't tell which window that
## was, but the X pointer follows the first finger down, see [method _window_id_at].
## A registered window's touches are forwarded to it, and the main window's input is
## disabled while they're delivered.

# How far, in pixels, the pointer may be from a window's position plus the touch's.
const POINTER_TOLERANCE: float = 2.0

# Touch index to the instance ID of the window it started on. Kept after the window
# unregisters, so the rest of a touch still doesn't reach the main window.
var _touches: Dictionary[int, int] = {}
# Same for the mouse events Godot emulates from the first touch, 0 if not claimed.
var _emulated_mouse_window_id: int = 0
var _main_input_disabled: bool = false
var _windows: Array[Window] = []


func _ready() -> void:
	if DisplayServer.get_name() == "X11":
		get_window().window_input.connect(_on_main_window_input)


## Registers a native ([member Window.force_native]) window, so it receives its own
## touches. It's unregistered automatically when it leaves the tree.
func register_window(window: Window) -> void:
	if window in _windows:
		return
	_windows.append(window)
	window.tree_exiting.connect(unregister_window.bind(window), CONNECT_ONE_SHOT)


## Unregisters a window previously passed to [method register_window].
func unregister_window(window: Window) -> void:
	_windows.erase(window)
	var on_exiting: Callable = unregister_window.bind(window)
	if window.tree_exiting.is_connected(on_exiting):
		window.tree_exiting.disconnect(on_exiting)


# The signal comes right before the main window handles the same event. Disabling its
# input is the only way to also keep the event from embedded subwindows, which get it
# before any _input. It stays disabled until the next unclaimed event.
func _on_main_window_input(event: InputEvent) -> void:
	var window_id: int = _claim(event)
	var claimed: bool = window_id != 0
	if claimed != _main_input_disabled:
		_main_input_disabled = claimed
		get_window().gui_disable_input = claimed

	var window: Window = instance_from_id(window_id) as Window
	if window and window in _windows:
		window.push_input(event)


# Returns the instance ID of the window [param event] belongs to, 0 for the main window.
func _claim(event: InputEvent) -> int:
	if event is InputEventScreenTouch:
		var claimed: int = _touches.get(event.index, 0)
		_touches.erase(event.index)
		if event.pressed:
			claimed = _window_id_at(event.position)
			if claimed:
				_touches[event.index] = claimed
		return claimed

	if event is InputEventScreenDrag:
		return _touches.get(event.index, 0)

	if not (event is InputEventMouse and event.device == InputEvent.DEVICE_ID_EMULATION):
		return 0

	var is_button: bool = event is InputEventMouseButton
	if is_button and event.pressed:
		_emulated_mouse_window_id = _window_id_at(event.position)
	var emulated_claimed: int = _emulated_mouse_window_id
	if is_button and not event.pressed:
		_emulated_mouse_window_id = 0
	return emulated_claimed


# For the first finger, the pointer is exactly at the touched window's position plus
# [param touch_position]. Later fingers leave the pointer at the first one, so then
# the window it's over is the best guess, the newest one if they overlap.
func _window_id_at(touch_position: Vector2) -> int:
	# Touches the Touch plugin delivers itself are the main window's, and the pointer
	# doesn't follow them.
	if _windows.is_empty() or _is_touch_device_grabbed():
		return 0

	var pointer: Vector2 = Vector2(DisplayServer.mouse_get_position())
	for window in _windows:
		if window.visible and _is_touched_at(window, touch_position, pointer):
			return window.get_instance_id()
	if _is_touched_at(get_window(), touch_position, pointer):
		return 0

	for i in range(_windows.size() - 1, -1, -1):
		var candidate: Window = _windows[i]
		var rect: Rect2 = Rect2(Vector2(candidate.position), Vector2(candidate.size))
		if candidate.visible and rect.has_point(pointer):
			return candidate.get_instance_id()
	return 0


func _is_touched_at(window: Window, touch_position: Vector2, pointer: Vector2) -> bool:
	return (Vector2(window.position) + touch_position).distance_to(pointer) <= POINTER_TOLERANCE


# The controller is untyped: the Touch plugin's classes may not compile without its
# native library.
func _is_touch_device_grabbed() -> bool:
	var touch_loader: PluginLoaderBase = PluginCoordinator.get_plugin_loader("Touch")
	if not touch_loader:
		return false
	var controller: Node = touch_loader.get_controller("TouchController")
	return controller != null and controller.call("is_device_grabbed")
