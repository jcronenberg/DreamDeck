extends Node
## Shows an on-screen keyboard for typing into DreamDeck.
##
## Uses the OS keyboard where Godot supports one, otherwise a custom
## always-on-top [OnscreenKeyboardWindow]. Key events go to DreamDeck itself,
## unless a plugin took them over via [method set_key_handler] (e.g. to type
## natively into other applications). Keyboard panels ([KeyboardPanel]) send
## their keys through here as well.[br]
## Must be called from the main thread.

signal opened
signal closed

const POSITION_FILE: String = "onscreen_keyboard.json"
const REPEAT_DELAY: float = 0.5
const REPEAT_INTERVAL: float = 0.05

var _window: OnscreenKeyboardWindow = null
var _os_keyboard_open: bool = false
# Set when opened because a text field got focus, so leaving it closes again.
var _auto_opened: bool = false
var _focused_text_control: Control = null
var _key_handler: Callable = Callable()
# Untyped: the Touch plugin's classes may not compile without its native library.
var _touch_controller: Node = null

# Internal key repeat. A native handler gets no echoes, the OS repeats held keys.
var _repeat_event: InputEventKey = null
var _repeat_timer: Timer = Timer.new()


func _ready() -> void:
	_repeat_timer.one_shot = true
	_repeat_timer.timeout.connect(_on_repeat_timer_timeout)
	add_child(_repeat_timer)

	get_tree().node_added.connect(_on_node_added)
	GlobalSignals.activated_plugins_changed.connect(_sync_touch_registration)


## Opens the keyboard. Does nothing if already open.
func open() -> void:
	_auto_opened = false
	_open()


## Closes the keyboard. Does nothing if not open.
func close() -> void:
	_auto_opened = false
	if _os_keyboard_open:
		DisplayServer.virtual_keyboard_hide()
		_os_keyboard_open = false
		closed.emit()
		return

	if not _window:
		return

	_stop_repeat()
	_window.release_all()
	_unregister_touch()
	NativeTouchRouter.unregister_window(_window)
	_window.queue_free()
	_window = null
	closed.emit()


func toggle() -> void:
	if is_open():
		close()
	else:
		open()


func is_open() -> bool:
	return _os_keyboard_open or _window != null


## Makes [param handler] the sole receiver of the keyboard's key events, instead
## of DreamDeck. It's called with each [InputEventKey] (press and release, no
## echoes). Only one handler is allowed: returns false if another is set.
func set_key_handler(handler: Callable) -> bool:
	if _key_handler.is_valid() and _key_handler != handler:
		push_error("On-screen keyboard already has a key handler: %s" % _key_handler)
		return false

	_stop_repeat()
	_key_handler = handler
	return true


## Removes [param handler] again, so key events go to DreamDeck.
func remove_key_handler(handler: Callable) -> void:
	if _key_handler != handler:
		push_error("Tried to remove a key handler that isn't set: %s" % handler)
		return
	_key_handler = Callable()


func has_key_handler() -> bool:
	return _key_handler.is_valid()


## Sends a key press or release of an on-screen keyboard, to the key handler if
## one is set, otherwise to DreamDeck. [param dreamdeck_only] skips the handler.
func send_key(event: InputEventKey, dreamdeck_only: bool = false) -> void:
	if _key_handler.is_valid() and not dreamdeck_only:
		_key_handler.call(event)
		return

	Input.parse_input_event(event)

	if event.pressed and not _is_modifier(event.keycode):
		_repeat_event = event.duplicate()
		_repeat_event.echo = true
		_repeat_timer.start(REPEAT_DELAY)
	elif not event.pressed and _repeat_event and _repeat_event.keycode == event.keycode:
		_stop_repeat()


func _open() -> void:
	if is_open():
		return

	if DisplayServer.has_feature(DisplayServer.FEATURE_VIRTUAL_KEYBOARD):
		DisplayServer.virtual_keyboard_show("")
		_os_keyboard_open = true
		opened.emit()
		return

	_window = OnscreenKeyboardWindow.new(_get_main_window_screen(), _load_offset())
	_window.key_event.connect(send_key)
	_window.close_requested.connect(close)
	_window.moved.connect(_save_offset)
	add_child(_window)
	_window.show()
	NativeTouchRouter.register_window(_window)
	_sync_touch_registration()
	opened.emit()


func _on_repeat_timer_timeout() -> void:
	if not _repeat_event:
		return
	Input.parse_input_event(_repeat_event.duplicate())
	_repeat_timer.start(REPEAT_INTERVAL)


func _stop_repeat() -> void:
	_repeat_timer.stop()
	_repeat_event = null


func _is_modifier(keycode: Key) -> bool:
	return keycode in [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META]


func _on_node_added(node: Node) -> void:
	if not (node is LineEdit or node is TextEdit):
		return
	# Nodes can be added again, e.g. when the popup returns to a previous level.
	var on_entered: Callable = _on_text_control_focus_entered.bind(node)
	if not node.focus_entered.is_connected(on_entered):
		node.focus_entered.connect(on_entered)
		node.focus_exited.connect(_on_text_control_focus_exited.bind(node))


func _on_text_control_focus_entered(control: Control) -> void:
	_focused_text_control = control
	if is_open() or not ConfigLoader.get_config()["osk_auto_open"]:
		return
	if not control.get("editable") or not control.get("virtual_keyboard_enabled"):
		return

	_open()
	_auto_opened = true


func _on_text_control_focus_exited(control: Control) -> void:
	if _focused_text_control == control:
		_focused_text_control = null
	# Deferred, so moving focus straight to another text field keeps it open.
	_auto_close.call_deferred()


func _auto_close() -> void:
	if _auto_opened and not _focused_text_control:
		close()


func _sync_touch_registration() -> void:
	if not _window:
		return

	var touch_loader: PluginLoaderBase = PluginCoordinator.get_plugin_loader("Touch")
	if not touch_loader:
		_touch_controller = null
		return

	var controller: Node = touch_loader.get_controller("TouchController")
	if not controller:
		# Controllers load asynchronously after the plugin gets activated.
		if not touch_loader.child_entered_tree.is_connected(_on_touch_loader_child_entered):
			touch_loader.child_entered_tree.connect(
				_on_touch_loader_child_entered, CONNECT_ONE_SHOT
			)
		return

	if controller != _touch_controller:
		_touch_controller = controller
		controller.call("register_window", _window)


func _on_touch_loader_child_entered(_node: Node) -> void:
	_sync_touch_registration.call_deferred()


func _unregister_touch() -> void:
	if _touch_controller and is_instance_valid(_touch_controller):
		_touch_controller.call("unregister_window", _window)
	_touch_controller = null


# Window.current_screen can follow the focused output instead of the one the
# window is on, so it's derived from the window's geometry instead.
func _get_main_window_screen() -> int:
	var window: Window = get_window()
	var window_center: Vector2i = window.position + window.size / 2

	for screen in DisplayServer.get_screen_count():
		var screen_rect: Rect2i = Rect2i(
			DisplayServer.screen_get_position(screen), DisplayServer.screen_get_size(screen)
		)
		if screen_rect.has_point(window_center):
			return screen

	return window.current_screen


# Offset of the window from its screen's origin, or null if never moved.
func _load_offset() -> Variant:
	var path: String = ConfigLoader.conf_dir.path_join(POSITION_FILE)
	if not FileAccess.file_exists(path):
		return null

	var data: Variant = ConfLib.load_config(path)
	if typeof(data) != TYPE_DICTIONARY or not data.has("x") or not data.has("y"):
		return null
	return Vector2i(int(data["x"]), int(data["y"]))


func _save_offset(offset: Vector2i) -> void:
	ConfLib.save_config(
		ConfigLoader.conf_dir.path_join(POSITION_FILE), {"x": offset.x, "y": offset.y}
	)
