class_name SpotifyRecentlyPlayedView
extends SpotifyBrowserView
## The songs the user played most recently.

# Contexts that can be started at a given track
const OFFSET_CONTEXT_TYPES: Array[String] = ["album", "playlist"]

var _tracks_box: VBoxContainer = VBoxContainer.new()


func _load_view() -> void:
	title = "Recently played"
	content.add_child(_tracks_box)
	request_pages("/me/player/recently-played?limit=50", _add_entries)


func _add_entries(entries: Array) -> void:
	for entry: Variant in entries:
		if typeof(entry) != TYPE_DICTIONARY or typeof(entry.get("track")) != TYPE_DICTIONARY:
			continue
		var track: Dictionary = entry["track"]
		var uri: String = str(track.get("uri", ""))
		# Played again within what it was played from, if possible
		var context: Variant = entry.get("context")
		var play: Callable
		if typeof(context) == TYPE_DICTIONARY and context.get("type") in OFFSET_CONTEXT_TYPES:
			play = browser.play.bind(str(context.get("uri", "")), {"uri": uri})
		else:
			play = browser.play.bind("", {}, PackedStringArray([uri]))
		_tracks_box.add_child(
			browser.create_track_row(track, _tracks_box.get_child_count(), true, play)
		)
	if _tracks_box.get_child_count() == 0 and _next_page_url.is_empty():
		show_message("Nothing played recently")
