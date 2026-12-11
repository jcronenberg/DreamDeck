class_name SpotifyLikedSongsView
extends SpotifyBrowserView
## The user's Liked Songs.

const PAGE_SIZE: int = 50
# Cap for the list of songs played when the collection can't be played as a context
const MAX_FALLBACK_URIS: int = 100

var _header: SpotifyViewHeader = SpotifyViewHeader.new()
var _tracks_box: VBoxContainer = VBoxContainer.new()
var _tracks: Array[Dictionary] = []
# Empty until the user id is known
var _collection_uri: String = ""


func _load_view() -> void:
	title = "Liked Songs"
	_header.set_item({"name": "Liked Songs"}, "Playlist", browser.image_cache)
	_header.add_action("Play", _play_from.bind(0))
	_header.add_action("Add to session", browser.add_to_session.bind({"type": "collection"}))
	content.add_child(_header)
	content.add_child(_tracks_box)
	browser.fetch_user_id(_on_user_id_fetched)
	request_pages("/me/tracks?limit=%d" % PAGE_SIZE, _add_entries)


func _on_user_id_fetched(user_id: String) -> void:
	if not user_id.is_empty():
		_collection_uri = "spotify:user:%s:collection" % user_id


func _add_entries(entries: Array) -> void:
	var uris: PackedStringArray = []
	for entry: Variant in entries:
		if typeof(entry) != TYPE_DICTIONARY or typeof(entry.get("track")) != TYPE_DICTIONARY:
			continue
		var track: Dictionary = entry["track"]
		var index: int = _tracks.size()
		_tracks_box.add_child(browser.create_track_row(track, index, true, _play_from.bind(index)))
		_tracks.append(track)
		uris.append(str(track.get("uri", "")))
	browser.mark_liked(uris, true)
	if _tracks.is_empty() and _next_page_url.is_empty():
		show_message("No liked songs yet")


# Plays the Liked Songs from [param index]. Falls back to playing the loaded songs as a list if
# the collection can't be played as a context.
func _play_from(index: int) -> void:
	var fallback_uris: PackedStringArray = []
	for i in range(index, _tracks.size()):
		if fallback_uris.size() >= MAX_FALLBACK_URIS:
			break
		if SpotifyItems.is_playable(_tracks[i]):
			fallback_uris.append(str(_tracks[i].get("uri", "")))

	if _collection_uri.is_empty():
		if not fallback_uris.is_empty():
			browser.play("", {}, fallback_uris)
		return
	var offset: Dictionary = {}
	if index < _tracks.size():
		offset = {"uri": _tracks[index].get("uri", "")}
	browser.play(_collection_uri, offset, [], fallback_uris)
