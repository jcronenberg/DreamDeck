class_name SpotifyTheme
extends RefCounted
## Theme additions shared by the plugin's windows and settings.

## Type variation for buttons with a background. The project theme barely pads their text,
## which looks cramped.
const PADDED_BUTTON: StringName = &"SpotifyPaddedButton"
const BUTTON_PADDING: float = 16.0
## Spotify's green, marks what's playing.
const ACCENT_COLOR: Color = Color(0.114, 0.725, 0.329)
## The repeat button's icons, matching [constant SpotifyController.REPEAT_MODES].
const REPEAT_TEXTURES: Array[Texture2D] = [
	preload("res://plugins/spotify/icons/repeat.png"),
	preload("res://plugins/spotify/icons/repeat_selected.png"),
	preload("res://plugins/spotify/icons/repeat_1_selected.png"),
]
## For icons drawn much smaller than their image, which look jagged without mipmaps.
const ICON_FILTER: CanvasItem.TextureFilter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS


## A theme with [constant PADDED_BUTTON], for a window or settings page to set as its theme.
static func create() -> Theme:
	var theme: Theme = Theme.new()
	theme.set_type_variation(PADDED_BUTTON, "Button")
	var default_theme: Theme = ThemeDB.get_default_theme()
	var project_theme: Theme = ThemeDB.get_project_theme()
	for style_name in default_theme.get_stylebox_list("Button"):
		var source: Theme = default_theme
		if project_theme and project_theme.has_stylebox(style_name, "Button"):
			source = project_theme
		var style: StyleBox = source.get_stylebox(style_name, "Button").duplicate()
		style.content_margin_left = maxf(style.content_margin_left, BUTTON_PADDING)
		style.content_margin_right = maxf(style.content_margin_right, BUTTON_PADDING)
		theme.set_stylebox(style_name, PADDED_BUTTON, style)
	return theme
