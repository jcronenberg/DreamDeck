class_name SoloistSocket
extends Node
## A client for Soloist's WebSocket API. Keeps reconnecting while a url is set.

## Emitted when the connection opened or closed.
signal connection_changed
## Emitted when [member logged_in], [member is_active] or [member device_name] changed.
signal auth_state_changed
## Emitted for every event Soloist sends.
signal message_received(message: Dictionary)

const RECONNECT_DELAY: float = 1.0
# Queue snapshots can be large
const INBOUND_BUFFER_SIZE: int = 1 << 20

## Whether a Spotify account is connected to Soloist, i.e. it got paired.
var logged_in: bool = false
## Whether Soloist is the active Spotify Connect device.
var is_active: bool = false
var device_name: String = ""
## Whether an [code]auth_state[/code] arrived since connecting, before that the fields above are
## just defaults.
var auth_known: bool = false

var _url: String = ""
var _peer: WebSocketPeer = null
var _open: bool = false
var _reconnect_timer: Timer = Timer.new()


func _ready() -> void:
	set_process(false)
	_reconnect_timer.one_shot = true
	_reconnect_timer.timeout.connect(_open_peer)
	add_child(_reconnect_timer)


## Connects to [param url], replacing the current connection.
func connect_to(url: String) -> void:
	if url == _url and _peer:
		return
	close()
	_url = url
	_open_peer()


func close() -> void:
	_url = ""
	_reconnect_timer.stop()
	if _peer:
		_peer.close()
		_peer = null
	set_process(false)
	_on_closed()


func is_open() -> bool:
	return _open


## Sends a command, with its parameters at the top level as the API expects. Returns false if not
## connected.
func send_command(command: String, parameters: Dictionary = {}) -> bool:
	if not _open:
		return false
	var message: Dictionary = parameters.duplicate()
	message["type"] = "command"
	message["command"] = command
	return _peer.send_text(JSON.stringify(message)) == OK


func _process(_delta: float) -> void:
	_peer.poll()
	match _peer.get_ready_state():
		WebSocketPeer.STATE_OPEN:
			if not _open:
				_open = true
				connection_changed.emit()
			while _peer and _peer.get_available_packet_count() > 0:
				_handle_message(_peer.get_packet().get_string_from_utf8())
		WebSocketPeer.STATE_CLOSED:
			_peer = null
			set_process(false)
			_on_closed()
			if not _url.is_empty():
				_reconnect_timer.start(RECONNECT_DELAY)


func _open_peer() -> void:
	if _url.is_empty():
		return
	_peer = WebSocketPeer.new()
	_peer.inbound_buffer_size = INBOUND_BUFFER_SIZE
	var error: Error = _peer.connect_to_url(_url)
	if error != OK:
		SoloistProcess.debug_log("Couldn't connect to %s: %s" % [_url, error_string(error)])
		_peer = null
		_reconnect_timer.start(RECONNECT_DELAY)
		return
	set_process(true)


func _on_closed() -> void:
	var had_auth: bool = auth_known
	auth_known = false
	logged_in = false
	is_active = false
	if _open:
		_open = false
		connection_changed.emit()
	if had_auth:
		auth_state_changed.emit()


func _handle_message(text: String) -> void:
	var message: Variant = JSON.parse_string(text)
	if typeof(message) != TYPE_DICTIONARY:
		SoloistProcess.debug_log("Unexpected WebSocket message: %s" % text.left(200))
		return

	match message.get("type", ""):
		"auth_state":
			auth_known = true
			logged_in = message.get("logged_in", false)
			is_active = message.get("is_active", false)
			device_name = message.get("device_name", device_name)
			auth_state_changed.emit()
		"device_changed":
			is_active = message.get("is_active", is_active)
			device_name = message.get("device_name", device_name)
			auth_state_changed.emit()
		"error":
			SoloistProcess.debug_log("WebSocket error: %s" % message.get("message", ""))
	message_received.emit(message)
