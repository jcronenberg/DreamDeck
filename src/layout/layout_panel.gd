class_name LayoutPanel
extends Control

## Thickness of the bar that holds a panel group's edit buttons, so they don't cover its panels.
const GROUP_BAR_THICKNESS: float = 40.0
const GROUP_BAR_MARGIN: float = 4.0
const GROUP_BAR_COLOR: Color = Color(0.0, 0.0, 0.0, 0.35)
## How much taller than wide a group has to get before its bar moves to the side. It only moves
## back once the group is at least as wide as tall, so it doesn't flip as its minimum size changes.
const GROUP_BAR_SWITCH_RATIO: float = 1.25
## Keeps panels from collapsing to nothing while still allowing thin button rails.
const MIN_WIDTH: float = 48.0

var plugin: String
var scene: String
var uuid: String
var panel_name: String

var _plugin_instance: PluginSceneBase:
	get = get_plugin_instance

var _edit_overlay: EditOverlay = EditOverlay.new()
var _editing: bool = false
var _group_bar_shown: bool = false
var _group_bar_on_side: bool = false


func _ready():
	add_to_group("layout_panels")
	connect("visibility_changed", _on_visibility_changed)
	GlobalSignals.activated_plugins_changed.connect(_on_activated_plugins_changed)

	_edit_overlay.set_anchors_preset(PRESET_TOP_LEFT)
	_edit_overlay.settings_pressed.connect(PluginCoordinator.edit_panel.bind(self))
	_edit_overlay.add_pressed.connect(_on_edit_overlay_add_pressed)
	_edit_overlay.delete_pressed.connect(request_deletion)
	add_child(_edit_overlay)
	GlobalSignals.entered_edit_mode.connect(_update_edit_overlay)
	GlobalSignals.exited_edit_mode.connect(_update_edit_overlay)
	resized.connect(_update_edit_overlay)
	_update_edit_overlay()


# scene_dict is e.g. {"scene_name": resource}
## If [param plugin_name] matches [member plugin] and [param scene_dict]
## contains the [member scene] as a key, the scene will be added.
func add_plugin_scene(plugin_name: String, scene_dict: Dictionary):
	if _plugin_instance or not plugin == plugin_name:
		return

	if scene_dict.keys()[0] == scene:
		_plugin_instance = scene_dict.values()[0].instantiate()
		_plugin_instance.init(uuid)
		$MarginContainer.add_child(_plugin_instance)

		custom_minimum_size = _plugin_instance.custom_minimum_size
		custom_minimum_size.x = maxf(custom_minimum_size.x, MIN_WIDTH)
		if _is_group():
			if _plugin_instance.is_node_ready():
				_connect_nested_layout()
			else:
				_plugin_instance.ready.connect(_connect_nested_layout, CONNECT_ONE_SHOT)
		_update_edit_overlay()


## If [param plugin_name] and [param scene_name] match with
## [member plugin] and [member scene] respectively the current scene is freed.
func remove_plugin_scene(plugin_name: String, scene_name: String):
	if plugin == plugin_name and scene == scene_name and _plugin_instance:
		_plugin_instance.queue_free()
		_plugin_instance = null
		update_minimum_size()
		_update_edit_overlay()


func serialize() -> Dictionary:
	return {"plugin": plugin, "scene": scene, "UUID": uuid, "panel_name": panel_name}


func deserialize(config: Dictionary):
	# FIXME config label migration, delete in the future
	if config.has("Scene"):
		uuid = config["UUID"]
		name = uuid
		scene = config["Scene"]
		plugin = PluginCoordinator.resolve_plugin_name(config["Plugin"])
		panel_name = config["Panel Name"]
		load_scene()
		return

	uuid = config["UUID"]
	name = uuid
	scene = config["scene"]
	plugin = PluginCoordinator.resolve_plugin_name(config["plugin"])
	panel_name = config["panel_name"]

	load_scene()


## If the panel doesn't currently have it's scene instantiated this function
## instructs `PluginCoordinator` to load the scene, which triggers [method add_plugin_scene].
## This can also be used at any time if the panel doesn't have it's scene, because
## of e.g. a not activated plugin.
func load_scene():
	if not _plugin_instance:
		PluginCoordinator.load_plugin_scene(plugin, scene)


func get_plugin_instance():
	return _plugin_instance


## Function called when a user presses the delete button in edit mode for this panel.
## It constructs a [ConfirmationDialog] to make sure it isn't deleted accidentally.
func request_deletion():
	var confirm_dialog: ConfirmationDialog = ConfirmationDialog.new()
	confirm_dialog.dialog_text = "Do you really want to delete " + panel_name + "?"
	add_child(confirm_dialog)
	confirm_dialog.initial_position = Window.WINDOW_INITIAL_POSITION_CENTER_PRIMARY_SCREEN
	confirm_dialog.show()
	confirm_dialog.connect("confirmed", _on_confirm_deletion)


func _on_confirm_deletion():
	if _plugin_instance and is_instance_valid(_plugin_instance):
		_plugin_instance.delete_config()
	# Walk up to find the container that manages this panel (Layout or PanelGroup).
	var manager = get_parent()
	while not manager.has_method("delete_panel"):
		manager = manager.get_parent()
		if not manager:
			push_error("Failed to get container of panel: %s" % self)
			return
	manager.call_deferred("delete_panel", self)


func _on_visibility_changed() -> void:
	if not _plugin_instance:
		return
	if is_visible_in_tree():
		_plugin_instance.scene_show()
	else:
		_plugin_instance.scene_hide()


func _on_activated_plugins_changed() -> void:
	load_scene()


# A plain Control doesn't include its children, so a group passes on what its nested layout and
# edit bar need. Other panels keep the minimum size copied from their scene, or in edit mode the
# room for the overlay buttons, whichever is larger.
func _get_minimum_size() -> Vector2:
	if not _is_group():
		return _edit_overlay.get_buttons_minimum_size() if _editing else Vector2.ZERO

	var nested_layout: Control = _plugin_instance.get_nested_layout()
	var minimum: Vector2 = Vector2.ZERO
	if nested_layout:
		minimum = nested_layout.get_combined_minimum_size()
	if _group_bar_shown:
		if _group_bar_on_side:
			minimum.x += GROUP_BAR_THICKNESS
		else:
			minimum.y += GROUP_BAR_THICKNESS
	return minimum


func _is_group() -> bool:
	return _plugin_instance != null and _plugin_instance.has_method("get_nested_layout")


# The nested layout only exists once the group is ready.
func _connect_nested_layout() -> void:
	_plugin_instance.get_nested_layout().minimum_size_changed.connect(update_minimum_size)
	update_minimum_size()


# A group's panels have their own overlays, so the group gets a bar with its buttons instead.
func _update_edit_overlay() -> void:
	if not _edit_overlay.is_inside_tree():
		return

	var editing: bool = GlobalSignals.get_edit_state()
	var group_bar: bool = editing and _is_group()
	var on_side: bool = _group_bar_on_side
	if group_bar:
		if on_side and size.x >= size.y:
			on_side = false
		elif not on_side and size.y > size.x * GROUP_BAR_SWITCH_RATIO:
			on_side = true
	var buttons_minimum_size: Vector2 = _edit_overlay.get_buttons_minimum_size()

	_edit_overlay.visible = editing
	_edit_overlay.set_blur_enabled(not group_bar)
	_edit_overlay.background_color = GROUP_BAR_COLOR if group_bar else Color.TRANSPARENT
	_edit_overlay.margin = GROUP_BAR_MARGIN if group_bar else EditOverlay.DEFAULT_MARGIN
	_edit_overlay.set_buttons_visible(_plugin_instance != null and not _is_group(), true, true)
	# After the overlay is set up, since its buttons decide the minimum size
	if (
		editing != _editing
		or group_bar != _group_bar_shown
		or on_side != _group_bar_on_side
		or buttons_minimum_size != _edit_overlay.get_buttons_minimum_size()
	):
		_editing = editing
		_group_bar_shown = group_bar
		_group_bar_on_side = on_side
		update_minimum_size()
	var margin: MarginContainer = $MarginContainer
	margin.offset_left = GROUP_BAR_THICKNESS if group_bar and on_side else 0.0
	margin.offset_top = GROUP_BAR_THICKNESS if group_bar and not on_side else 0.0
	_edit_overlay.position = Vector2.ZERO
	if not group_bar:
		_edit_overlay.size = size
	elif on_side:
		_edit_overlay.size = Vector2(GROUP_BAR_THICKNESS, size.y)
	else:
		_edit_overlay.size = Vector2(size.x, GROUP_BAR_THICKNESS)


func _on_edit_overlay_add_pressed() -> void:
	if _is_group():
		PluginCoordinator.add_panel(null, _plugin_instance.get_nested_layout())
		return

	var container: DockableContainer = get_parent() as DockableContainer
	PluginCoordinator.add_panel(container.layout.get_leaf_for_node(self), container)
