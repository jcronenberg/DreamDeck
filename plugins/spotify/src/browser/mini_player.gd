class_name SpotifyMiniPlayer
extends HBoxContainer
## The current playback at the bottom of the browser: cover, song, progress, playback buttons,
## Spotify's shuffle and repeat, and the device playing. Tapping the song opens its album. The
## progress and then the device get hidden when there's no room for them.

const POLL_INTERVAL: float = 5.0
const STATE_URL: String = "/me/player"
const DEVICES_URL: String = "/me/player/devices"
const DEVICE_BUTTON_WIDTH: float = 180.0
# One size for all, unlike the panel, since they share a row here
const BUTTON_SIZE: float = 40.0
const COVER_SIZE: float = 56.0
# Below this the progress gets hidden, the song info keeps at least INFO_MIN_WIDTH, see
# _update_optional_visibility()
const PROGRESS_MIN_WIDTH: float = 200.0
const INFO_MIN_WIDTH: float = 200.0
const PROGRESS_TICK_INTERVAL: float = 0.5
const PLAY_TEXTURE: Texture2D = preload("res://plugins/spotify/icons/play.png")
const PAUSE_TEXTURE: Texture2D = preload("res://plugins/spotify/icons/pause.png")
const SKIP_BACK_TEXTURE: Texture2D = preload("res://plugins/spotify/icons/skip_back.png")
const SKIP_FORWARD_TEXTURE: Texture2D = preload("res://plugins/spotify/icons/skip_forward.png")
const SHUFFLE_TEXTURES: Array[Texture2D] = [
	preload("res://plugins/spotify/icons/shuffle.png"),
	preload("res://plugins/spotify/icons/shuffle_selected.png"),
]
const REPEAT_MODES: Array[String] = SpotifyController.REPEAT_MODES
const REPEAT_TEXTURES: Array[Texture2D] = SpotifyTheme.REPEAT_TEXTURES

var _browser: SpotifyBrowserWindow
var _api: SpotifyRequestQueue
var _soloist: SoloistPlayback
var _poll_timer: Timer = Timer.new()
var _item: Dictionary = {}
var _is_playing: bool = false
var _shuffle: bool = false
# Index into REPEAT_MODES
var _repeat: int = 0
# Position from the last Web API poll and when it arrived, for the skip back threshold
var _progress_ms: int = 0
var _progress_ticks: int = 0
var _progress_timer: Timer = Timer.new()
# Blocks updates from moving the slider while it's dragged
var _progress_dragging: bool = false

var _info_button: SpotifyTapButton = SpotifyTapButton.new()
var _cover: TextureRect = TextureRect.new()
var _title_label: Label = SpotifyTapButton.create_label("Nothing playing", 18, 1.0)
var _artist_label: Label = SpotifyTapButton.create_label("", 14, 0.6)
var _play_button: TextureButton
var _shuffle_button: TextureButton
var _repeat_button: TextureButton
var _device_button: OptionButton = OptionButton.new()
# Sorted by name, matching _device_button's items
var _devices: Array[Dictionary] = []
# The devices response _devices got made from, to keep an unchanged list as is
var _devices_data: Array = []
# The device playing as last reported, by name while Soloist reports it
var _device_id: String = ""
var _device_name: String = ""
var _progress_row: HBoxContainer = HBoxContainer.new()
var _progress_slider: HSlider = HSlider.new()
var _position_label: Label = SpotifyTapButton.create_label("0:00", 14, 0.6)
var _duration_label: Label = SpotifyTapButton.create_label("0:00", 14, 0.6)


func _init(browser: SpotifyBrowserWindow) -> void:
	_browser = browser
	add_theme_constant_override("separation", 16)

	_info_button.custom_minimum_size.y = COVER_SIZE + 8
	_info_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_info_button.tapped.connect(_on_info_tapped)
	add_child(_info_button)
	var info: HBoxContainer = HBoxContainer.new()
	info.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	info.add_theme_constant_override("separation", 12)
	_info_button.add_child(info)
	_cover.custom_minimum_size = Vector2(COVER_SIZE, COVER_SIZE)
	_cover.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_cover.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_cover.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	info.add_child(_cover)
	var text_box: VBoxContainer = VBoxContainer.new()
	text_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_box.alignment = BoxContainer.ALIGNMENT_CENTER
	text_box.add_theme_constant_override("separation", 0)
	text_box.add_child(_title_label)
	text_box.add_child(_artist_label)
	info.add_child(text_box)
	SpotifyTapButton.pass_input_through(info)

	_progress_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_progress_row.add_theme_constant_override("separation", 8)
	add_child(_progress_row)
	# Like the panel's progress slider
	var grabber_style: StyleBoxFlat = StyleBoxFlat.new()
	grabber_style.bg_color = Color.WHITE
	_progress_slider.add_theme_stylebox_override("grabber_area", grabber_style)
	_progress_slider.add_theme_stylebox_override("grabber_area_highlight", grabber_style)
	_progress_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_progress_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_progress_slider.max_value = 1
	_progress_slider.step = 1000
	_progress_slider.focus_mode = Control.FOCUS_NONE
	# The mouse wheel over it would otherwise seek instead of scrolling
	_progress_slider.scrollable = false
	_progress_slider.drag_started.connect(func() -> void: _progress_dragging = true)
	_progress_slider.drag_ended.connect(_on_progress_drag_ended)
	for label in [_position_label, _duration_label]:
		SpotifyTapButton.keep_full_width(label)
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_progress_row.add_child(_position_label)
	_progress_row.add_child(_progress_slider)
	_progress_row.add_child(_duration_label)

	texture_filter = SpotifyTheme.ICON_FILTER
	_shuffle_button = _add_button(SHUFFLE_TEXTURES[0], _on_shuffle_pressed)
	_repeat_button = _add_button(REPEAT_TEXTURES[0], _on_repeat_pressed)
	_add_button(SKIP_BACK_TEXTURE, _on_skip_back_pressed)
	_play_button = _add_button(PLAY_TEXTURE, _on_play_pressed)
	_add_button(SKIP_FORWARD_TEXTURE, _on_skip_forward_pressed)

	_device_button.custom_minimum_size = Vector2(DEVICE_BUTTON_WIDTH, BUTTON_SIZE)
	_device_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_device_button.clip_text = true
	_device_button.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_device_button.focus_mode = Control.FOCUS_NONE
	# The list is fetched when the browser opens, this catches devices that came up since
	_device_button.pressed.connect(_request_devices)
	_device_button.item_selected.connect(_on_device_selected)
	add_child(_device_button)
	_show_devices([])


func _ready() -> void:
	_api = _browser.controller.create_request_queue()
	add_child(_api)
	_soloist = _browser.controller.soloist_playback
	_soloist.changed.connect(_on_soloist_changed)
	_poll_timer.wait_time = POLL_INTERVAL
	_poll_timer.timeout.connect(refresh)
	add_child(_poll_timer)
	_progress_timer.wait_time = PROGRESS_TICK_INTERVAL
	_progress_timer.timeout.connect(_update_progress)
	add_child(_progress_timer)
	resized.connect(_update_optional_visibility)
	_browser.visibility_changed.connect(_on_browser_visibility_changed)
	_browser.controller.playback_commanded.connect(_on_playback_commanded)
	_on_browser_visibility_changed()


func refresh() -> void:
	if _soloist.describes_playback():
		_show(_soloist.is_playing(), _soloist.item)
		_show_options(_soloist.shuffle, _soloist.repeat)
		_show_device("", _browser.controller.get_soloist_device_name())
	elif not _api.is_pending(STATE_URL):
		_api.send_request(STATE_URL, _on_state_response)


func _add_button(texture: Texture2D, on_pressed: Callable) -> TextureButton:
	var button: TextureButton = TextureButton.new()
	button.texture_normal = texture
	button.ignore_texture_size = true
	button.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_CENTERED
	button.custom_minimum_size = Vector2(BUTTON_SIZE, BUTTON_SIZE)
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	button.pressed.connect(on_pressed)
	add_child(button)
	return button


func _on_browser_visibility_changed() -> void:
	# Only polls while the browser is shown
	if _browser.visible:
		_poll_timer.start()
		_progress_timer.start()
		refresh()
		_request_devices()
	else:
		_poll_timer.stop()
		_progress_timer.stop()


func _on_soloist_changed() -> void:
	if _browser.visible:
		refresh()


func _on_playback_commanded() -> void:
	if _soloist.describes_playback():
		return
	get_tree().create_timer(SpotifyController.COMMAND_SETTLE_DELAY).timeout.connect(refresh)


func _on_state_response(response_code: int, data: Variant) -> void:
	# Soloist took over meanwhile
	if _soloist.describes_playback():
		return
	if response_code == HTTPClient.RESPONSE_OK and typeof(data) == TYPE_DICTIONARY:
		_progress_ms = int(data.get("progress_ms", 0))
		_progress_ticks = Time.get_ticks_msec()
		_show(
			bool(data.get("is_playing", false)),
			data["item"] if typeof(data.get("item")) == TYPE_DICTIONARY else {}
		)
		_show_options(bool(data.get("shuffle_state", false)), str(data.get("repeat_state", "off")))
		var device: Variant = data.get("device")
		if typeof(device) == TYPE_DICTIONARY:
			_show_device(str(device.get("id", "")), str(device.get("name", "")))
	elif response_code == HTTPClient.RESPONSE_NO_CONTENT:
		# Nothing is playing on any device
		_show(false, {})
	# Otherwise keep showing the last state, the next poll may succeed


func _show(is_playing: bool, item: Dictionary) -> void:
	_is_playing = is_playing
	_item = item
	_play_button.texture_normal = PAUSE_TEXTURE if _is_playing else PLAY_TEXTURE
	_update_progress()
	if _item.is_empty():
		_title_label.text = "Nothing playing"
		_artist_label.text = ""
		_cover.texture = null
		_cover.set_meta("cover_url", "")
		return
	_title_label.text = str(_item.get("name", ""))
	_artist_label.text = SpotifyItems.artist_names(_item)
	var cover_url: String = SpotifyItems.cover_url(_item, int(COVER_SIZE))
	if cover_url != _cover.get_meta("cover_url", ""):
		_browser.image_cache.fetch_into(cover_url, _cover)


# Selects the device playing, identified by [param device_id], or by [param device_name] if
# that's empty.
func _show_device(device_id: String, device_name: String) -> void:
	if device_id == _device_id and device_name == _device_name:
		return
	_device_id = device_id
	_device_name = device_name
	if not _select_device():
		# A device that came up since the list was fetched
		_request_devices()


func _select_device() -> bool:
	for i in _devices.size():
		if _is_current_device(_devices[i]):
			_device_button.select(i)
			return true
	return false


func _is_current_device(device: Dictionary) -> bool:
	if _device_id.is_empty():
		return device.get("name") == _device_name
	return device.get("id") == _device_id


func _request_devices() -> void:
	if not _api.is_pending(DEVICES_URL):
		_api.send_request(DEVICES_URL, _on_devices_response)


func _on_devices_response(response_code: int, data: Variant) -> void:
	if response_code == HTTPClient.RESPONSE_OK and typeof(data) == TYPE_DICTIONARY:
		var devices: Variant = data.get("devices")
		if typeof(devices) == TYPE_ARRAY and devices != _devices_data:
			_show_devices(devices)


func _show_devices(devices: Array) -> void:
	_devices_data = devices
	_devices.clear()
	for device: Variant in devices:
		if typeof(device) == TYPE_DICTIONARY:
			_devices.append(device)
	# Spotify's order changes constantly
	_devices.sort_custom(
		func(a: Dictionary, b: Dictionary) -> bool: return str(a["name"]) < str(b["name"])
	)
	_device_button.clear()
	for device in _devices:
		_device_button.add_item(str(device.get("name", "")))
	if _devices.is_empty():
		# Not selectable, just labels the button while no device is known
		_device_button.add_item("Devices")
		_device_button.set_item_disabled(0, true)
		_device_button.select(0)
	elif not _select_device():
		_device_button.select(-1)


func _on_device_selected(index: int) -> void:
	var device: Dictionary = _devices[index]
	if _is_current_device(device):
		return
	var device_id: String = str(device.get("id", ""))
	# Shown right away, the next state corrects it if the transfer fails
	_device_id = device_id
	_device_name = str(device.get("name", ""))
	if _device_name == _browser.controller.get_soloist_device_name():
		if _soloist.is_active() or _soloist.activate(_is_playing):
			return
	if _item.is_empty():
		# Nothing to move, the play button starts playback there, see send_player_request()
		_browser.controller.last_active_device_id = device_id
		return
	_browser.send_player_command(
		STATE_URL,
		HTTPClient.METHOD_PUT,
		JSON.stringify({"device_ids": [device_id], "play": _is_playing})
	)


func _show_options(shuffle: bool, repeat_state: String) -> void:
	_shuffle = shuffle
	_repeat = maxi(REPEAT_MODES.find(repeat_state), 0)
	_shuffle_button.texture_normal = SHUFFLE_TEXTURES[int(_shuffle)]
	_repeat_button.texture_normal = REPEAT_TEXTURES[_repeat]


func _on_info_tapped() -> void:
	var album: Variant = _item.get("album")
	if typeof(album) == TYPE_DICTIONARY:
		_browser.open_item(album)


# Restarts the song past SKIP_BACK_RESTART_THRESHOLD_MS, like the panel.
func _on_skip_back_pressed() -> void:
	if _get_position_ms() <= SpotifyController.SKIP_BACK_RESTART_THRESHOLD_MS:
		_browser.send_player_command("/me/player/previous", HTTPClient.METHOD_POST)
	elif not _send_to_soloist("seek", {"position_ms": 0}):
		_progress_ms = 0
		_progress_ticks = Time.get_ticks_msec()
		_browser.send_player_command("/me/player/seek?position_ms=0", HTTPClient.METHOD_PUT)


func _update_progress() -> void:
	if _progress_dragging:
		return
	var duration_ms: int = int(_item.get("duration_ms", 0))
	var position_ms: int = clampi(_get_position_ms(), 0, duration_ms)
	_progress_slider.max_value = maxi(duration_ms, 1)
	_progress_slider.set_value_no_signal(position_ms)
	_progress_slider.editable = (
		not _item.is_empty() and (not _soloist.describes_playback() or _soloist.can("seek"))
	)
	_position_label.text = SpotifyItems.format_duration(position_ms)
	_duration_label.text = SpotifyItems.format_duration(duration_ms)


# Hides the progress when the song info and buttons leave too little room for it, and then the
# device too, so the buttons don't overlap the song info.
func _update_optional_visibility() -> void:
	var separation: float = get_theme_constant("separation")
	var used: float = INFO_MIN_WIDTH
	for child in get_children():
		if child is Control and child not in [_progress_row, _info_button, _device_button]:
			used += child.get_combined_minimum_size().x + separation
	var left: float = size.x - used - _device_button.get_combined_minimum_size().x - separation
	_device_button.visible = left >= 0.0
	_progress_row.visible = left - separation >= PROGRESS_MIN_WIDTH


func _on_progress_drag_ended(value_changed: bool) -> void:
	_progress_dragging = false
	if not value_changed:
		return
	var position_ms: int = int(_progress_slider.value)
	_progress_ms = position_ms
	_progress_ticks = Time.get_ticks_msec()
	if not _send_to_soloist("seek", {"position_ms": position_ms}):
		_browser.send_player_command(
			"/me/player/seek?position_ms=%d" % position_ms, HTTPClient.METHOD_PUT
		)


func _get_position_ms() -> int:
	if _soloist.describes_playback():
		return _soloist.get_position_ms()
	if not _is_playing:
		return _progress_ms
	return _progress_ms + Time.get_ticks_msec() - _progress_ticks


func _on_play_pressed() -> void:
	# Flipped right away, the next poll corrects it if the command failed
	_is_playing = not _is_playing
	_play_button.texture_normal = PAUSE_TEXTURE if _is_playing else PLAY_TEXTURE
	if _is_playing:
		if not _send_to_soloist("play"):
			# The empty object matters when retried on a specific device, see the panel's
			# _set_output_device()
			_browser.send_player_command("/me/player/play", HTTPClient.METHOD_PUT, "{}")
	elif not _send_to_soloist("pause"):
		_browser.send_player_command("/me/player/pause", HTTPClient.METHOD_PUT)


# Only while Soloist's state is shown, otherwise the Web API's command gets the polled state
# refreshed.
func _send_to_soloist(command: String, parameters: Dictionary = {}) -> bool:
	return _soloist.describes_playback() and _soloist.send(command, parameters)


func _on_skip_forward_pressed() -> void:
	if not _send_to_soloist("skip_next"):
		_browser.send_player_command("/me/player/next", HTTPClient.METHOD_POST)


# Flipped right away like play/pause, the next state corrects it if the command failed
func _on_shuffle_pressed() -> void:
	_show_options(not _shuffle, REPEAT_MODES[_repeat])
	if not _send_to_soloist("set_shuffle", {"enabled": _shuffle}):
		_browser.send_player_command(
			"/me/player/shuffle?state=" + str(_shuffle).to_lower(), HTTPClient.METHOD_PUT
		)


func _on_repeat_pressed() -> void:
	var mode: String = REPEAT_MODES[(_repeat + 1) % REPEAT_MODES.size()]
	_show_options(_shuffle, mode)
	if not (_soloist.describes_playback() and _soloist.send_repeat(mode)):
		_browser.send_player_command("/me/player/repeat?state=" + mode, HTTPClient.METHOD_PUT)
