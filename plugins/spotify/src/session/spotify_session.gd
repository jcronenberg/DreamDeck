class_name SpotifySession
extends Node
## DreamDeck's own play queue: albums, playlists, Liked Songs and songs that play on Spotify one
## after another, following Spotify's shuffle and repeat settings.
##
## Spotify's queue plays each song once and can't be edited, so the session hands it only the
## next few songs ([member lookahead]) and follows along as they play. Spotify's shuffle decides
## the session's order, its repeat whether the session starts over; repeating a song is left to
## Spotify itself. Track changes come from
## Soloist while it's available, otherwise from polling the Web API. Owned by [SpotifyController],
## so it keeps going without a panel or the browser.

## Emitted when items got added, removed, moved or finished loading.
signal items_changed
## Emitted when running, the playing entry, the pending entries or Spotify's shuffle or repeat
## changed.
signal state_changed
## Emitted with a user facing message, e.g. when a command failed.
signal message(text: String)

const PAGE_SIZE: int = 50
const COVER_SIZE: int = 64
const POLL_INTERVAL: float = 5.0
# Polls this long after the playing track is expected to end
const END_POLL_DELAY: float = 0.5
# Spotify can still report the previous track for a moment after a play command
const COMMAND_GRACE_MS: int = 4000
const SAVE_DELAY: float = 1.0
const PLAYER_URL: String = "/me/player"
const QUEUE_URL: String = "/me/player/queue"

## {uid, type (album, playlist, collection or track), id, uri, name, image, tracks, removed,
## loading, error}. Tracks are reduced Web API track objects, removed holds the indices of those
## taken out of the session, which stay in tracks so the entry keys keep pointing at them.
var items: Array[Dictionary] = []
## Whether the session is playing, i.e. feeds Spotify's queue. Playing something else stops it.
var running: bool = false
## Spotify's repeat state as last seen: off, context or track.
var repeat: String = "off"
## How many songs are kept in Spotify's queue ahead of the playing one.
var lookahead: int = 1
var order: SpotifySessionOrder = SpotifySessionOrder.new()

var _controller: SpotifyController
var _path: String
var _command_api: SpotifyRequestQueue
# Separate, so loading a long playlist can't hold up commands or polls
var _load_api: SpotifyRequestQueue
var _poll_api: SpotifyRequestQueue
var _poll_timer: Timer = Timer.new()
var _save_timer: Timer = Timer.new()
var _save_pending: bool = false
var _next_uid: int = 1
# The playable tracks in list order as order entries, see SpotifySessionOrder
var _tracks: Array[Dictionary] = []
# {uid, uri} of a context item to start from once it loaded, see start_from_playing()
var _takeover: Dictionary = {}
var _grace_until_ticks: int = 0
# What Spotify reported playback as started from while the session's songs played. Something
# started elsewhere changes it, a song queued by hand keeps it.
var _session_context: String = ""
var _session_context_known: bool = false
var _soloist_was_available: bool = false
var _last_uri: String = ""
var _last_progress_ms: int = 0
var _last_duration_ms: int = 0


func setup(controller: SpotifyController, path: String) -> void:
	_controller = controller
	_path = path


func _ready() -> void:
	_command_api = _controller.create_request_queue()
	_load_api = _controller.create_request_queue()
	_poll_api = _controller.create_request_queue()
	for api in [_command_api, _load_api, _poll_api]:
		add_child(api)
	_poll_timer.one_shot = true
	_poll_timer.timeout.connect(_poll)
	add_child(_poll_timer)
	_save_timer.one_shot = true
	_save_timer.wait_time = SAVE_DELAY
	_save_timer.timeout.connect(_save_now)
	add_child(_save_timer)
	_controller.soloist_playback.track_started.connect(_on_soloist_track_started)
	_controller.soloist_playback.changed.connect(_on_soloist_changed)
	# E.g. shuffle toggled in the browser, without Soloist the session would only see it later
	_controller.playback_commanded.connect(_on_playback_commanded)
	_load()


func _exit_tree() -> void:
	if _save_pending:
		_save_now()


func is_empty() -> bool:
	return items.is_empty()


## Whether there's anything playable to start.
func can_start() -> bool:
	return not _tracks.is_empty()


## The key of the entry for track [param index] of item [param uid].
static func entry_key(uid: int, index: int) -> String:
	return "%d:%d" % [uid, index]


## Adds [param source] at the end: a Web API album, playlist or track object, or
## {"type": "collection"} for Liked Songs. Albums and playlists load their tracks first.
## Returns false if it can't be added or is already in.
func add(source: Dictionary) -> bool:
	if contains(source):
		message.emit("Already in the session")
		return false
	var item: Dictionary = _create_item(source)
	if item.is_empty():
		message.emit("This can't be added to the session")
		return false
	items.append(item)
	if item["loading"]:
		_load_item(item)
	_on_items_changed()
	return true


## Adds what's playing: the album, playlist or Liked Songs of [param context_uri], or only
## [param track] if [param context_uri] is empty. It goes first in the list, so items added just
## before follow it. With [param start] the session starts right away, continuing it from
## [param track] without interrupting it. Returns false if it can't be added.
func start_from_playing(context_uri: String, track: Dictionary, start: bool = true) -> bool:
	var source: Dictionary = track if context_uri.is_empty() else _context_source(context_uri)
	var item: Dictionary = _create_item(source)
	if item.is_empty():
		return false
	# Ahead of what got added along with it
	items.insert(0, item)
	var track_uri: String = str(track.get("uri", ""))
	if item["loading"]:
		if start:
			_takeover = {"uid": item["uid"], "uri": track_uri}
		_load_item(item)
		_on_items_changed()
	else:
		_on_items_changed()
		if start:
			_start_at(item, track_uri)
	return true


## Whether [method start_from_playing] can add the album, playlist or Liked Songs of
## [param context_uri].
static func is_context_supported(context_uri: String) -> bool:
	return not _context_source(context_uri).is_empty()


static func _context_source(context_uri: String) -> Dictionary:
	var parts: PackedStringArray = context_uri.split(":")
	if parts.size() == 3 and parts[1] in ["album", "playlist"]:
		return {"type": parts[1], "id": parts[2], "uri": context_uri}
	if context_uri.ends_with(":collection"):
		return {"type": "collection", "uri": context_uri}
	return {}


## Whether [param source] (see [method add]) is in the session as an item of its own. A song
## that's only part of an added album or playlist doesn't count.
func contains(source: Dictionary) -> bool:
	var type: String = str(source.get("type", ""))
	for item in items:
		if item["type"] != type:
			continue
		match type:
			"collection":
				return true
			"track":
				if item["uri"] == str(source.get("uri", "")):
					return true
			_:
				if item["id"] == str(source.get("id", "")):
					return true
	return false


func remove_item(uid: int) -> void:
	var index: int = _find_item_index(uid)
	if index < 0:
		return
	items.remove_at(index)
	if items.is_empty():
		# Nothing left to play, so it starts over like a new session
		clear()
		return
	if _takeover.get("uid") == uid:
		_takeover = {}
	_on_items_changed()


## Takes the tracks of entry [param keys] (see [method entry_key]) out of the session, or with
## [param removed] false puts them back. Items left without songs get removed.
func set_tracks_removed(keys: Array[String], removed: bool) -> void:
	var changed: Dictionary = {}
	for key in keys:
		var uid: int = int(key.get_slice(":", 0))
		var index: int = int(key.get_slice(":", 1))
		var item: Dictionary = _find_item(uid)
		if item.is_empty() or index < 0 or index >= item["tracks"].size():
			continue
		if removed == item["removed"].has(index):
			continue
		if removed:
			item["removed"].append(index)
		else:
			item["removed"].erase(index)
		changed[uid] = true
	if changed.is_empty():
		return
	for i in range(items.size() - 1, -1, -1):
		var item: Dictionary = items[i]
		if changed.has(item["uid"]) and item["removed"].size() >= item["tracks"].size():
			items.remove_at(i)
			if _takeover.get("uid") == item["uid"]:
				_takeover = {}
	if items.is_empty():
		# Nothing left to play, so it starts over like a new session
		clear()
		return
	_on_items_changed()


## Whether track [param index] of [param item] got taken out, see [method set_tracks_removed].
static func is_track_removed(item: Dictionary, index: int) -> bool:
	return item["removed"].has(index)


## Moves an item [param offset] places up (negative) or down the list.
func move_item(uid: int, offset: int) -> void:
	var index: int = _find_item_index(uid)
	var new_index: int = clampi(index + offset, 0, items.size() - 1)
	if index < 0 or new_index == index:
		return
	var item: Dictionary = items[index]
	items.remove_at(index)
	items.insert(new_index, item)
	_on_items_changed()


## Empties the session. Songs already in Spotify's queue still play once.
func clear() -> void:
	items = []
	var shuffled: bool = order.shuffle
	order = SpotifySessionOrder.new()
	order.shuffle = shuffled
	order.repeat = repeat != "off"
	running = false
	_takeover = {}
	_load_api.clear()
	_on_items_changed()


## Plays the session from its start: its first track, or a random one when Spotify shuffles.
func play() -> void:
	if not can_start():
		return
	var soloist: SoloistPlayback = _controller.soloist_playback
	if soloist.available:
		apply_spotify_options(soloist.shuffle, soloist.repeat)
		_play_from_start()
	else:
		# The shuffle setting decides the first track
		_poll_api.send_request(PLAYER_URL, _on_state_before_play_response)


## Takes over Spotify's shuffle (the order of the songs not queued yet) and repeat (whether the
## session starts over at its end) settings.
func apply_spotify_options(shuffle: bool, repeat_state: String) -> void:
	var changed: bool = false
	if repeat_state != repeat:
		repeat = repeat_state
		order.repeat = repeat != "off"
		changed = true
	if shuffle != order.shuffle:
		order.shuffle = shuffle
		if order.is_started():
			order.rebuild(_tracks)
		changed = true
	if changed:
		_fill()
		_on_state_changed()


## Plays the track of entry [param key] (see [method entry_key]) now and continues the session
## from it: in list order after it, or with the other tracks shuffled.
func play_entry(key: String) -> void:
	var playable: bool = false
	for track in _tracks:
		if track["key"] == key:
			playable = true
			break
	if not playable:
		return
	if order.has_pending() and order.entries[order.position + 1]["key"] == key:
		# Already next in Spotify's queue, starting it directly would play it twice
		running = true
		_session_context_known = false
		_grace_until_ticks = Time.get_ticks_msec() + COMMAND_GRACE_MS
		if not _controller.soloist_playback.send("skip_next"):
			_command_api.send_player_request("/me/player/next", Callable(), HTTPClient.METHOD_POST)
		_on_state_changed()
		return
	if running:
		# What the session queued plays next anyway, so it counts as queued for the new order
		var queued: Array[Dictionary] = order.entries.slice(order.position + 1, order.fed_until + 1)
		order.jump(_tracks, key, queued)
	else:
		order.restart(_tracks, key)
	_play_current()


## Stops feeding Spotify, e.g. because something else got played. Songs already in its queue
## still play once.
func stop() -> void:
	if not running:
		return
	running = false
	_on_state_changed()


## Entry keys of the pending entries: queued in Spotify, not played yet.
func get_pending_keys() -> Dictionary:
	var keys: Dictionary = {}
	for i in range(order.position + 1, order.fed_until + 1):
		keys[order.entries[i]["key"]] = true
	return keys


func set_lookahead(value: int) -> void:
	lookahead = maxi(value, 1)
	_fill()


func _create_item(source: Dictionary) -> Dictionary:
	var type: String = str(source.get("type", ""))
	var item: Dictionary = {
		"uid": _next_uid,
		"type": type,
		"id": str(source.get("id", "")),
		"uri": str(source.get("uri", "")),
		"name": str(source.get("name", "")),
		"image": SpotifyItems.cover_url(source, COVER_SIZE),
		"tracks": [],
		"removed": [],
		"loading": true,
		"error": "",
	}
	match type:
		"track":
			if not SpotifyItems.is_playable(source) or item["uri"].is_empty():
				return {}
			item["tracks"] = [_reduce_track(source)]
			item["loading"] = false
		"collection":
			item["name"] = "Liked Songs"
		"album", "playlist":
			if item["id"].is_empty():
				return {}
		_:
			return {}
	_next_uid += 1
	return item


func _find_item_index(uid: int) -> int:
	for i in items.size():
		if items[i]["uid"] == uid:
			return i
	return -1


func _find_item(uid: int) -> Dictionary:
	var index: int = _find_item_index(uid)
	return items[index] if index >= 0 else {}


func _load_item(item: Dictionary) -> void:
	item["loading"] = true
	item["error"] = ""
	item["tracks"] = []
	item["removed"] = []
	var uid: int = item["uid"]
	match item["type"]:
		"album":
			_load_api.send_request("/albums/" + item["id"], _on_album_response.bind(uid))
		"playlist":
			_load_api.send_request(
				"/playlists/%s?fields=name,uri,images" % item["id"], _on_playlist_response.bind(uid)
			)
			_load_api.send_request(
				"/playlists/%s/items?limit=%d" % [item["id"], PAGE_SIZE],
				_on_page_response.bind(uid)
			)
		"collection":
			_load_api.send_request("/me/tracks?limit=%d" % PAGE_SIZE, _on_page_response.bind(uid))


func _on_album_response(response_code: int, data: Variant, uid: int) -> void:
	var item: Dictionary = _find_item(uid)
	if item.is_empty():
		return
	if response_code != HTTPClient.RESPONSE_OK or typeof(data) != TYPE_DICTIONARY:
		_finish_loading(item, SpotifyRequestQueue.error_text(response_code, data))
		return
	item["name"] = str(data.get("name", ""))
	item["uri"] = str(data.get("uri", item["uri"]))
	item["image"] = SpotifyItems.cover_url(data, COVER_SIZE)
	_on_page_response(HTTPClient.RESPONSE_OK, data.get("tracks"), uid, data)


func _on_playlist_response(response_code: int, data: Variant, uid: int) -> void:
	var item: Dictionary = _find_item(uid)
	if item.is_empty() or response_code != HTTPClient.RESPONSE_OK:
		return
	if typeof(data) == TYPE_DICTIONARY:
		item["name"] = str(data.get("name", item["name"]))
		item["image"] = SpotifyItems.cover_url(data, COVER_SIZE)
		items_changed.emit()


# Handles a page of an item's tracks and requests the next one. [param album] is the album the
# page's tracks belong to, album track pages leave it out.
func _on_page_response(response_code: int, data: Variant, uid: int, album: Dictionary = {}) -> void:
	var item: Dictionary = _find_item(uid)
	if item.is_empty():
		return
	if response_code != HTTPClient.RESPONSE_OK or typeof(data) != TYPE_DICTIONARY:
		var error: String = SpotifyRequestQueue.error_text(response_code, data)
		if (
			item["type"] == "playlist"
			and response_code in [HTTPClient.RESPONSE_FORBIDDEN, HTTPClient.RESPONSE_NOT_FOUND]
		):
			error = "Spotify doesn't let apps list the songs of this playlist."
		_finish_loading(item, error)
		return

	for entry: Variant in data.get("items", []):
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var track: Variant = entry
		if item["type"] != "album":
			# "track" is the older name of a playlist entry's "item"
			track = entry.get("item") if entry.get("item") != null else entry.get("track")
		if typeof(track) != TYPE_DICTIONARY:
			continue
		if entry.get("is_local", false):
			track["is_local"] = true
		item["tracks"].append(_reduce_track(track, album))

	var next_url: Variant = data.get("next")
	if next_url != null and not str(next_url).is_empty():
		_load_api.send_request(str(next_url), _on_page_response.bind(uid, album))
	else:
		_finish_loading(item, "")


func _finish_loading(item: Dictionary, error: String) -> void:
	item["loading"] = false
	item["error"] = error
	if not error.is_empty():
		message.emit("%s: %s" % [item["name"] if item["name"] else "Session", error])
	_on_items_changed()
	if _takeover.get("uid") == item["uid"]:
		var track_uri: String = _takeover["uri"]
		_takeover = {}
		_start_at(item, track_uri)


# Starts the session at the playing [param track_uri] in [param item], see start_from_playing().
func _start_at(item: Dictionary, track_uri: String) -> void:
	for i in item["tracks"].size():
		if item["tracks"][i]["uri"] == track_uri:
			order.restart(_tracks, entry_key(item["uid"], i))
			running = true
			_session_context_known = false
			_fill()
			_on_state_changed()
			return
	message.emit("The playing song isn't in %s, press Play to start the session" % item["name"])


# Keeps only what the session and its view need, saved sessions can get long.
func _reduce_track(track: Dictionary, album: Dictionary = {}) -> Dictionary:
	var track_album: Variant = track.get("album")
	if typeof(track_album) != TYPE_DICTIONARY:
		track_album = album
	var artists: Array[Dictionary] = []
	for artist: Variant in track.get("artists", []):
		if typeof(artist) == TYPE_DICTIONARY:
			artists.append(
				{
					"id": str(artist.get("id", "")),
					"name": str(artist.get("name", "")),
					"type": "artist"
				}
			)
	var cover_url: String = SpotifyItems.image_url(track_album.get("images"), COVER_SIZE)
	return {
		"uri": str(track.get("uri", "")),
		"name": str(track.get("name", "")),
		"duration_ms": int(track.get("duration_ms", 0)),
		"artists": artists,
		"album":
		{
			"id": str(track_album.get("id", "")),
			"name": str(track_album.get("name", "")),
			"type": "album",
			"images": [{"url": cover_url}] if not cover_url.is_empty() else [],
		},
		"is_local": bool(track.get("is_local", false)),
		"is_playable": SpotifyItems.is_playable(track),
	}


# [param rebuild] is false only for a loaded session, which keeps its saved order.
func _on_items_changed(rebuild: bool = true) -> void:
	_tracks = []
	for item in items:
		if item["loading"]:
			continue
		for i in item["tracks"].size():
			var track: Dictionary = item["tracks"][i]
			if item["removed"].has(i):
				continue
			if SpotifyItems.is_playable(track) and not str(track["uri"]).is_empty():
				_tracks.append({"key": entry_key(item["uid"], i), "uri": track["uri"]})
	if rebuild and order.is_started():
		order.rebuild(_tracks)
	items_changed.emit()
	_fill()
	_on_state_changed()


func _on_state_changed() -> void:
	_update_polling()
	_save_pending = true
	_save_timer.start()
	state_changed.emit()


func _on_state_before_play_response(response_code: int, data: Variant) -> void:
	if response_code == HTTPClient.RESPONSE_OK and typeof(data) == TYPE_DICTIONARY:
		_apply_player_options(data)
	if can_start():
		_play_from_start()


func _play_from_start() -> void:
	order.restart(_tracks)
	_play_current()


# Applies the shuffle and repeat state of a /me/player response.
func _apply_player_options(data: Dictionary) -> void:
	apply_spotify_options(
		bool(data.get("shuffle_state", order.shuffle)), str(data.get("repeat_state", repeat))
	)


func _play_current(with_context: bool = true) -> void:
	running = true
	_session_context_known = false
	_grace_until_ticks = Time.get_ticks_msec() + COMMAND_GRACE_MS
	var uri: String = order.current()["uri"]
	var context_uri: String = _context_of(order.current()["key"]) if with_context else ""
	var body: Dictionary = {"uris": [uri]}
	if not context_uri.is_empty():
		body = {"context_uri": context_uri, "offset": {"uri": uri}}
	_command_api.send_player_request(
		"/me/player/play",
		_on_play_response.bind(not context_uri.is_empty()),
		HTTPClient.METHOD_PUT,
		JSON.stringify(body)
	)
	_fill()
	_on_state_changed()


# The album or playlist to play the entry of [param key] in. A plain song list becomes a
# spotify:webapi: context, which Soloist can't take over when playback gets transferred to it.
func _context_of(key: String) -> String:
	var item: Dictionary = _find_item(int(key.get_slice(":", 0)))
	var index: int = int(key.get_slice(":", 1))
	if item.is_empty() or index >= item["tracks"].size():
		return ""
	if item["type"] in ["album", "playlist"] and not str(item["uri"]).is_empty():
		return item["uri"]
	var album_id: String = str(item["tracks"][index].get("album", {}).get("id", ""))
	return "" if album_id.is_empty() else "spotify:album:" + album_id


# Queues songs in Spotify until lookahead are pending.
func _fill() -> void:
	if not running or not order.is_started():
		return
	var fed: bool = false
	while order.pending_count() < lookahead:
		var entry: Dictionary = order.feed_next(_tracks)
		if entry.is_empty():
			break
		fed = true
		_command_api.send_player_request(
			"/me/player/queue?uri=" + str(entry["uri"]).uri_encode(),
			_on_queue_response.bind(order.fed_until + order.dropped),
			HTTPClient.METHOD_POST
		)
	if fed:
		_on_state_changed()


func _on_play_response(response_code: int, data: Variant, with_context: bool) -> void:
	if response_code >= 200 and response_code < 300:
		_controller.playback_commanded.emit()
		return
	# The songs queued after it would play without the session's first one
	_command_api.clear()
	order.fed_until = order.position
	if with_context:
		# E.g. the song isn't found in its context, then it plays on its own
		_play_current(false)
		return
	_fail(SpotifyRequestQueue.error_text(response_code, data))


func _on_queue_response(response_code: int, data: Variant, index: int) -> void:
	if response_code >= 200 and response_code < 300:
		return
	_command_api.clear()
	order.unfeed(index)
	_fail(SpotifyRequestQueue.error_text(response_code, data))


func _fail(error: String) -> void:
	running = false
	message.emit("Session stopped: " + error)
	_on_state_changed()


func _is_tracking() -> bool:
	return order.is_started() and (running or order.has_pending())


func _on_soloist_changed() -> void:
	var soloist: SoloistPlayback = _controller.soloist_playback
	if soloist.available and not _soloist_was_available:
		# Soloist may replay an old state for a moment after connecting
		_grace_until_ticks = Time.get_ticks_msec() + COMMAND_GRACE_MS
	_soloist_was_available = soloist.available
	if soloist.available:
		apply_spotify_options(soloist.shuffle, soloist.repeat)
		_check_context(soloist.context_uri, str(soloist.item.get("uri", "")))
	_update_polling()


# Stops the session once something else got started, e.g. from another Spotify app. Songs
# played in between from Spotify's queue keep the context, those don't stop it.
func _check_context(context_uri: String, item_uri: String) -> void:
	if not running or item_uri.is_empty():
		return
	if order.find_playing(item_uri) >= 0:
		_session_context = context_uri
		_session_context_known = true
		return
	if (
		not _session_context_known
		or context_uri == _session_context
		or Time.get_ticks_msec() < _grace_until_ticks
	):
		return
	stop()


func _on_playback_commanded() -> void:
	if _is_tracking() and not _controller.soloist_playback.available:
		_poll_timer.start(SpotifyController.COMMAND_SETTLE_DELAY)


func _on_soloist_track_started() -> void:
	_on_track_started(str(_controller.soloist_playback.item.get("uri", "")))


func _on_track_started(uri: String) -> void:
	if not _is_tracking() or uri.is_empty():
		return
	# Spotify's repeat loops the playing song
	if repeat == "track" and uri == order.current().get("uri"):
		return
	var index: int = order.find_playing(uri)
	if index >= 0:
		if index != order.position:
			order.position = index
			_fill()
			_on_state_changed()
		return

	if Time.get_ticks_msec() < _grace_until_ticks or not running:
		return
	if order.has_pending():
		# Usually played in between, e.g. queued by hand, and the session's songs follow
		if not _poll_api.is_pending(QUEUE_URL):
			_poll_api.send_request(QUEUE_URL, _on_queue_check_response)
		return
	# Nothing of the session left in Spotify's queue, so something else plays
	stop()


func _on_queue_check_response(response_code: int, data: Variant) -> void:
	if (
		response_code != HTTPClient.RESPONSE_OK
		or typeof(data) != TYPE_DICTIONARY
		or not running
		or not order.has_pending()
	):
		return
	var queued: Dictionary = {}
	for track: Variant in data.get("queue", []):
		if typeof(track) == TYPE_DICTIONARY:
			queued[str(track.get("uri", ""))] = true
	for i in range(order.position + 1, order.fed_until + 1):
		if queued.has(order.entries[i]["uri"]):
			return
	# Spotify dropped them, the session can't continue where it was
	order.fed_until = order.position
	stop()


# Polls the Web API for track changes while Soloist doesn't report them.
func _update_polling() -> void:
	var poll: bool = _is_tracking() and not _controller.soloist_playback.available
	if not poll:
		_poll_timer.stop()
		_last_uri = ""
	elif _poll_timer.is_stopped() and not _poll_api.is_pending(PLAYER_URL):
		_poll()


func _poll() -> void:
	if not _poll_api.is_pending(PLAYER_URL):
		_poll_api.send_request(PLAYER_URL, _on_poll_response)


func _on_poll_response(response_code: int, data: Variant) -> void:
	var next_poll: float = POLL_INTERVAL
	if response_code == HTTPClient.RESPONSE_OK and typeof(data) == TYPE_DICTIONARY:
		_apply_player_options(data)
	if (
		response_code == HTTPClient.RESPONSE_OK
		and typeof(data) == TYPE_DICTIONARY
		and typeof(data.get("item")) == TYPE_DICTIONARY
	):
		var uri: String = str(data["item"].get("uri", ""))
		var progress_ms: int = int(data.get("progress_ms", 0))
		var duration_ms: int = int(data["item"].get("duration_ms", 0))
		# The same song again shows as its progress jumping back from its end
		var restarted: bool = (
			uri == _last_uri
			and progress_ms + 5000 < _last_progress_ms
			and _last_progress_ms > _last_duration_ms - 15000
		)
		if uri != _last_uri or restarted:
			_last_uri = uri
			_on_track_started(uri)
		var context: Variant = data.get("context")
		_check_context(
			str(context.get("uri", "")) if typeof(context) == TYPE_DICTIONARY else "", uri
		)
		_last_progress_ms = progress_ms
		_last_duration_ms = duration_ms
		if data.get("is_playing", false):
			var seconds_left: float = (duration_ms - progress_ms) / 1000.0
			next_poll = clampf(seconds_left + END_POLL_DELAY, END_POLL_DELAY, POLL_INTERVAL)
	if _is_tracking() and not _controller.soloist_playback.available:
		_poll_timer.start(next_poll)


func _save_now() -> void:
	_save_timer.stop()
	_save_pending = false
	var data: Dictionary = {
		"items": items,
		"running": running,
		"repeat": repeat,
		"next_uid": _next_uid,
		"order": order.to_dict(),
	}
	if not ConfLib.save_config(_path, data):
		push_error("Spotify: Failed to save the session to %s" % _path)


func _load() -> void:
	if not FileAccess.file_exists(_path):
		return
	var data: Variant = ConfLib.load_config(_path)
	if typeof(data) != TYPE_DICTIONARY:
		return
	_next_uid = int(data.get("next_uid", 1))
	items = []
	for item: Variant in data.get("items", []):
		if typeof(item) != TYPE_DICTIONARY or not item.has("uid"):
			continue
		# JSON numbers come back as floats
		item["uid"] = int(item["uid"])
		_next_uid = maxi(_next_uid, item["uid"] + 1)
		for track: Dictionary in item.get("tracks", []):
			track["duration_ms"] = int(track.get("duration_ms", 0))
		var removed: Array = []
		for index: Variant in item.get("removed", []):
			removed.append(int(index))
		item["removed"] = removed
		items.append(item)
	repeat = str(data.get("repeat", "off"))
	var order_data: Variant = data.get("order")
	if typeof(order_data) == TYPE_DICTIONARY:
		order.load_dict(order_data)
	running = bool(data.get("running", false)) and order.is_started()
	for item in items:
		# Unfinished when DreamDeck closed
		if item.get("loading", false):
			_load_item(item)
	_on_items_changed(false)
