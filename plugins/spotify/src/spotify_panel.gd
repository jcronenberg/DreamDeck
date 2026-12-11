extends PluginSceneBase
## A panel that displays and controls the current Spotify playback.

const PLUGIN_NAME = "Spotify"
const REPEAT_MODES: Array[String] = SpotifyController.REPEAT_MODES
# How much one press of the volume buttons changes the volume
const VOLUME_STEP: int = 5
# How far the local progress clock is allowed to drift from a state poll's progress_ms
# before snapping to it, see _set_progress_state()
const PROGRESS_SYNC_TOLERANCE_MS: int = 1500
# How often the progress slider/labels tick forward locally between state polls
const PROGRESS_TICK_INTERVAL: float = 1.0
const SKIP_BACK_RESTART_THRESHOLD_MS: int = SpotifyController.SKIP_BACK_RESTART_THRESHOLD_MS
# How long a poll reporting the track just moved away from is treated as server-side lag rather
# than a genuinely unchanged track, see _consume_pending_track_change()
const TRACK_CHANGE_CONFIRM_WINDOW_MS: int = 4000
# How soon to retry the state poll while a track change isn't confirmed yet
const TRACK_CHANGE_RETRY_INTERVAL: float = 0.4
# Soloist confirms taking over within about a second, a later activation wasn't from the panel
const SOLOIST_ACTIVATE_TIMEOUT_MS: int = 5000

# Aspect ratio (x / y) above which the layout switches to side mode,
# see _update_responsive_layout()
const LANDSCAPE_ASPECT: float = 1.1
# The separation between elements inside the media/controls boxes
const ELEMENT_SEPARATION: float = 4.0
# The separation between the media and controls boxes (MainBox)
const BOX_SEPARATION: float = 8.0
# Minimum height that should stay reserved for the cover before the less important
# elements (song info labels, device selector) are shown in the same column
const COVER_RESERVED_HEIGHT: float = 100.0
# The margin kept around each playback control button, see _apply_button_margin()
const BUTTON_MARGIN: int = 16
# The largest extra gap that can grow between VolumeRow and DeviceMargin on a spacious panel,
# see _apply_volume_device_gap()
const MAX_VOLUME_DEVICE_GAP: float = 20.0
# Font size of the artist/album lines relative to the configured track name font size,
# matching the 20/15/13 defaults from the scene
const ARTIST_FONT_RATIO: float = 0.75
const ALBUM_FONT_RATIO: float = 0.65
# Vertical slack the song info clip containers keep beyond their label's font height
const SONG_INFO_CLIP_PADDING: float = 4.0
# The default panel background color, matches the StyleBoxFlat set on the scene root
const DEFAULT_BG_COLOR: Color = Color(1, 1, 1, 0.0470588)
const REPEAT_TEXTURES: Array[Texture2D] = SpotifyTheme.REPEAT_TEXTURES

# Playback state
var play_state: bool = false
var shuffle_state: bool = false
var repeat_state: int = 0  # Index into REPEAT_MODES
var volume_state: int = 0
var playback_active: bool = true  # Gets set to false when the api doesn't provide playback-state
var device_list: Array = []
var art_url: String = ""

# Null until the controller finished loading, see _connect_controller()
var _controller: SpotifyController = null
var _api: SpotifyRequestQueue = null

var _refresh_interval: float = 5.0
var _max_button_size: int = 64
var _hide_controls: bool = false
var _controls_on_left: bool = false
var _bg_color: Color = DEFAULT_BG_COLOR
var _bg_style: StyleBoxFlat
# True while the user is dragging the volume slider, blocks state updates from moving it
var _volume_dragging: bool = false
# Skips one state update, useful for e.g. the play/pause button as the next state
# poll may not reflect the change yet and would revert the button.
var _skip_next_state_update: bool = false
# True while the poll timers run, i.e. the panel is visible. Responses that were still in
# flight at _stop_polling() are processed normally, but must not issue new requests or rearm
# _end_timer, as that would keep a poll-per-track cycle alive in the background.
var _polling: bool = false
var _cur_data: Variant = null  # Last state response, used to check if changes happened
var _cur_device_data: Variant = null  # Last devices response, used to check if changes happened

# Track progress state. Progress is tracked locally between polls via _progress_anchor_ms/
# _progress_anchor_ticks (the progress and Time.get_ticks_msec() at the last known-good point)
# rather than being incremented every tick, so it can't drift from repeated small timer errors.
var _duration_ms: int = 0
var _progress_anchor_ms: int = 0
var _progress_anchor_ticks: int = 0
# True while the user is dragging the progress slider, blocks state updates from moving it
var _progress_dragging: bool = false
# Id (or name, as a fallback) of the currently playing track, used to detect track changes
var _current_track_id: String = ""
# Track id being moved away from by a skip or the current track ending, see
# _consume_pending_track_change()
var _pending_track_change_from_id: String = ""
var _pending_track_change_since_ticks: int = 0
# Prefetched data for the track expected to play next, see _request_playback_queue()
var _next_track_data: Dictionary = {}
# While Soloist is available its pushed state replaces polling, see _uses_soloist()
var _soloist: SoloistPlayback = null
var _used_soloist: bool = false
# How fast the progress clock advances while playing, Soloist reports 0 while buffering
var _progress_rate: float = 1.0
# Set when DreamDeck got picked as the device while playing, Soloist takes over paused
var _play_when_soloist_active: bool = false
var _soloist_activate_ticks: int = 0

var _metadata_timer: Timer
var _devices_timer: Timer
var _progress_timer: Timer  # Ticks the progress slider/labels forward locally, see PROGRESS_TICK_INTERVAL
var _end_timer: Timer  # One-shot, fires when the current track is expected to end, see _schedule_song_end()
# One-shot, retries the state poll while a track change isn't confirmed yet
var _track_change_retry_timer: Timer

# The outer margins around the whole panel content (both sides summed), derived from the
# configured margin in _apply_outer_margin()
var _outer_margins: float = 0.0


func _init() -> void:
	config.add_float(
		"Refresh Interval",
		"refresh_interval",
		5.0,
		"How often the playback state is fetched from Spotify, in seconds"
	)
	config.add_int(
		"Max button size",
		"max_button_size",
		64,
		"Caps how large the playback control buttons can grow on large panels"
	)
	config.add_int(
		"Margin", "margin", 16, "The margin between the panel content and the panel edges"
	)
	config.add_int(
		"Font size",
		"font_size",
		20,
		"Font size of the track name; the artist and album lines scale along with it"
	)
	config.add_bool(
		"Hide controls", "hide_controls", false, "Only show the cover and the song info"
	)
	config.add_bool(
		"Controls on the left",
		"controls_on_left",
		false,
		"When the controls are shown next to the cover, show them on the left instead of the right"
	)
	config.add_color("Background color", "background_color", DEFAULT_BG_COLOR)


func _ready() -> void:
	super()

	_bg_style = get_theme_stylebox("panel").duplicate()
	add_theme_stylebox_override("panel", _bg_style)
	_apply_background_color()

	_metadata_timer = Timer.new()
	_metadata_timer.timeout.connect(_on_metadata_timer_timeout)
	add_child(_metadata_timer)
	_devices_timer = Timer.new()
	_devices_timer.timeout.connect(_request_devices)
	add_child(_devices_timer)
	_apply_refresh_interval()

	_progress_timer = Timer.new()
	_progress_timer.wait_time = PROGRESS_TICK_INTERVAL
	_progress_timer.timeout.connect(_update_progress_display)
	add_child(_progress_timer)
	_end_timer = Timer.new()
	_end_timer.one_shot = true
	_end_timer.timeout.connect(_on_song_end_timer_timeout)
	add_child(_end_timer)
	_track_change_retry_timer = Timer.new()
	_track_change_retry_timer.one_shot = true
	_track_change_retry_timer.timeout.connect(_on_track_change_retry_timer_timeout)
	add_child(_track_change_retry_timer)

	_connect_controls()
	resized.connect(_update_responsive_layout)
	resized.connect(_apply_button_margin)
	_update_responsive_layout()
	_apply_button_margin()

	_connect_controller()


## Loads the settings from [member PluginSceneBase.config].
func handle_config() -> void:
	var data: Dictionary = config.get_as_dict()

	_refresh_interval = maxf(data["refresh_interval"], 0.5)
	_apply_refresh_interval()

	_max_button_size = maxi(int(data["max_button_size"]), 1)
	_hide_controls = data["hide_controls"]
	_controls_on_left = data["controls_on_left"]
	_apply_outer_margin(maxi(int(data["margin"]), 0))
	_apply_font_size(maxi(int(data["font_size"]), 1))
	# Must run after _hide_controls, the outer margin and the font size are set, since the
	# layout depends on them.
	_update_responsive_layout()
	_apply_button_margin()

	_bg_color = Color.hex(data["background_color"])
	_apply_background_color()


## Called when panel config is supposed to be edited. The account and Soloist are set up in the
## plugin settings.
func edit_config() -> void:
	var config_editor: Config.ConfigEditor = config.generate_editor()
	config_editor.name = "Settings"
	PopupManager.init_popup(
		[config_editor],
		func apply_and_save() -> void:
			config_editor.apply()
			config_editor.save()
	)


func scene_show() -> void:
	super()
	_start_polling()


func scene_hide() -> void:
	super()
	_stop_polling()


func _apply_refresh_interval() -> void:
	if not _metadata_timer:
		return
	_metadata_timer.wait_time = _refresh_interval
	# Devices don't need to be refreshed as often
	_devices_timer.wait_time = _refresh_interval * 3


func _apply_background_color() -> void:
	if not _bg_style:
		return
	_bg_style.bg_color = _bg_color


# Applies [param margin] to all four sides of the %Margin node and updates the total
# the layout budgets are computed with.
func _apply_outer_margin(margin: int) -> void:
	for side in ["margin_left", "margin_top", "margin_right", "margin_bottom"]:
		%Margin.add_theme_constant_override(side, margin)
	_outer_margins = margin * 2.0


# Applies the configured font size to the song info labels, scaling the artist/album lines
# proportionally. The clip containers get resized to the resulting font heights, since their
# fixed heights from the scene only fit the default sizes.
func _apply_font_size(font_size: int) -> void:
	var sizes: Dictionary = {
		%TrackName: font_size,
		%ArtistsName: maxi(roundi(font_size * ARTIST_FONT_RATIO), 1),
		%AlbumName: maxi(roundi(font_size * ALBUM_FONT_RATIO), 1),
	}
	for label: Label in sizes:
		label.add_theme_font_size_override("font_size", sizes[label])
		var font_height: float = label.get_theme_font("font").get_height(sizes[label])
		label.get_parent().custom_minimum_size.y = ceilf(font_height + SONG_INFO_CLIP_PADDING)


# Applies BUTTON_MARGIN around the control buttons, capping them at _max_button_size while
# staying square (see _target_button_size()).
#
# Derived directly from panel_size rather than by reading wrapper.size back: horizontally, a
# MarginContainer's own minimum size includes its current margin, so a live measurement is
# self-referential and can lag behind a fast resize; vertically, the row's height would be
# contested with %AlbumArt's sizing in _update_responsive_layout(). panel_size sidesteps both.
func _apply_button_margin() -> void:
	var panel_size: Vector2 = size
	var landscape: bool = _is_landscape(panel_size)
	var row_width: float = _content_column_width(panel_size, landscape)

	for row in [%PlaybackControls, %ExtraControls]:
		var per_button_width: float = row_width / row.get_child_count()
		for wrapper in row.get_children():
			var button: Control = wrapper.get_child(0)
			var target: float = _target_button_size(button.custom_minimum_size.x, per_button_width)
			var margin_x: int = maxi(BUTTON_MARGIN, ceili((per_button_width - target) / 2.0))
			# margin_x is an int and may round target down by a pixel; deriving the height from
			# the post-rounding width, not target, keeps the button exactly square.
			var rendered_size: float = per_button_width - margin_x * 2.0
			# PlaybackControls/ExtraControls don't expand vertically (see the .tscn), so this is
			# exactly what ControlsBox gives them - must match _button_row_min_height()'s reservation.
			wrapper.custom_minimum_size.y = rendered_size + BUTTON_MARGIN * 2.0
			wrapper.add_theme_constant_override("margin_left", margin_x)
			wrapper.add_theme_constant_override("margin_right", margin_x)
			wrapper.add_theme_constant_override("margin_top", BUTTON_MARGIN)
			wrapper.add_theme_constant_override("margin_bottom", BUTTON_MARGIN)


# The controller is loaded asynchronously alongside this scene, so it may not exist yet.
func _connect_controller() -> void:
	while not _controller:
		var loader: PluginLoaderBase = PluginCoordinator.get_plugin_loader(PLUGIN_NAME)
		if not loader:
			return
		_controller = loader.get_controller("SpotifyController")
		if not _controller:
			await get_tree().process_frame

	_migrate_legacy_credentials()
	_api = _controller.create_request_queue()
	add_child(_api)
	_controller.authentication_changed.connect(_on_authentication_changed)
	_controller.playback_commanded.connect(_on_playback_commanded)
	_soloist = _controller.soloist_playback
	_soloist.changed.connect(_on_soloist_changed)
	_soloist.queue_changed.connect(_on_soloist_queue_changed)
	_controller.session.state_changed.connect(_on_session_state_changed)
	_on_session_state_changed()
	_update_setup_hint()

	# The panel may be created in a background tab; scene_show() starts polling once it's shown
	if is_visible_in_tree():
		_start_polling()


# Panels used to store the credentials themselves, hand them over to the controller.
func _migrate_legacy_credentials() -> void:
	var path: String = conf_dir.path_join("credentials.json")
	if not FileAccess.file_exists(path):
		return
	var credentials: Variant = ConfLib.load_config(path)
	if typeof(credentials) == TYPE_DICTIONARY:
		_controller.adopt_legacy_credentials(
			str(credentials.get("encoded_client", "")), str(credentials.get("refresh_token", ""))
		)
	DirAccess.remove_absolute(path)


func _is_authenticated() -> bool:
	return _controller != null and _controller.is_authenticated()


# Shows a setup hint instead of the panel content until an account is connected.
func _update_setup_hint() -> void:
	%SetupHint.visible = not _is_authenticated()
	%MainBox.visible = _is_authenticated()


func _connect_controls() -> void:
	%PlayPauseButton.pressed.connect(_on_play_pause_button_pressed)
	%SkipBackButton.pressed.connect(_on_skip_back_button_pressed)
	%SkipForwardButton.pressed.connect(_on_skip_forward_button_pressed)
	%ShuffleButton.pressed.connect(_on_shuffle_button_pressed)
	%RepeatButton.pressed.connect(_on_repeat_button_pressed)
	%VolumeDownButton.pressed.connect(_on_volume_down_button_pressed)
	%VolumeUpButton.pressed.connect(_on_volume_up_button_pressed)
	%VolumeSlider.drag_started.connect(_on_volume_slider_drag_started)
	%VolumeSlider.drag_ended.connect(_on_volume_slider_drag_ended)
	%ProgressSlider.drag_started.connect(_on_progress_slider_drag_started)
	%ProgressSlider.drag_ended.connect(_on_progress_slider_drag_ended)
	%DeviceOptions.item_selected.connect(_on_device_options_item_selected)
	%BrowseButton.pressed.connect(_on_browse_button_pressed)


# Whether panel_size is wide enough to switch to the side-by-side layout, see
# _update_responsive_layout().
func _is_landscape(panel_size: Vector2) -> bool:
	return panel_size.x > panel_size.y * LANDSCAPE_ASPECT


# Width of a single column of panel content: the full available width, or half of it in
# landscape mode where the cover and controls sit side by side.
func _content_column_width(panel_size: Vector2, landscape: bool) -> float:
	var column_width: float = panel_size.x - _outer_margins
	if landscape and not _hide_controls:
		column_width = (column_width - BOX_SEPARATION) / 2.0
	return column_width


# Capped at per_button_width rather than just _max_button_size, since the buttons are square and
# shouldn't grow taller than what's actually achievable width-wise.
func _target_button_size(button_min: float, per_button_width: float) -> float:
	return maxf(button_min, minf(_max_button_size, per_button_width))


# Rearranges and hides ui elements based on the current panel size and settings.
func _update_responsive_layout() -> void:
	var panel_size: Vector2 = size
	var landscape: bool = _is_landscape(panel_size)

	# Cover + song info next to the controls in landscape, above them in portrait
	%MainBox.vertical = not landscape
	%ControlsBox.visible = not _hide_controls
	# In landscape the controls can be configured to sit on the left instead
	%MainBox.move_child(%MediaBox, 1 if landscape and _controls_on_left else 0)

	# The progress bar sits with the rest of the controls in landscape, but is grouped with the
	# song info in portrait instead, between the cover art and the track name.
	%ProgressRow.visible = not _hide_controls
	if landscape:
		if %ProgressRow.get_parent() != %ControlsBox:
			%ProgressRow.reparent(%ControlsBox, false)
		%ControlsBox.move_child(%ProgressRow, 0)
	else:
		if %ProgressRow.get_parent() != %MediaBox:
			%ProgressRow.reparent(%MediaBox, false)
		%MediaBox.move_child(%ProgressRow, 1)

	# The cover is never hidden, it simply takes the height left over in its column, capped
	# at a square. The other elements get hidden when they no longer fit into the panel.
	# Elements sharing a column with the cover additionally reserve COVER_RESERVED_HEIGHT
	# for it, so they don't squeeze the cover out just because they would still fit themselves.
	var media_budget: float = panel_size.y - _outer_margins - _element_min_height(%TrackNameClip)
	var cover_budget: float
	if _hide_controls:
		cover_budget = _fit_elements(
			[%ArtistNameClip, %AlbumNameClip], media_budget, [%ArtistNameClip, %AlbumNameClip]
		)
	elif landscape:
		# Song info and controls sit in separate columns, so each has its own budget
		var controls_budget: float = panel_size.y - _outer_margins - _core_controls_min_height()
		var controls_leftover: float = _fit_elements(
			[%VolumeRow, %ExtraControls, %DeviceMargin], controls_budget
		)
		_apply_volume_device_gap(controls_leftover)
		cover_budget = _fit_elements(
			[%ArtistNameClip, %AlbumNameClip], media_budget, [%ArtistNameClip, %AlbumNameClip]
		)
	else:
		# Everything shares one column in portrait
		var budget: float = media_budget - BOX_SEPARATION - _core_controls_min_height()
		cover_budget = _fit_elements(
			[%VolumeRow, %ExtraControls, %ArtistNameClip, %AlbumNameClip, %DeviceMargin],
			budget,
			[%ArtistNameClip, %AlbumNameClip, %DeviceMargin]
		)

	# Cap the cover at a square so a very tall panel doesn't stretch it indefinitely.
	# The surplus space then goes to the controls instead or the content gets centered.
	var cover_width: float = _content_column_width(panel_size, landscape)
	%AlbumArt.custom_minimum_size.y = clampf(cover_budget, 0.0, cover_width)
	if not landscape and not _hide_controls:
		# ControlsBox is the sole vertical-expand child of MainBox in portrait, so whatever
		# cover_budget doesn't use (capped at cover_width) flows into it instead.
		_apply_volume_device_gap(maxf(0.0, cover_budget - cover_width))


# Grows the spacer between VolumeRow and DeviceMargin to use up to MAX_VOLUME_DEVICE_GAP of
# [param leftover], giving them a bit more separation as touch targets on a spacious panel.
func _apply_volume_device_gap(leftover: float) -> void:
	var gap: float = 0.0
	if %VolumeRow.visible and %DeviceMargin.visible:
		gap = clampf(leftover, 0.0, MAX_VOLUME_DEVICE_GAP)
	%VolumeDeviceSpacer.custom_minimum_size.y = gap


# Shows [param elements] in order as long as [param budget] allows, hides the rest.
# Once an element got hidden, all elements after it get hidden as well, so a lower
# priority element can never show in place of a higher priority one.
# Elements in [param reserved_elements] only get shown if COVER_RESERVED_HEIGHT
# would still be left over afterwards.
# Returns the budget that remains after the shown elements.
func _fit_elements(
	elements: Array[Control], budget: float, reserved_elements: Array[Control] = []
) -> float:
	var fits: bool = true
	for element in elements:
		if fits:
			var reserved: float = COVER_RESERVED_HEIGHT if element in reserved_elements else 0.0
			if budget - _element_min_height(element) - reserved >= 0.0:
				budget -= _element_min_height(element)
			else:
				fits = false
		element.visible = fits
	return budget


# Height always reserved for the progress bar and playback buttons, which unlike the other
# controls are never hidden by _fit_elements(). Reserved regardless of which container
# %ProgressRow currently lives in, see the reparenting in _update_responsive_layout().
func _core_controls_min_height() -> float:
	return _element_min_height(%ProgressRow) + _element_min_height(%PlaybackControls)


# The minimum height [param element] occupies in its container.
func _element_min_height(element: Control) -> float:
	if element == %PlaybackControls or element == %ExtraControls:
		return _button_row_min_height(element) + ELEMENT_SEPARATION
	return element.get_combined_minimum_size().y + ELEMENT_SEPARATION


# Height a button row (%PlaybackControls/%ExtraControls) will occupy. Must match what
# _apply_button_margin() actually sets, or _fit_elements() reserves the wrong amount of space
# for it and other elements end up hidden or pushed out.
func _button_row_min_height(row: Control) -> float:
	var panel_size: Vector2 = size
	var landscape: bool = _is_landscape(panel_size)
	var per_button_width: float = (
		_content_column_width(panel_size, landscape) / row.get_child_count()
	)
	var min_height: float = 0.0
	for wrapper in row.get_children():
		var button: Control = wrapper.get_child(0)
		var target: float = _target_button_size(button.custom_minimum_size.x, per_button_width)
		min_height = maxf(min_height, target + BUTTON_MARGIN * 2.0)
	return min_height


# Starts the poll timers and immediately polls once for a fast startup.
func _start_polling() -> void:
	if not _is_authenticated() or not _metadata_timer:
		return
	_polling = true
	_metadata_timer.start()
	_devices_timer.start()
	_progress_timer.start()
	_request_state()
	_request_devices()
	_request_playback_queue()
	if _uses_soloist():
		_used_soloist = true
		_apply_soloist_state()


func _stop_polling() -> void:
	if not _metadata_timer:
		return
	_polling = false
	_metadata_timer.stop()
	_devices_timer.stop()
	_progress_timer.stop()
	_end_timer.stop()
	_track_change_retry_timer.stop()


# Queues a playback state poll unless one is already pending.
func _request_state() -> void:
	if _polling and not _uses_soloist():
		_send_poll("/me/player", _on_state_response)


# Queues a devices poll unless one is already pending.
func _request_devices() -> void:
	if _polling:
		_send_poll("/me/player/devices", _on_devices_response)


# Queues a poll of the upcoming track, used to prefetch its info/cover so playback can move
# to it without a visible delay once the current track ends, see _on_song_end_timer_timeout().
func _request_playback_queue() -> void:
	if _polling and not _uses_soloist():
		_send_poll("/me/player/queue", _on_queue_response)


func _send_poll(url: String, callback: Callable) -> void:
	if _api and not _api.is_pending(url):
		_api.send_request(url, callback)


# Queues a command for the Spotify api. Discards the next state poll, which may not reflect
# the optimistically applied change yet.
func _send_command(endpoint: String, method: HTTPClient.Method, body: String = "") -> void:
	if not _api:
		return
	_skip_next_state_update = true
	_api.send_request(endpoint, Callable(), method, body)


# Sends a playback command through Soloist while it's available, otherwise to the Web API's
# [param endpoint].
func _send_player_command(
	soloist_command: String,
	parameters: Dictionary,
	endpoint: String,
	method: HTTPClient.Method,
	body: String = ""
) -> void:
	if _uses_soloist() and _soloist.send(soloist_command, parameters):
		return
	_send_command(endpoint, method, body)


# Queues a skip command (previous/next). Skips get their own path instead of _send_command()
# since a successful skip resets the local playback state.
func _send_skip_command(endpoint: String) -> void:
	if _api:
		_api.send_request(endpoint, _on_skip_command_completed, HTTPClient.METHOD_POST)


func _on_state_response(response_code: int, data: Variant) -> void:
	# This code happens when playback is not active
	if response_code == HTTPClient.RESPONSE_NO_CONTENT:
		playback_active = false
		return
	if response_code != HTTPClient.RESPONSE_OK or typeof(data) != TYPE_DICTIONARY:
		if OS.has_feature("editor"):
			push_warning("Unexpected state response code: %d" % response_code)
		return

	playback_active = true
	_set_state(data)


func _on_devices_response(response_code: int, data: Variant) -> void:
	if response_code != HTTPClient.RESPONSE_OK or typeof(data) != TYPE_DICTIONARY:
		if OS.has_feature("editor"):
			push_warning("Unexpected devices response code: %d" % response_code)
		return

	_generate_device_list(data["devices"])


func _on_queue_response(response_code: int, data: Variant) -> void:
	if response_code != HTTPClient.RESPONSE_OK or typeof(data) != TYPE_DICTIONARY:
		return

	var queue: Array = data.get("queue", [])
	_next_track_data = queue[0] if not queue.is_empty() else {}
	_prefetch_next_cover()


func _set_state(data: Dictionary) -> void:
	# Skip one update if a command was sent since the last poll
	if _skip_next_state_update:
		_skip_next_state_update = false
		return

	# Don't need to update state if data hasn't changed
	if _cur_data == data:
		return
	_cur_data = data

	_apply_volume(data["device"].get("volume_percent"), data["device"].get("supports_volume", true))

	# A changed shuffle/repeat mode also changes what plays next, e.g. when toggled remotely
	# from another device. Locally pressed buttons apply their state optimistically, so they
	# never differ here and re-request the queue themselves instead.
	var new_shuffle_state: bool = data["shuffle_state"]
	var new_repeat_state: int = maxi(REPEAT_MODES.find(data["repeat_state"]), 0)
	if new_shuffle_state != shuffle_state or new_repeat_state != repeat_state:
		_request_playback_queue()

	shuffle_state = new_shuffle_state
	%ShuffleButton.button_pressed = shuffle_state

	repeat_state = new_repeat_state
	%RepeatButton.texture_normal = REPEAT_TEXTURES[repeat_state]

	play_state = data["is_playing"]
	%PlayPauseButton.button_pressed = play_state

	# item (the song) can be null, e.g. in a private session
	if data.get("item"):
		# A local track change can outrun Spotify's server-side state; skip a poll that still
		# reports the old track instead of flickering the display back to it, see
		# _consume_pending_track_change().
		if _consume_pending_track_change(data["item"]):
			_track_change_retry_timer.start(TRACK_CHANGE_RETRY_INTERVAL)
			return
		_set_song_state(data["item"])
		_set_progress_state(data)


# Shows the playing device's volume, which is null for devices without remote volume control.
func _apply_volume(volume: Variant, supports_volume: bool) -> void:
	%VolumeSlider.editable = supports_volume
	if not supports_volume:
		# A slider that turned non-editable mid-drag never emits drag_ended, so reset manually
		_volume_dragging = false
	if volume != null:
		volume_state = int(volume)
		if not _volume_dragging:
			%VolumeSlider.set_value_no_signal(volume_state)


# Whether [param item] still reports the track being moved away from by _reset_state_for_skip()
# or _apply_prefetched_next_track(), see _set_state(). Once the change is confirmed (or the
# confirm window expired), clears the pending change and refreshes the queue, since a queue
# fetched while the server still lagged behind the change may be stale.
func _consume_pending_track_change(item: Dictionary) -> bool:
	if _pending_track_change_from_id.is_empty():
		return false
	var within_window: bool = (
		Time.get_ticks_msec() - _pending_track_change_since_ticks < TRACK_CHANGE_CONFIRM_WINDOW_MS
	)
	if _track_id_of(item) == _pending_track_change_from_id and within_window:
		return true
	_pending_track_change_from_id = ""
	_request_playback_queue()
	return false


# Id (or name, as a fallback) of a standard spotify song item, used to detect track changes.
func _track_id_of(item: Dictionary) -> String:
	return str(item.get("id", item.get("name", "")))


# Expects a standard spotify song item.
func _set_song_state(data: Dictionary) -> void:
	if not data.get("name") or not data.get("album"):
		return

	# The queue (and therefore what's playing next) can change whenever the track itself does
	var track_id: String = _track_id_of(data)
	if track_id != _current_track_id:
		_current_track_id = track_id
		_request_playback_queue()

	%TrackName.set_new_text(data["name"])
	if not data["artists"].is_empty():
		%ArtistsName.set_new_text(data["artists"][0]["name"])
	%AlbumName.set_new_text(data["album"]["name"])

	var new_art_url: String = _cover_url_of(data)
	if not new_art_url.is_empty() and new_art_url != art_url:
		art_url = new_art_url
		_download_cover()


# The largest cover of a song item, Spotify lists them largest first.
func _cover_url_of(item: Dictionary) -> String:
	var images: Array = item.get("album", {}).get("images", [])
	if images.is_empty():
		return ""
	return images[0]["url"]


# Updates the tracked song duration/progress from a state poll. The local progress clock is
# only snapped to the polled value if it drifted from what was predicted by more than
# PROGRESS_SYNC_TOLERANCE_MS, so small network jitter doesn't cause the slider to jump.
func _set_progress_state(data: Dictionary) -> void:
	_set_duration(int(data["item"].get("duration_ms", 0)))
	var progress_ms: int = int(data.get("progress_ms", 0))

	if not _progress_dragging:
		var predicted: int = _get_predicted_progress_ms()
		var drift_ms: int = absi(predicted - progress_ms)
		if drift_ms > PROGRESS_SYNC_TOLERANCE_MS:
			_set_progress_anchor(progress_ms)
		_update_progress_display()

	_schedule_song_end()


# Applies [param duration_ms] as the current track duration to the slider range and label.
func _set_duration(duration_ms: int) -> void:
	if duration_ms == _duration_ms:
		return
	_duration_ms = duration_ms
	%ProgressSlider.max_value = maxi(duration_ms, 1)
	%DurationLabel.text = SpotifyItems.format_duration(duration_ms)


# The current playback position, predicted locally from the last known-good progress and how
# long it's been playing since, without needing a fresh poll.
func _get_predicted_progress_ms() -> int:
	var predicted: int = _progress_anchor_ms
	if play_state:
		predicted += int((Time.get_ticks_msec() - _progress_anchor_ticks) * _progress_rate)
	return clampi(predicted, 0, _duration_ms)


# Sets [param progress_ms] as the current known-good playback position, resetting the point
# in time that _get_predicted_progress_ms() measures elapsed playback from.
func _set_progress_anchor(progress_ms: int, rate: float = 1.0) -> void:
	_progress_anchor_ms = clampi(progress_ms, 0, _duration_ms)
	_progress_anchor_ticks = Time.get_ticks_msec()
	_progress_rate = rate


func _update_progress_display() -> void:
	if _progress_dragging:
		return
	var predicted: int = _get_predicted_progress_ms()
	%ProgressSlider.set_value_no_signal(predicted)
	%CurrentTimeLabel.text = SpotifyItems.format_duration(predicted)


# (Re)schedules _end_timer to fire when the current track is expected to end, so playback can
# move to the next track without waiting for the next regularly scheduled state poll.
func _schedule_song_end() -> void:
	# While hidden nothing may rearm the timer; the refresh on the next scene_show()
	# reschedules it.
	# Soloist reports track changes itself
	if not _polling or not play_state or _duration_ms <= 0 or _uses_soloist():
		_end_timer.stop()
		return
	var remaining_ms: int = _duration_ms - _get_predicted_progress_ms()
	_end_timer.start(maxf(remaining_ms / 1000.0, 0.1))


# Called when the current track is expected to have ended. Optimistically swaps to the
# prefetched next track (unless the track is set to repeat) so the panel updates immediately,
# then polls to confirm/correct it.
func _on_song_end_timer_timeout() -> void:
	# Don't yank the slider out from under the user mid-drag, try again shortly instead.
	if _progress_dragging:
		_end_timer.start(0.5)
		return

	if REPEAT_MODES[repeat_state] == "track":
		_set_progress_anchor(0)
	elif _next_track_data.is_empty():
		# Nothing prefetched to swap to; leave the display at the end of the track and just
		# poll until the server reports what actually plays next.
		_track_change_retry_timer.start(TRACK_CHANGE_RETRY_INTERVAL)
		return
	else:
		_apply_prefetched_next_track()
	_update_progress_display()
	_schedule_song_end()
	_request_state()


func _apply_prefetched_next_track() -> void:
	# Same reasoning as _reset_state_for_skip(): arm the guard against a poll racing this swap.
	_pending_track_change_from_id = _current_track_id
	_pending_track_change_since_ticks = Time.get_ticks_msec()
	_set_song_state(_next_track_data)
	_set_duration(int(_next_track_data.get("duration_ms", _duration_ms)))
	_set_progress_anchor(0)
	_next_track_data = {}


# Seeks to [param position_ms], updating the local progress clock immediately and sending the
# change to the api.
func _seek_to(position_ms: int) -> void:
	position_ms = clampi(position_ms, 0, _duration_ms)
	_set_progress_anchor(position_ms)
	_update_progress_display()
	_schedule_song_end()
	_send_player_command(
		"seek",
		{"position_ms": position_ms},
		"/me/player/seek?position_ms=%d" % position_ms,
		HTTPClient.METHOD_PUT
	)


# Fills the device dropdown from [param data], selecting the currently active device.
func _generate_device_list(data: Array) -> void:
	# Only regenerate if something changed
	if _cur_device_data == data:
		return
	_cur_device_data = data

	# Sort device_list as otherwise the order changes constantly
	device_list = data.duplicate()
	device_list.sort_custom(
		func(a: Dictionary, b: Dictionary) -> bool: return a["name"] < b["name"]
	)

	%DeviceOptions.clear()
	if device_list.is_empty():
		_add_device_placeholder()
		return
	# -1 until a device reports is_active, so the fallback below only kicks in when none does
	var active_index: int = -1
	for i in device_list.size():
		%DeviceOptions.add_item(device_list[i]["name"], i)
		if device_list[i]["is_active"]:
			active_index = i
			_controller.last_active_device_id = device_list[i]["id"]

	# Keep last active device selected instead of falling back to the first device in the list.
	if active_index < 0:
		active_index = maxi(_find_device_index(_controller.last_active_device_id), 0)
	%DeviceOptions.select(active_index)
	_apply_device_volume()


# Soloist only knows its own volume, another playing device's comes from the devices poll.
func _apply_device_volume() -> void:
	if not _uses_soloist() or _soloist.is_active():
		return
	for device: Dictionary in device_list:
		if device["is_active"]:
			_apply_volume(device.get("volume_percent"), device.get("supports_volume", true))
			return


# Index of [param device_id] in device_list, or -1 if it's not (or no longer) present.
func _find_device_index(device_id: String) -> int:
	if device_id.is_empty():
		return -1
	for i in device_list.size():
		if device_list[i]["id"] == device_id:
			return i
	return -1


# Non-selectable stand-in item so the dropdown keeps its size while no real devices are known.
# The scene ships with the same item so the size is right before the first devices response.
func _add_device_placeholder() -> void:
	%DeviceOptions.add_item("Devices")
	%DeviceOptions.set_item_disabled(0, true)
	%DeviceOptions.select(0)


# Transfers playback to [param device].
func _set_output_device(device: Dictionary, play: bool = true) -> void:
	if playback_active:
		var body: String = JSON.stringify({"device_ids": [device["id"]], "play": play})
		_send_command("/me/player", HTTPClient.METHOD_PUT, body)
	elif play:
		# The endpoint above is currently broken when trying to transfer inactive playback to a
		# device. Instead the start/resume playback endpoint restarts the previous playback on
		# the requested device (the empty brackets body is for some reason important).
		_send_command("/me/player/play?device_id=%s" % device["id"], HTTPClient.METHOD_PUT, "{}")
		playback_active = true


# Shows the cover from [member art_url] once loaded, unless another one got requested meanwhile.
func _download_cover() -> void:
	if _controller:
		_controller.image_cache.fetch_into(art_url, %AlbumArt)


# Loads the cover for [member _next_track_data] ahead of time, so _download_cover() can swap to
# it instantly once the current track ends.
func _prefetch_next_cover() -> void:
	if _controller and not _next_track_data.is_empty():
		_controller.image_cache.fetch(_cover_url_of(_next_track_data))


# Sets the volume, updating the slider and sending the change to the api.
func _set_volume(new_volume: int) -> void:
	new_volume = clampi(new_volume, 0, 100)
	%VolumeSlider.set_value_no_signal(new_volume)
	if new_volume == volume_state:
		return
	volume_state = new_volume
	if _soloist and _soloist.is_active() and _soloist.send("set_volume", {"volume": new_volume}):
		return
	_send_command("/me/player/volume?volume_percent=%d" % new_volume, HTTPClient.METHOD_PUT)


func _on_play_pause_button_pressed() -> void:
	# Re-anchor the progress clock at its current predicted value before play_state flips,
	# so it stops/resumes advancing from exactly this point in the track.
	_set_progress_anchor(_get_predicted_progress_ms())
	if not playback_active:
		if device_list.is_empty() or %DeviceOptions.selected < 0:
			return
		play_state = true
		_set_output_device(device_list[%DeviceOptions.selected], true)
	elif play_state:
		play_state = false
		_send_player_command("pause", {}, "/me/player/pause", HTTPClient.METHOD_PUT)
	else:
		play_state = true
		_send_player_command("play", {}, "/me/player/play", HTTPClient.METHOD_PUT)
	_update_progress_display()
	_schedule_song_end()


# Called once a skip command succeeds. Arms the pending-track-change guard, since Spotify's
# server-side state may not reflect the skip yet; _current_track_id is left as-is so the guard
# can tell the pre-skip track apart from a genuinely new one. Clearing the queue drops any
# further skip presses made before this response, intentionally debouncing rapid skips the
# same way the official clients do.
func _reset_state_for_skip() -> void:
	if _api:
		_api.clear()
	_track_change_retry_timer.stop()

	_pending_track_change_from_id = _current_track_id
	_pending_track_change_since_ticks = Time.get_ticks_msec()

	_next_track_data = {}
	_set_progress_anchor(0)
	_end_timer.stop()
	_update_progress_display()

	_request_state()


func _on_track_change_retry_timer_timeout() -> void:
	_request_state()


# Called once a skip command's response arrives.
func _on_skip_command_completed(response_code: int, _data: Variant) -> void:
	# Soloist pushes the track change itself
	if response_code < 200 or response_code >= 300 or _uses_soloist():
		return
	_reset_state_for_skip()


# Below SKIP_BACK_RESTART_THRESHOLD_MS into the track this skips to the previous track, same
# as the official Spotify clients; past it, it instead restarts the current track. Not through
# Soloist, whose skip_prev already restarts the track a few seconds in.
func _on_skip_back_button_pressed() -> void:
	if _get_predicted_progress_ms() > SKIP_BACK_RESTART_THRESHOLD_MS:
		_seek_to(0)
	else:
		_send_skip_command("/me/player/previous")


func _on_skip_forward_button_pressed() -> void:
	if _uses_soloist() and _soloist.send("skip_next"):
		return
	_send_skip_command("/me/player/next")


func _on_repeat_button_pressed() -> void:
	repeat_state = (repeat_state + 1) % REPEAT_MODES.size()
	%RepeatButton.texture_normal = REPEAT_TEXTURES[repeat_state]
	if _uses_soloist() and _soloist.send_repeat(REPEAT_MODES[repeat_state]):
		return
	_send_command("/me/player/repeat?state=" + REPEAT_MODES[repeat_state], HTTPClient.METHOD_PUT)
	_request_playback_queue()


func _on_shuffle_button_pressed() -> void:
	shuffle_state = not shuffle_state
	_send_player_command(
		"set_shuffle",
		{"enabled": shuffle_state},
		"/me/player/shuffle?state=" + str(shuffle_state).to_lower(),
		HTTPClient.METHOD_PUT
	)
	_request_playback_queue()


func _on_volume_down_button_pressed() -> void:
	_set_volume(volume_state - VOLUME_STEP)


func _on_volume_up_button_pressed() -> void:
	_set_volume(volume_state + VOLUME_STEP)


func _on_volume_slider_drag_started() -> void:
	_volume_dragging = true


func _on_volume_slider_drag_ended(value_changed: bool) -> void:
	_volume_dragging = false
	if value_changed:
		_set_volume(int(%VolumeSlider.value))


func _on_progress_slider_drag_started() -> void:
	_progress_dragging = true


func _on_progress_slider_drag_ended(value_changed: bool) -> void:
	_progress_dragging = false
	if value_changed:
		_seek_to(int(%ProgressSlider.value))


func _on_device_options_item_selected(index: int) -> void:
	var device: Dictionary = device_list[index]
	# Soloist takes over right away, without the Web API's transfer delay
	if (
		_uses_soloist()
		and not _soloist.is_active()
		and device["name"] == _controller.get_soloist_device_name()
		and _soloist.send("activate")
	):
		_play_when_soloist_active = play_state
		_soloist_activate_ticks = Time.get_ticks_msec()
		return
	_set_output_device(device, play_state)


func _on_exited_edit_mode() -> void:
	config.save()


func _on_browse_button_pressed() -> void:
	if _controller:
		_controller.show_browser()


# Spotify's state lags slightly behind a command, so give it a moment before polling
func _on_playback_commanded() -> void:
	var delay: float = SpotifyController.COMMAND_SETTLE_DELAY
	get_tree().create_timer(delay).timeout.connect(_request_state)
	get_tree().create_timer(delay).timeout.connect(_request_playback_queue)


func _on_authentication_changed() -> void:
	_update_setup_hint()
	if is_visible_in_tree():
		_start_polling()


func _on_metadata_timer_timeout() -> void:
	# Soloist pushes the state, polling the devices instead keeps another device's volume current
	if _uses_soloist():
		_request_devices()
	else:
		_request_state()


func _on_session_state_changed() -> void:
	var running: bool = _controller.session.running
	%BrowseButton.self_modulate = SpotifyTheme.ACCENT_COLOR if running else Color.WHITE
	%BrowseButton.tooltip_text = "A session is running" if running else ""


func _uses_soloist() -> bool:
	return _soloist != null and _soloist.available


func _on_soloist_changed() -> void:
	if _uses_soloist():
		_used_soloist = true
		if _play_when_soloist_active and _soloist.is_active():
			_play_when_soloist_active = false
			if Time.get_ticks_msec() - _soloist_activate_ticks < SOLOIST_ACTIVATE_TIMEOUT_MS:
				_soloist.send("play")
		if _polling:
			_apply_soloist_state()
	elif _used_soloist:
		# Soloist stopped or got unpaired, back to polling
		_used_soloist = false
		_play_when_soloist_active = false
		_set_progress_anchor(_get_predicted_progress_ms())
		_apply_available_actions()
		_request_state()
		_request_playback_queue()


func _apply_soloist_state() -> void:
	_end_timer.stop()
	_track_change_retry_timer.stop()
	_pending_track_change_from_id = ""

	var item: Dictionary = _soloist.item
	playback_active = _soloist.status != "idle" and not item.is_empty()
	if _soloist.is_active():
		_apply_volume(_soloist.volume, true)
	else:
		_apply_device_volume()

	shuffle_state = _soloist.shuffle
	%ShuffleButton.button_pressed = shuffle_state
	repeat_state = maxi(REPEAT_MODES.find(_soloist.repeat), 0)
	%RepeatButton.texture_normal = REPEAT_TEXTURES[repeat_state]
	play_state = _soloist.is_playing()
	%PlayPauseButton.button_pressed = play_state

	# Nothing playing keeps showing the last track, like a poll that reports no playback
	if not item.is_empty():
		_set_song_state(item)
		_set_duration(int(item.get("duration_ms", 0)))
		if not _progress_dragging:
			_set_progress_anchor(_soloist.get_position_ms(), _soloist.get_position_speed())
			_update_progress_display()
	_on_soloist_queue_changed()
	_apply_available_actions()


func _on_soloist_queue_changed() -> void:
	if not _uses_soloist():
		return
	_next_track_data = _soloist.upcoming[0] if not _soloist.upcoming.is_empty() else {}
	_prefetch_next_cover()


# Disables the controls Spotify currently doesn't allow, as far as Soloist reports it. Without
# Soloist everything stays enabled.
func _apply_available_actions() -> void:
	var soloist: bool = _uses_soloist()
	var play_action: String = "pause" if play_state else "play"
	# Without playback the play button transfers it to the selected device instead
	_set_control_enabled(
		%PlayPauseButton, not soloist or not playback_active or _soloist.can(play_action)
	)
	_set_control_enabled(%SkipForwardButton, not soloist or _soloist.can("skip_next"))
	_set_control_enabled(%SkipBackButton, not soloist or _soloist.can("skip_prev"))
	_set_control_enabled(%ShuffleButton, not soloist or _soloist.can("shuffle"))
	_set_control_enabled(%RepeatButton, not soloist or _soloist.can("set_repeat"))
	%ProgressSlider.editable = not soloist or _soloist.can("seek")
	if not %ProgressSlider.editable:
		# Same as the volume slider, see _apply_volume()
		_progress_dragging = false


func _set_control_enabled(button: TextureButton, enabled: bool) -> void:
	button.disabled = not enabled
	button.modulate.a = 1.0 if enabled else 0.4
