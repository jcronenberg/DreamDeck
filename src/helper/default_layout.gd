class_name DefaultLayout
extends RefCounted
## The layout a new config starts with: a sidebar with a menu button on the menu's edge, and a board
## with example buttons.

## Default thickness of a sidebar board, in pixels.
const SIDEBAR_THICKNESS: float = 56.0
const SIDEBAR_LENGTH: int = 12
const BOARD_SIZE: int = 7
const DEFAULT_WINDOW_SIZE: Vector2 = Vector2(1280, 800)
const MENU_ICON: String = "res://resources/icons/hamburger_menu.png"
# Relative to the conf dir, like icons the user picks.
const MENU_ICON_PATH: String = "icons/hamburger_menu.png"


## Writes the default layout and its boards unless [param conf_dir] already has a layout.
## Returns whether it did.
static func create_if_missing(conf_dir: String, config: Dictionary) -> bool:
	var layout_path: String = conf_dir.path_join("layout.json")
	if FileAccess.file_exists(layout_path):
		return false

	var sidebar_id: String = UUID.v4()
	var board_id: String = UUID.v4()
	var configs_dir: String = conf_dir.path_join("plugin_configs")
	_save_board(
		configs_dir.path_join(sidebar_id),
		{"columns": 1, "rows": SIDEBAR_LENGTH},
		[create_menu_button(conf_dir)]
	)
	var examples: Array = [
		_create_button("Open keyboard", [_create_builtin_action("open_keyboard")]),
		_create_button("Hold to edit", []),
	]
	var board_config: Dictionary = {"columns": BOARD_SIZE, "rows": BOARD_SIZE}
	_save_board(configs_dir.path_join(board_id), board_config, examples)

	var left: bool = config.get("menu_side", Menu.Side.LEFT) != Menu.Side.RIGHT
	var ratio: float = get_sidebar_ratio(config, SIDEBAR_THICKNESS, false)
	var sidebar_leaf: Dictionary = {"type": "Tabs", "names": [sidebar_id], "current_tab": 0}
	var board_leaf: Dictionary = {"type": "Tabs", "names": [board_id], "current_tab": 0}
	var layout: Dictionary = {
		"Layout":
		{
			"type": "Split",
			"direction": DockableLayoutSplit.Direction.HORIZONTAL,
			"percent": ratio if left else 1.0 - ratio,
			"first": sidebar_leaf if left else board_leaf,
			"second": board_leaf if left else sidebar_leaf,
		},
		"Panels": [_create_panel(sidebar_id, "Sidebar"), _create_panel(board_id, "Main")],
	}
	return ConfLib.save_config(layout_path, layout)


## A Macroboard button that opens the menu, with the menu icon if it can be written to the conf dir.
static func create_menu_button(conf_dir: String) -> Dictionary:
	var button: Dictionary = _create_button("Menu", [_create_builtin_action("open_menu")])
	if _export_menu_icon(conf_dir):
		button["icon_path"] = MENU_ICON_PATH
	return button


## The split percent that gives a board along an edge roughly [param thickness] pixels, for the
## window size in the global [param config].
static func get_sidebar_ratio(config: Dictionary, thickness: float, horizontal: bool) -> float:
	var window: Vector2 = Vector2(
		config.get("window_size_x", DEFAULT_WINDOW_SIZE.x),
		config.get("window_size_y", DEFAULT_WINDOW_SIZE.y)
	)
	if config.get("fullscreen", false):
		window = Vector2(DisplayServer.screen_get_size())
	var length: float = window.y if horizontal else window.x
	return clampf(thickness / maxf(length, 1.0), 0.02, 0.5)


static func _save_board(board_dir: String, config: Dictionary, buttons: Array) -> void:
	ConfLib.ensure_dir_exists(board_dir)
	ConfLib.save_config(board_dir.path_join("config.json"), config)
	ConfLib.save_config(board_dir.path_join("layout.json"), buttons)


static func _create_panel(uuid: String, panel_name: String) -> Dictionary:
	return {"plugin": "Macroboard", "scene": "Macroboard", "UUID": uuid, "panel_name": panel_name}


static func _create_button(label: String, actions: Array) -> Dictionary:
	# Without an icon the label shows either way; showing it as well would draw it twice.
	return {"actions": actions, "button_label": label, "icon_path": "", "show_button_label": false}


static func _create_builtin_action(func_name: String) -> Dictionary:
	return {
		"args": [],
		"blocking": false,
		"controller": "",
		"func_name": func_name,
		"plugin": "DreamDeck",
	}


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
