class_name KeyboardPanel
extends PluginSceneBase
## Plugin scene showing the on-screen keyboard as a panel in the layout.

const MOUSE_POINTER: int = OnscreenKeyboardKeys.MOUSE_POINTER

var _dreamdeck_only: bool = false
var _keys: OnscreenKeyboardKeys = OnscreenKeyboardKeys.new()


func _init() -> void:
	config.add_bool(
		"Type into DreamDeck only",
		"dreamdeck_only",
		false,
		"Sends the keys to DreamDeck even if a plugin like Native Keyboard types them elsewhere"
	)


func _ready() -> void:
	_keys.set_anchors_preset(PRESET_FULL_RECT)
	_keys.key_event.connect(_on_key_event)
	add_child(_keys)
	super()


func _exit_tree() -> void:
	_keys.release_all()


func handle_config() -> void:
	var dreamdeck_only: bool = config.get_as_dict()["dreamdeck_only"]
	if dreamdeck_only != _dreamdeck_only:
		# Held keys must be released where they were pressed.
		_keys.release_all()
		_dreamdeck_only = dreamdeck_only


func scene_hide() -> void:
	super()
	_keys.release_all()


# Godot routes each touch to the control it first pressed, so multi-touch works
# here and overlays like the edit mode's still block it.
func _gui_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		if event.pressed:
			_keys.pointer_down(event.index, get_global_transform() * event.position)
		else:
			_keys.pointer_up(event.index)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		# Mouse events emulated from touch would duplicate the touch events.
		if event.device == InputEvent.DEVICE_ID_EMULATION:
			pass
		elif event.pressed:
			_keys.pointer_down(MOUSE_POINTER, get_global_transform() * event.position)
		else:
			_keys.pointer_up(MOUSE_POINTER)
	else:
		return
	accept_event()


func _on_key_event(event: InputEventKey) -> void:
	OnscreenKeyboard.send_key(event, _dreamdeck_only)
