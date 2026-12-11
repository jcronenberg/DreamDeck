class_name SpotifyPlaylistView
extends SpotifyBrowserView
## A playlist and its tracks.

const PAGE_SIZE: int = 50

var _playlist_id: String
var _playlist_uri: String
var _header: SpotifyViewHeader = SpotifyViewHeader.new()
var _tracks_box: VBoxContainer = VBoxContainer.new()
var _tracks: Array[Dictionary] = []
# Position of the next entry in the playlist, counting entries that can't be shown, since
# playback offsets are positions
var _next_position: int = 0


func _init(playlist_id: String) -> void:
	_playlist_id = playlist_id
	_playlist_uri = "spotify:playlist:" + playlist_id


func _load_view() -> void:
	title = "Playlist"
	_header.visible = false
	content.add_child(_header)
	content.add_child(_tracks_box)
	show_message("Loading...")
	# Only the header fields, the items get paged separately
	api.send_request(
		"/playlists/%s?fields=id,name,uri,type,images,owner(display_name)" % _playlist_id,
		_on_playlist_response
	)
	request_pages("/playlists/%s/items?limit=%d" % [_playlist_id, PAGE_SIZE], _add_entries)


func _on_playlist_response(response_code: int, data: Variant) -> void:
	if response_code != HTTPClient.RESPONSE_OK or typeof(data) != TYPE_DICTIONARY:
		show_error(response_code, data)
		return
	title = str(data.get("name", "Playlist"))
	_header.set_item(data, "Playlist", browser.image_cache)
	_header.add_subtitle_text(SpotifyItems.describe(data))
	_header.add_action("Play", browser.play.bind(_playlist_uri))
	_header.add_action("Add to queue", _on_add_all_to_queue_pressed)
	_header.add_action("Add to session", browser.add_to_session.bind(data))
	_header.visible = true


func _add_entries(entries: Array) -> void:
	for entry: Variant in entries:
		var entry_position: int = _next_position
		_next_position += 1
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		# "track" is the older name of "item"
		var track: Variant = entry.get("item")
		if track == null:
			track = entry.get("track")
		if typeof(track) != TYPE_DICTIONARY:
			continue
		if entry.get("is_local", false):
			track["is_local"] = true

		var play: Callable = browser.play.bind(_playlist_uri, {"position": entry_position})
		_tracks_box.add_child(browser.create_track_row(track, entry_position, true, play))
		_tracks.append(track)


func _on_page_error(response_code: int, data: Variant) -> void:
	if (
		response_code in [HTTPClient.RESPONSE_FORBIDDEN, HTTPClient.RESPONSE_NOT_FOUND]
		and _tracks.is_empty()
	):
		show_message(
			"Spotify doesn't let apps list the songs of this playlist, it can still be played."
		)
		return
	show_error(response_code, data)


func _on_add_all_to_queue_pressed() -> void:
	browser.add_to_queue(_tracks)
