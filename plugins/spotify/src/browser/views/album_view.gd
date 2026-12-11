class_name SpotifyAlbumView
extends SpotifyBrowserView
## An album and its tracks.

var _album_id: String
var _album_uri: String
var _header: SpotifyViewHeader = SpotifyViewHeader.new()
var _tracks_box: VBoxContainer = VBoxContainer.new()
var _tracks: Array[Dictionary] = []


func _init(album_id: String) -> void:
	_album_id = album_id
	_album_uri = "spotify:album:" + album_id


func _load_view() -> void:
	title = "Album"
	_header.visible = false
	content.add_child(_header)
	content.add_child(_tracks_box)
	show_message("Loading...")
	api.send_request("/albums/" + _album_id, _on_album_response)


func _on_album_response(response_code: int, data: Variant) -> void:
	if response_code != HTTPClient.RESPONSE_OK or typeof(data) != TYPE_DICTIONARY:
		show_error(response_code, data)
		return
	show_message("")
	title = str(data.get("name", "Album"))

	_header.set_item(data, str(data.get("album_type", "album")).capitalize(), browser.image_cache)
	for artist: Dictionary in data.get("artists", []):
		_header.add_subtitle_link(str(artist.get("name", "")), browser.open_item.bind(artist))
	_header.add_subtitle_text(SpotifyItems.release_year(data))
	_header.add_subtitle_text("%d songs" % int(data.get("total_tracks", 0)))
	_header.add_action("Play", browser.play.bind(_album_uri))
	_header.add_action("Add to queue", _on_add_all_to_queue_pressed)
	_header.add_action("Add to session", browser.add_to_session.bind(data))
	_header.visible = true

	handle_page(data.get("tracks"), _add_tracks)


func _add_tracks(tracks: Array) -> void:
	for track: Variant in tracks:
		if typeof(track) != TYPE_DICTIONARY:
			continue
		var play: Callable = browser.play.bind(_album_uri, {"uri": track.get("uri", "")})
		_tracks_box.add_child(browser.create_track_row(track, _tracks.size(), false, play))
		_tracks.append(track)


func _on_add_all_to_queue_pressed() -> void:
	browser.add_to_queue(_tracks)
