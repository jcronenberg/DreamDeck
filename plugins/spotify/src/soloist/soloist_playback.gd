class_name SoloistPlayback
extends Node
## The account's playback as Soloist pushes it.
##
## Soloist reports the playback of whichever device plays, but only describes the songs it
## already knows: while another device plays, a song new to it comes without name, artists or
## cover. So views use this only while [method describes_playback], and poll the Web API
## otherwise. Its controls work on any device, except the volume, which is only Soloist's own.
## Tracks are converted to the Web API's track objects, so the same display code handles both.

## Emitted whenever the state changed, including [member available] and [method is_active].
signal changed
## Emitted when [member upcoming] changed.
signal queue_changed
## Emitted when a track started playing, including the same track again, after [signal changed].
signal track_started

## How many upcoming tracks [method request_queue] asks for. Soloist's own queue broadcasts are
## capped at 10.
const QUEUE_LIMIT: int = 50
# Pixel widths of Soloist's cover sizes, for picking one like the Web API's images
const COVER_WIDTHS: Dictionary = {"small": 64, "default": 300, "large": 640, "xlarge": 1000}
# Soloist confirms taking over within about a second, a later one wasn't from activate()
const ACTIVATE_TIMEOUT_MS: int = 5000

## Whether Soloist is paired and reported a playback state, only then the rest is meaningful.
var available: bool = false
## idle, playing, paused or buffering.
var status: String = "idle"
## The current track as a Web API track object, empty if nothing plays.
var item: Dictionary = {}
## Uri of what playback was started from: an album, playlist, a song played on its own, etc.
## A song played from the queue keeps the context it was queued during.
var context_uri: String = ""
var shuffle: bool = false
## off, context or track, like the Web API's repeat_state.
var repeat: String = "off"
## Soloist's own volume, 0 to 100.
var volume: int = 0
## Upcoming tracks as Web API track objects.
var upcoming: Array[Dictionary] = []

var _socket: SoloistSocket
var _actions: Dictionary = {}
var _position_ms: int = 0
# Unix time in ms the position was measured at
var _position_timestamp_ms: float = 0.0
var _position_speed: float = 0.0
# Until when taking over should start playing, see activate()
var _play_on_active_until_ticks: int = 0


func _init(socket: SoloistSocket) -> void:
	_socket = socket


func _ready() -> void:
	_socket.message_received.connect(_on_message_received)
	_socket.auth_state_changed.connect(_on_auth_state_changed)
	_socket.connection_changed.connect(_on_auth_state_changed)


func is_playing() -> bool:
	return status in ["playing", "buffering"]


## Whether Soloist itself is the device playing.
func is_active() -> bool:
	return available and _socket.is_active


## Whether views can show this state rather than polling the Web API: Soloist is the device
## playing and knows the current song. It may still hold a song without details from while
## another device played.
func describes_playback() -> bool:
	return is_active() and (item.is_empty() or not str(item.get("name", "")).is_empty())


## The current position, advanced from the last measurement.
func get_position_ms() -> int:
	var elapsed: float = Time.get_unix_time_from_system() * 1000.0 - _position_timestamp_ms
	var position: int = _position_ms + int(maxf(elapsed, 0.0) * _position_speed)
	return clampi(position, 0, int(item.get("duration_ms", position)))


## How fast the position advances, 0 while paused or buffering.
func get_position_speed() -> float:
	return _position_speed


## Whether Spotify currently allows [param action], e.g. skip_next or seek.
func can(action: String) -> bool:
	return _actions.has(action)


## Sends a command, see [method SoloistSocket.send_command]. Returns false if it couldn't be sent.
func send(command: String, parameters: Dictionary = {}) -> bool:
	return available and _socket.send_command(command, parameters)


## Makes Soloist the device playing, without the Web API's transfer delay. It takes over paused,
## so with [param play] it gets resumed once it did. Returns false if it couldn't be sent.
func activate(play: bool) -> bool:
	if not send("activate"):
		return false
	_play_on_active_until_ticks = Time.get_ticks_msec() + ACTIVATE_TIMEOUT_MS if play else 0
	return true


## Sets the repeat mode (off, context or track), which takes two commands.
func send_repeat(mode: String) -> bool:
	# Turning one off first, so both are never on at once
	if mode == "track":
		return (
			send("set_repeat_context", {"enabled": false})
			and send("set_repeat_track", {"enabled": true})
		)
	return (
		send("set_repeat_track", {"enabled": false})
		and send("set_repeat_context", {"enabled": mode == "context"})
	)


## Asks for up to [constant QUEUE_LIMIT] upcoming tracks, [signal queue_changed] follows.
func request_queue() -> void:
	send("get_queue", {"limit": QUEUE_LIMIT})


## Converts a Soloist entity of a track to a Web API track object.
static func to_track(entity: Dictionary) -> Dictionary:
	var decorations: Dictionary = entity.get("decorations", {})
	var track: Dictionary = _to_object(entity)
	track["duration_ms"] = int(decorations.get("playback", {}).get("duration_ms", 0))

	var album: Dictionary = _to_object(decorations.get("parent", {}).get("entity", {}))
	var images: Array[Dictionary] = []
	var seen_urls: Dictionary = {}
	for cover: Dictionary in decorations.get("visual_identity", {}).get("cover", []):
		var url: String = str(cover.get("url", ""))
		var width: int = COVER_WIDTHS.get(cover.get("size"), 0)
		# xlarge can be the same image as large
		if url.is_empty() or seen_urls.has(url):
			continue
		seen_urls[url] = true
		images.append({"url": url, "width": width, "height": width})
	# Largest first, like the Web API
	images.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["width"] > b["width"])
	album["images"] = images
	track["album"] = album

	var artists: Array[Dictionary] = []
	for creator: Dictionary in decorations.get("creators", []):
		artists.append(_to_object(creator.get("entity", {})))
	track["artists"] = artists
	return track


# The fields every Web API object has: uri, id, type and name.
static func _to_object(entity: Dictionary) -> Dictionary:
	var uri: String = str(entity.get("uri", ""))
	return {
		"uri": uri,
		"id": uri.get_slice(":", 2),
		"type": str(entity.get("entity_type", "")),
		"name": str(entity.get("decorations", {}).get("identity", {}).get("name", "")),
	}


func _on_auth_state_changed() -> void:
	if _socket.is_open() and _socket.logged_in:
		# Soloist only sends its state on connect, not when it gets paired later
		if not available:
			_request_state()
		else:
			if is_active() and _play_on_active_until_ticks > 0:
				if Time.get_ticks_msec() < _play_on_active_until_ticks:
					send("play")
				_play_on_active_until_ticks = 0
			# is_active() may have changed
			changed.emit()
		return
	_play_on_active_until_ticks = 0
	if available:
		available = false
		upcoming = []
		changed.emit()
		queue_changed.emit()


func _request_state() -> void:
	if _socket.send_command("get_state"):
		_socket.send_command("get_queue", {"limit": QUEUE_LIMIT})


func _on_message_received(message: Dictionary) -> void:
	match message.get("type", ""):
		"playback_state":
			available = true
			status = str(message.get("status", "idle"))
			_set_item(message.get("item"))
			_set_context(message.get("context"))
			_set_position(message.get("position"))
			_set_options(message.get("options"))
			volume = int(message.get("volume", volume))
			var actions: Variant = message.get("available_actions")
			_actions = actions if typeof(actions) == TYPE_DICTIONARY else {}
		"track_changed":
			_set_item(message.get("item"))
			# The new track's position_sync follows, until then it's at its start
			_position_ms = 0
			_position_timestamp_ms = Time.get_unix_time_from_system() * 1000.0
		"playback_changed":
			status = str(message.get("status", status))
		"context_changed":
			# Follows the track change when something else got started
			_set_context(message.get("context"))
		"position_sync":
			_set_position(message.get("position"))
		"options_changed":
			_set_options(message.get("options"))
		"volume_changed":
			volume = int(message.get("volume", volume))
		"queue_changed":
			upcoming = []
			for entry: Variant in message.get("upcoming", []):
				var entity: Variant = (
					entry.get("item") if typeof(entry) == TYPE_DICTIONARY else null
				)
				if typeof(entity) == TYPE_DICTIONARY:
					upcoming.append(to_track(entity))
			if available:
				queue_changed.emit()
			return
		_:
			return
	if available:
		changed.emit()
		if message.get("type") == "track_changed":
			track_started.emit()


func _set_item(entity: Variant) -> void:
	item = to_track(entity) if typeof(entity) == TYPE_DICTIONARY else {}


func _set_context(context: Variant) -> void:
	context_uri = str(context.get("uri", "")) if typeof(context) == TYPE_DICTIONARY else ""


func _set_position(position: Variant) -> void:
	if typeof(position) != TYPE_DICTIONARY:
		return
	_position_ms = int(position.get("position_ms", 0))
	_position_timestamp_ms = float(position.get("timestamp_ms", 0))
	_position_speed = float(position.get("speed", 0))


func _set_options(options: Variant) -> void:
	if typeof(options) != TYPE_DICTIONARY:
		return
	shuffle = bool(options.get("shuffle", shuffle))
	repeat = str(options.get("repeat", repeat))
