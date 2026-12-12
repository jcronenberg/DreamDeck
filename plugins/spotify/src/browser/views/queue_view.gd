class_name SpotifyQueueView
extends SpotifyBrowserView
## What's playing now and what plays next. Refreshes when shown and after playback commands, or
## live while Soloist plays.

const QUEUE_URL: String = "/me/player/queue"

var _now_label: Label = SpotifyTapButton.create_label("Now playing", 22, 1.0)
var _now_box: VBoxContainer = VBoxContainer.new()
var _next_label: Label = SpotifyTapButton.create_label("Next up", 22, 1.0)
var _next_box: VBoxContainer = VBoxContainer.new()
var _soloist: SoloistPlayback
var _shown_uri: String = ""
# The queue is shared and may still hold a request of a closed queue view, so is_pending() alone
# isn't enough. Neither is this alone, the queue drops requests unanswered without an account.
var _requesting: bool = false


func _load_view() -> void:
	title = "Queue"
	var refresh_button: Button = Button.new()
	refresh_button.text = "Refresh"
	refresh_button.theme_type_variation = SpotifyTheme.PADDED_BUTTON
	refresh_button.focus_mode = Control.FOCUS_NONE
	refresh_button.custom_minimum_size = Vector2(120, 48)
	refresh_button.size_flags_horizontal = Control.SIZE_SHRINK_END
	refresh_button.pressed.connect(refresh)
	content.add_child(refresh_button)
	_now_label.visible = false
	_next_label.visible = false
	for control: Control in [_now_label, _now_box, _next_label, _next_box]:
		content.add_child(control)

	visibility_changed.connect(_on_visibility_changed)
	browser.controller.playback_commanded.connect(_on_playback_commanded)
	_soloist = browser.controller.soloist_playback
	_soloist.changed.connect(_on_soloist_changed)
	_soloist.queue_changed.connect(_on_soloist_queue_changed)
	refresh()


func refresh() -> void:
	if _soloist.describes_playback():
		# Soloist's own broadcasts are shorter, ask for the full queue
		_soloist.request_queue()
		_show_queue(_soloist.item, _soloist.upcoming)
		return
	if _requesting and api.is_pending(QUEUE_URL):
		return
	if _now_box.get_child_count() == 0:
		show_message("Loading...")
	_requesting = true
	api.send_request(QUEUE_URL, _on_queue_response)


func _on_visibility_changed() -> void:
	if visible:
		refresh()


# Most changes are e.g. position syncs, only a track change matters here
func _on_soloist_changed() -> void:
	if str(_soloist.item.get("uri", "")) == _shown_uri:
		return
	if _soloist.describes_playback():
		_on_soloist_queue_changed()
		# The queue broadcast with the track change is capped at 10 tracks
		if is_visible_in_tree():
			_soloist.request_queue()
	elif _soloist.available and is_visible_in_tree():
		# Soloist still reports when another device's song changes, just not its details
		refresh()


func _on_soloist_queue_changed() -> void:
	if _soloist.describes_playback() and is_visible_in_tree():
		_show_queue(_soloist.item, _soloist.upcoming)


func _on_playback_commanded() -> void:
	if is_visible_in_tree() and not _soloist.describes_playback():
		get_tree().create_timer(SpotifyController.COMMAND_SETTLE_DELAY).timeout.connect(refresh)


func _on_queue_response(response_code: int, data: Variant) -> void:
	_requesting = false
	if _soloist.describes_playback():
		return
	if response_code != HTTPClient.RESPONSE_OK or typeof(data) != TYPE_DICTIONARY:
		show_error(response_code, data)
		return
	var current: Variant = data.get("currently_playing")
	var queue: Variant = data.get("queue")
	_show_queue(
		current if typeof(current) == TYPE_DICTIONARY else {},
		queue if typeof(queue) == TYPE_ARRAY else []
	)


# [param current] is empty if nothing plays.
func _show_queue(current: Dictionary, queue: Array) -> void:
	_shown_uri = str(current.get("uri", ""))
	show_message("")
	for box in [_now_box, _next_box]:
		for child in box.get_children():
			box.remove_child(child)
			child.queue_free()

	if not current.is_empty():
		_now_box.add_child(browser.create_track_row(current, 0, true))
	for item: Variant in queue:
		if typeof(item) == TYPE_DICTIONARY:
			_next_box.add_child(browser.create_track_row(item, _next_box.get_child_count(), true))

	_now_label.visible = _now_box.get_child_count() > 0
	_next_label.visible = _next_box.get_child_count() > 0
	if not _now_label.visible:
		show_message("Nothing is playing")
