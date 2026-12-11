class_name SpotifySessionView
extends SpotifyBrowserView
## The DreamDeck session: its controls, its items and their tracks, with the playing track and
## the ones already queued in Spotify marked.

# Track rows shown per expanded item before "Show more"
const SHOW_STEP: int = 100
const ITEM_ROW_HEIGHT: float = 72.0
const ITEM_COVER_SIZE: float = 56.0
const CLEAR_CONFIRM_TIME: float = 3.0
const TYPE_NAMES: Dictionary = {
	"album": "Album", "playlist": "Playlist", "collection": "Playlist", "track": "Song"
}
const INFO_BUTTON_SIZE: float = 40.0
const INFO_ICON_COLOR: Color = Color(1, 1, 1, 0.9)
const INFO_TEXT: String = (
	"A session is DreamDeck's own play queue: albums, playlists and songs that play one after "
	+ "another, like a temporary playlist. Change it on the fly as you listen, nothing in "
	+ "your Spotify library gets touched.\n\n"
	+ "How it works\n"
	+ '• DreamDeck only hands Spotify the next song (see "Songs queued ahead" in the '
	+ "settings) and adds the following ones as they play. It keeps going with the browser "
	+ "closed.\n"
	+ "• With shuffle on, the session uses its own shuffle: every song plays once before any "
	+ "comes back, and the last songs of one round don't come back right at the start of "
	+ "the next.\n"
	+ "• Playing something else, here or in another Spotify app, stops the session. Songs you "
	+ "add to Spotify's queue yourself just play in between.\n"
	+ "• Spotify doesn't let apps like DreamDeck clear its queue, so a song the session already "
	+ "queued still plays once after the session stopped.\n\n"
	+ "How to use it\n"
	+ '• Add things with "Add to session", in a song\'s menu or at the top of an album or '
	+ "playlist.\n"
	+ "• Tap an item to see its songs, double tap a song to play the session from there. Up, Down "
	+ "and Remove change the list, a song's ... menu takes out just that song.\n"
	+ "• The settings are on the Session tab of the Spotify plugin settings."
)

var _session: SpotifySession
var _play_button: Button
var _clear_button: Button
var _clear_timer: Timer = Timer.new()
var _status_label: Label = Label.new()
var _info_panel: PanelContainer = PanelContainer.new()
var _items_box: VBoxContainer = VBoxContainer.new()
# Item uid -> how many of its tracks are shown, for the expanded items
var _expanded: Dictionary = {}
# Entry key -> its SpotifyTrackRow
var _rows: Dictionary = {}
# Entry keys of the rows of removed tracks
var _removed_keys: Dictionary = {}
# SpotifyTrackRow -> its entry key
var _keys_by_row: Dictionary = {}
# Item uid -> the name label of its row
var _item_labels: Dictionary = {}


func _load_view() -> void:
	title = "Session"
	_session = browser.controller.session

	var top_row: HBoxContainer = HBoxContainer.new()
	top_row.add_theme_constant_override("separation", 12)
	content.add_child(top_row)
	var controls: HFlowContainer = HFlowContainer.new()
	controls.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	controls.add_theme_constant_override("h_separation", 12)
	controls.add_theme_constant_override("v_separation", 12)
	top_row.add_child(controls)
	top_row.add_child(_create_info_button())
	_build_info_panel()
	_play_button = _add_button(controls, "Play", _session.play)
	_clear_button = _add_button(controls, "Clear", _on_clear_button_pressed)
	_clear_timer.one_shot = true
	_clear_timer.timeout.connect(func() -> void: _clear_button.text = "Clear")
	add_child(_clear_timer)

	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_label.modulate.a = 0.7
	content.add_child(_status_label)
	_items_box.add_theme_constant_override("separation", 4)
	content.add_child(_items_box)

	_session.items_changed.connect(_rebuild_items)
	_session.state_changed.connect(_update_state)
	_rebuild_items()


func _add_button(parent: Control, text: String, on_pressed: Callable) -> Button:
	var button: Button = Button.new()
	button.text = text
	button.theme_type_variation = SpotifyTheme.PADDED_BUTTON
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(0, 48)
	button.pressed.connect(on_pressed)
	parent.add_child(button)
	return button


# A round "i" that shows or hides the explanation of sessions.
func _create_info_button() -> Button:
	var button: Button = Button.new()
	button.toggle_mode = true
	button.focus_mode = Control.FOCUS_NONE
	button.tooltip_text = "What's a session?"
	button.custom_minimum_size = Vector2(INFO_BUTTON_SIZE, INFO_BUTTON_SIZE)
	button.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	for style_name in ["normal", "hover", "pressed", "hover_pressed"]:
		var style: StyleBoxFlat = StyleBoxFlat.new()
		style.bg_color = Color(1, 1, 1, 0.15 if style_name.contains("pressed") else 0.0)
		style.border_color = Color(1, 1, 1, 0.6)
		style.set_border_width_all(2)
		style.set_corner_radius_all(int(INFO_BUTTON_SIZE / 2))
		button.add_theme_stylebox_override(style_name, style)
	button.toggled.connect(func(shown: bool) -> void: _info_panel.visible = shown)
	button.draw.connect(_draw_info_icon.bind(button))
	return button


# Drawn rather than a text "i", whose dot merges into the stem in a heavy font.
func _draw_info_icon(button: Button) -> void:
	var center: Vector2 = button.size / 2
	var unit: float = button.size.y
	var stem_width: float = unit * 0.12
	var stem: Rect2 = Rect2(
		center.x - stem_width / 2, center.y - unit * 0.05, stem_width, unit * 0.31
	)
	button.draw_rect(stem, INFO_ICON_COLOR)
	button.draw_circle(Vector2(center.x, center.y - unit * 0.2), unit * 0.07, INFO_ICON_COLOR)


func _build_info_panel() -> void:
	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = Color(1, 1, 1, 0.06)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(12)
	_info_panel.add_theme_stylebox_override("panel", style)
	_info_panel.visible = false
	var label: Label = Label.new()
	label.text = INFO_TEXT
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", 16)
	_info_panel.add_child(label)
	content.add_child(_info_panel)


func _rebuild_items() -> void:
	for child in _items_box.get_children():
		_items_box.remove_child(child)
		child.queue_free()
	_rows = {}
	_removed_keys = {}
	_keys_by_row = {}
	_item_labels = {}
	for i in _session.items.size():
		_items_box.add_child(_create_item_row(_session.items[i], i))
	_update_state()


func _create_item_row(item: Dictionary, index: int) -> VBoxContainer:
	var uid: int = item["uid"]
	var box: VBoxContainer = VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	var hbox: HBoxContainer = HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 8)
	box.add_child(hbox)

	var row: SpotifyTapButton = SpotifyTapButton.new()
	row.custom_minimum_size.y = ITEM_ROW_HEIGHT
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.tapped.connect(_toggle_expanded.bind(uid))
	hbox.add_child(row)
	var margin: MarginContainer = MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 8)
	margin.add_theme_constant_override("margin_right", 8)
	row.add_child(margin)
	var row_box: HBoxContainer = HBoxContainer.new()
	row_box.add_theme_constant_override("separation", 12)
	margin.add_child(row_box)

	var cover: TextureRect = TextureRect.new()
	cover.custom_minimum_size = Vector2(ITEM_COVER_SIZE, ITEM_COVER_SIZE)
	cover.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	cover.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	cover.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	row_box.add_child(cover)
	browser.image_cache.fetch_into(str(item.get("image", "")), cover)

	var text_box: VBoxContainer = VBoxContainer.new()
	text_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_box.alignment = BoxContainer.ALIGNMENT_CENTER
	text_box.add_theme_constant_override("separation", 0)
	row_box.add_child(text_box)
	var name_label: Label = SpotifyTapButton.create_label(_item_name(item), 18, 1.0)
	text_box.add_child(name_label)
	_item_labels[uid] = name_label
	text_box.add_child(SpotifyTapButton.create_label(_item_subtitle(item), 14, 0.6))
	SpotifyTapButton.pass_input_through(margin)

	var up_button: Button = _add_button(hbox, "Up", _session.move_item.bind(uid, -1))
	up_button.disabled = index == 0
	var down_button: Button = _add_button(hbox, "Down", _session.move_item.bind(uid, 1))
	down_button.disabled = index == _session.items.size() - 1
	var remove_button: Button = _add_button(hbox, "Remove", _session.remove_item.bind(uid))
	for button: Button in [up_button, down_button, remove_button]:
		button.size_flags_vertical = Control.SIZE_SHRINK_CENTER

	if _expanded.has(uid):
		var tracks_box: VBoxContainer = VBoxContainer.new()
		box.add_child(tracks_box)
		_fill_tracks(item, tracks_box)
	return box


func _item_name(item: Dictionary) -> String:
	if not str(item.get("name", "")).is_empty():
		return item["name"]
	return "Loading..." if item["loading"] else TYPE_NAMES.get(item["type"], "")


func _item_subtitle(item: Dictionary) -> String:
	var parts: PackedStringArray = [TYPE_NAMES.get(item["type"], "")]
	if item["type"] == "track" and not item["tracks"].is_empty():
		parts.append(SpotifyItems.artist_names(item["tracks"][0]))
	elif item["loading"]:
		parts.append("Loading songs...")
	else:
		var count: int = item["tracks"].size()
		var kept: int = count - item["removed"].size()
		if kept != count:
			parts.append("%d of %d songs" % [kept, count])
		else:
			parts.append("1 song" if count == 1 else "%d songs" % count)
	if not str(item.get("error", "")).is_empty():
		parts.append(item["error"])
	return " · ".join(parts)


func _fill_tracks(item: Dictionary, tracks_box: VBoxContainer) -> void:
	for child in tracks_box.get_children():
		tracks_box.remove_child(child)
		child.queue_free()
	var uid: int = item["uid"]
	var tracks: Array = item["tracks"]
	var shown: int = mini(_expanded[uid], tracks.size())
	for i in shown:
		var key: String = SpotifySession.entry_key(uid, i)
		var removed: bool = SpotifySession.is_track_removed(item, i)
		var row: SpotifyTrackRow = browser.create_track_row(
			tracks[i],
			i,
			true,
			Callable() if removed else _session.play_entry.bind(key),
			_removal_actions
		)
		if removed:
			row.modulate.a = 0.4
			_removed_keys[key] = true
		tracks_box.add_child(row)
		_rows[key] = row
		_keys_by_row[row] = key
	if shown < tracks.size():
		var more_button: Button = _add_button(
			tracks_box,
			"Show more",
			func() -> void:
				_expanded[uid] += SHOW_STEP
				_fill_tracks(item, tracks_box)
				_update_state()
		)
		more_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER


# Menu entries to take [param rows] out of the session or put them back, whichever applies to
# some of them.
func _removal_actions(rows: Array[SpotifyTrackRow]) -> Dictionary:
	var keys: Array[String] = []
	var any_removed: bool = false
	var any_kept: bool = false
	for row in rows:
		var key: String = _keys_by_row.get(row, "")
		if key.is_empty():
			continue
		keys.append(key)
		if _removed_keys.has(key):
			any_removed = true
		else:
			any_kept = true
	var songs: String = "" if keys.size() == 1 else " %d songs" % keys.size()
	var actions: Dictionary = {}
	if any_kept:
		actions["Remove%s from session" % songs] = _session.set_tracks_removed.bind(keys, true)
	if any_removed:
		actions["Add%s to session" % songs] = _session.set_tracks_removed.bind(keys, false)
	return actions


func _toggle_expanded(uid: int) -> void:
	if _expanded.has(uid):
		_expanded.erase(uid)
	else:
		_expanded[uid] = SHOW_STEP
	_rebuild_items()


func _update_state() -> void:
	var order: SpotifySessionOrder = _session.order
	var started: bool = order.is_started()
	_play_button.disabled = not _session.can_start()
	_clear_button.disabled = _session.is_empty()
	_status_label.text = _status_text()

	var current_key: String = str(order.current().get("key", ""))
	var pending: Dictionary = _session.get_pending_keys()
	for key: String in _rows:
		var row: SpotifyTrackRow = _rows[key]
		if not is_instance_valid(row):
			continue
		if key == current_key:
			# Green only while the session plays, otherwise something else may be playing
			row.set_status("Playing" if _session.running else "Last played", _session.running)
		elif pending.has(key):
			row.set_status("Queued", false)
		elif _removed_keys.has(key):
			row.set_status("Removed", false)
		else:
			row.set_status("", false)
	var current_uid: int = (
		int(current_key.get_slice(":", 0)) if started and _session.running else -1
	)
	for uid: int in _item_labels:
		var label: Label = _item_labels[uid]
		if uid == current_uid:
			label.add_theme_color_override("font_color", SpotifyTheme.ACCENT_COLOR)
		else:
			label.remove_theme_color_override("font_color")


func _status_text() -> String:
	if _session.is_empty():
		return 'Nothing in the session yet. Add albums, playlists or songs with "Add to session".'
	var pending: int = _session.order.pending_count()
	var queued: String = ""
	if pending > 0:
		queued = " %s in Spotify's queue." % ("1 song" if pending == 1 else "%d songs" % pending)
	return ("Playing." if _session.running else "Not playing.") + queued


# Asks for a second tap, a whole session is easy to lose by a stray tap
func _on_clear_button_pressed() -> void:
	if _clear_timer.is_stopped():
		_clear_button.text = "Tap again to clear"
		_clear_timer.start(CLEAR_CONFIRM_TIME)
		return
	_clear_timer.stop()
	_clear_button.text = "Clear"
	_session.clear()
