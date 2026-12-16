class_name SidebarMigration
extends RefCounted
## One-time conversion of the removed sidebar into a regular Macroboard panel on the same edge.

enum OldPosition { LEFT, RIGHT, TOP, BOTTOM }

const OLD_BOARD_ID: String = "sidebar_macroboard"
const PANEL_NAME: String = "Sidebar"
const OLD_CONFIG_KEYS: Array[String] = ["sidebar_color", "sidebar_position", "sidebar_thickness"]
# The sidebar's defaults, for configs that never stored them.
const DEFAULT_THICKNESS: float = 80.0
const DEFAULT_LENGTH: int = 6
const DEFAULT_WINDOW_SIZE: Vector2 = Vector2(1280, 800)
const MENU_ICON: String = "res://resources/icons/hamburger_menu.png"
# Relative to the conf dir, like icons the user picks.
const MENU_ICON_PATH: String = "icons/hamburger_menu.png"


## Runs on raw files before [ConfigLoader] loads, since saving the config drops the old keys.
static func run(conf_dir: String) -> void:
	var configs_dir: String = conf_dir.path_join("plugin_configs")
	var old_board_dir: String = configs_dir.path_join(OLD_BOARD_ID)
	var config_path: String = conf_dir.path_join("config.json")
	var config: Dictionary = _load_dict(config_path)
	var has_board: bool = DirAccess.dir_exists_absolute(old_board_dir)
	if not has_board and not config.has("sidebar_position"):
		return

	_remove_sidebar_toggles(configs_dir)

	var pos: int = int(config.get("sidebar_position", OldPosition.LEFT))
	var horizontal: bool = pos == OldPosition.TOP or pos == OldPosition.BOTTOM
	if has_board:
		var uuid: String = UUID.v4()
		var board_dir: String = configs_dir.path_join(uuid)
		if DirAccess.rename_absolute(old_board_dir, board_dir) != OK:
			push_error("Failed to move the sidebar's board to %s" % board_dir)
			return
		_add_menu_line(conf_dir, board_dir, horizontal)
		_dock_board(conf_dir, uuid, pos, _get_thickness_ratio(config, horizontal))

	config["menu_side"] = Menu.Side.RIGHT if pos == OldPosition.RIGHT else Menu.Side.LEFT
	for key: String in OLD_CONFIG_KEYS:
		config.erase(key)
	ConfLib.save_config(config_path, config)


static func _load_dict(path: String) -> Dictionary:
	var data: Variant = _read_json(path)
	return data if data is Dictionary else {}


# Null for a missing file. ConfLib.load_config would create it, and returns {} when it fails to parse.
static func _read_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	return ConfLib.load_config(path)


# Buttons with the removed "Toggle sidebar" action would log an error on every press.
static func _remove_sidebar_toggles(configs_dir: String) -> void:
	for dir_name: String in DirAccess.get_directories_at(configs_dir):
		var layout_path: String = configs_dir.path_join(dir_name).path_join("layout.json")
		var buttons: Variant = _read_json(layout_path)
		if not (buttons is Array):
			continue
		var changed: bool = false
		for button: Variant in buttons:
			if not (button is Dictionary) or not (button.get("actions") is Array):
				continue
			var actions: Array = button["actions"].filter(
				func(action: Variant) -> bool:
					return not _is_builtin_action(action, "toggle_sidebar")
			)
			if actions.size() != button["actions"].size():
				button["actions"] = actions
				changed = true
		if changed:
			ConfLib.save_config(layout_path, buttons)


static func _is_builtin_action(action: Variant, func_name: String) -> bool:
	return (
		action is Dictionary
		and action.get("plugin") == "DreamDeck"
		and action.get("func_name") == func_name
	)


# The split percent that gives the board roughly the sidebar's old pixel thickness.
static func _get_thickness_ratio(config: Dictionary, horizontal: bool) -> float:
	var window: Vector2 = Vector2(
		config.get("window_size_x", DEFAULT_WINDOW_SIZE.x),
		config.get("window_size_y", DEFAULT_WINDOW_SIZE.y)
	)
	if config.get("fullscreen", false):
		window = Vector2(DisplayServer.screen_get_size())
	var length: float = window.y if horizontal else window.x
	var thickness: float = float(config.get("sidebar_thickness", DEFAULT_THICKNESS))
	return clampf(thickness / maxf(length, 1.0), 0.02, 0.5)


# The sidebar's built-in menu button is gone, so the board gets an "Open menu" button in a new
# first row (rail) or column (bar), unless it already has one.
static func _add_menu_line(conf_dir: String, board_dir: String, horizontal: bool) -> void:
	var config_path: String = board_dir.path_join("config.json")
	var config: Dictionary = _load_dict(config_path)
	var columns: int = int(config.get("columns", DEFAULT_LENGTH if horizontal else 1))
	var rows: int = int(config.get("rows", 1 if horizontal else DEFAULT_LENGTH))

	var layout_path: String = board_dir.path_join("layout.json")
	var data: Variant = _read_json(layout_path)
	if typeof(data) != TYPE_NIL and not (data is Array):
		push_error(
			"Couldn't add a menu button to the sidebar's board, %s is unreadable" % layout_path
		)
		return
	var buttons: Array = data if data is Array else []

	if not _has_menu_button(buttons):
		var menu_button: Dictionary = {
			"actions":
			[
				{
					"args": [],
					"blocking": false,
					"controller": "",
					"func_name": "open_menu",
					"plugin": "DreamDeck",
				}
			],
			"button_label": "Menu",
			"icon_path": "",
			"show_button_label": false,
		}
		if _export_menu_icon(conf_dir):
			menu_button["icon_path"] = MENU_ICON_PATH
		var new_buttons: Array = []
		if horizontal:
			for row: int in rows:
				new_buttons.append(menu_button if row == 0 else null)
				for column: int in columns:
					var index: int = row * columns + column
					new_buttons.append(buttons[index] if index < buttons.size() else null)
			columns += 1
		else:
			new_buttons.append(menu_button)
			for column: int in columns - 1:
				new_buttons.append(null)
			new_buttons.append_array(buttons)
			rows += 1
		ConfLib.save_config(layout_path, new_buttons)

	config["columns"] = columns
	config["rows"] = rows
	ConfLib.save_config(config_path, config)


# Buttons load icons as plain image files, so the bundled (imported) icon is written out as a PNG.
static func _export_menu_icon(conf_dir: String) -> bool:
	var path: String = conf_dir.path_join(MENU_ICON_PATH)
	if FileAccess.file_exists(path):
		return true
	var texture: Texture2D = load(MENU_ICON)
	var image: Image = texture.get_image() if texture else null
	if not image:
		return false
	ConfLib.ensure_dir_exists(path.get_base_dir())
	return image.save_png(path) == OK


static func _has_menu_button(buttons: Array) -> bool:
	for button: Variant in buttons:
		if not (button is Dictionary):
			continue
		for action: Variant in button.get("actions", []):
			if _is_builtin_action(action, "open_menu"):
				return true
	return false


# Splits the root of layout.json so the board takes the sidebar's old edge.
static func _dock_board(conf_dir: String, uuid: String, pos: int, ratio: float) -> void:
	var layout_path: String = conf_dir.path_join("layout.json")
	var data: Variant = _read_json(layout_path)
	var board_leaf: Dictionary = {"type": "Tabs", "names": [uuid], "current_tab": 0}
	var panel: Dictionary = {
		"plugin": "Macroboard", "scene": "Macroboard", "UUID": uuid, "panel_name": PANEL_NAME
	}

	# An empty dict means it failed to parse; leave it for the user to recover, like Layout does.
	if typeof(data) != TYPE_NIL and (not (data is Dictionary) or data.is_empty()):
		push_error(
			"Couldn't add the sidebar's board %s to %s, it's unreadable" % [uuid, layout_path]
		)
		return
	var layout: Dictionary = data if data is Dictionary else {}
	if not layout.has("Layout") or not layout.has("Panels"):
		ConfLib.save_config(layout_path, {"Layout": board_leaf, "Panels": [panel]})
		return

	var horizontal: bool = pos == OldPosition.TOP or pos == OldPosition.BOTTOM
	var board_first: bool = pos == OldPosition.LEFT or pos == OldPosition.TOP
	layout["Layout"] = {
		"type": "Split",
		"direction":
		(
			DockableLayoutSplit.Direction.VERTICAL
			if horizontal
			else DockableLayoutSplit.Direction.HORIZONTAL
		),
		"percent": ratio if board_first else 1.0 - ratio,
		"first": board_leaf if board_first else layout["Layout"],
		"second": layout["Layout"] if board_first else board_leaf,
	}
	layout["Panels"].append(panel)
	ConfLib.save_config(layout_path, layout)
