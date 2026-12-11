class_name SpotifyViewHeader
extends HBoxContainer
## The header of an album, playlist or artist view: cover, type, name, subtitle and actions.

const COVER_SIZE: float = 192.0

var _cover: TextureRect = TextureRect.new()
var _type_label: Label = SpotifyTapButton.create_label("", 14, 0.6)
var _name_label: Label = SpotifyTapButton.create_label("", 32, 1.0)
var _subtitle_box: HFlowContainer = HFlowContainer.new()
var _actions: HBoxContainer = HBoxContainer.new()


func _init() -> void:
	add_theme_constant_override("separation", 24)

	_cover.custom_minimum_size = Vector2(COVER_SIZE, COVER_SIZE)
	_cover.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_cover.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	add_child(_cover)

	var vbox: VBoxContainer = VBoxContainer.new()
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.alignment = BoxContainer.ALIGNMENT_END
	vbox.add_theme_constant_override("separation", 8)
	add_child(vbox)
	vbox.add_child(_type_label)
	vbox.add_child(_name_label)
	vbox.add_child(_subtitle_box)
	_actions.add_theme_constant_override("separation", 12)
	vbox.add_child(_actions)


## Fills the header from [param item] (an album, playlist or artist).
func set_item(item: Dictionary, type_text: String, image_cache: SpotifyImageCache) -> void:
	_type_label.text = type_text
	_name_label.text = str(item.get("name", ""))
	var cover_url: String = SpotifyItems.cover_url(item, int(COVER_SIZE))
	_cover.visible = not cover_url.is_empty()
	image_cache.fetch_into(cover_url, _cover)


## Adds a plain text part to the subtitle line.
func add_subtitle_text(text: String) -> void:
	if text.is_empty():
		return
	_subtitle_box.add_child(SpotifyTapButton.create_label(text, 16, 0.7))


## Adds a tappable part to the subtitle line, e.g. an artist name.
func add_subtitle_link(text: String, on_pressed: Callable) -> void:
	var link: Button = Button.new()
	link.text = text
	link.flat = true
	link.focus_mode = Control.FOCUS_NONE
	link.add_theme_font_size_override("font_size", 16)
	link.pressed.connect(on_pressed)
	_subtitle_box.add_child(link)


func add_action(text: String, on_pressed: Callable) -> Button:
	var button: Button = Button.new()
	button.text = text
	button.theme_type_variation = SpotifyTheme.PADDED_BUTTON
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(120, 48)
	button.pressed.connect(on_pressed)
	_actions.add_child(button)
	return button
