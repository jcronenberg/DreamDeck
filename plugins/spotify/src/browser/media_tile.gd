class_name SpotifyMediaTile
extends SpotifyTapButton
## A grid tile for an album, artist or playlist: cover, title and subtitle.

const COVER_SIZE: float = 160.0
const TEXT_HEIGHT: float = 52.0
const PADDING: float = 8.0

var item: Dictionary


func _init(tile_item: Dictionary, subtitle: String, image_cache: SpotifyImageCache) -> void:
	item = tile_item
	custom_minimum_size = Vector2(COVER_SIZE, COVER_SIZE + TEXT_HEIGHT) + Vector2.ONE * PADDING * 2

	var margin: MarginContainer = MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["margin_left", "margin_top", "margin_right", "margin_bottom"]:
		margin.add_theme_constant_override(side, int(PADDING))
	add_child(margin)
	var vbox: VBoxContainer = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 2)
	margin.add_child(vbox)

	var cover: TextureRect = TextureRect.new()
	cover.custom_minimum_size = Vector2(COVER_SIZE, COVER_SIZE)
	cover.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	cover.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	vbox.add_child(cover)
	image_cache.fetch_into(SpotifyItems.cover_url(item, int(COVER_SIZE)), cover)

	vbox.add_child(create_label(str(item.get("name", "")), 16, 1.0))
	vbox.add_child(create_label(subtitle, 13, 0.6))

	pass_input_through(margin)
