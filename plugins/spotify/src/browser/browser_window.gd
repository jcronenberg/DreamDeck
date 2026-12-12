class_name SpotifyBrowserWindow
extends Window
## The song browser: search, the user's library and the queue, with playback actions.
##
## An embedded subwindow of DreamDeck's main window, owned by [SpotifyController]. Closing it
## only hides it, so the search and navigation survive reopening.

const SIZE_RATIO: float = 0.85
const MIN_SIZE: Vector2i = Vector2i(480, 360)
const TOAST_DURATION: float = 3.0
const SIDEBAR_WIDTH: float = 180.0
# Between the sidebar entries and its scrollbar, while that's shown
const SIDEBAR_SCROLLBAR_GAP: int = 2
## Theme type variation for [SpotifyTapButton]s: no background until hovered or pressed.
const ROW_BUTTON: StringName = &"SpotifyRowButton"
const CONTENT_COLOR: Color = Color(1, 1, 1, 0.04)
const ROW_HOVER_COLOR: Color = Color(1, 1, 1, 0.06)
const ROW_PRESSED_COLOR: Color = Color(1, 1, 1, 0.1)
const CORNER_RADIUS: int = 8
const LOGO: Texture2D = preload("res://plugins/spotify/icons/spotify.png")
# How much of the title bar dragging keeps within DreamDeck's window, to drag it back
const TITLE_BAR_KEPT_WIDTH: float = 96.0
const SESSION_DIALOG_WIDTH: int = 560
# Longer names get shortened in the dialog's button
const SESSION_BUTTON_NAME_LENGTH: int = 28
# Two taps on the same song within this play it
const DOUBLE_TAP_MS: int = 400
# Source type for several songs added to the session at once, see add_songs_to_session()
const SONGS_SOURCE: String = "songs"

var controller: SpotifyController
var image_cache: SpotifyImageCache
## Request queue of the views. Not one per view, as freeing an HTTPRequest mid-request blocks
## until it's done.
var view_api: SpotifyRequestQueue

var _command_api: SpotifyRequestQueue
var _stack: Array[SpotifyBrowserView] = []
var _search_view: SpotifySearchView = SpotifySearchView.new()
var _shown_before: bool = false
# Filling DreamDeck's window, see _set_maximized()
var _maximized: bool = false
var _restore_rect: Rect2i
# The window border, which reaches past the content
var _border: StyleBox
var _title_bar: SpotifyTitleBar
# Holds the title bar and the rest
var _frame_box: VBoxContainer = VBoxContainer.new()
# Where a title bar drag started, and the pointer's offset from the window's position
var _drag_start: Vector2
var _drag_offset: Vector2
# Track uri -> whether it's in the user's Liked Songs, as far as known
var _liked: Dictionary = {}
var _user_id: String = ""

var _view_parent: PanelContainer = PanelContainer.new()
var _back_button: Button = Button.new()
# Shown while the current view is outdated
var _refresh_button: Button = Button.new()
var _title_label: Label = SpotifyTapButton.create_label("", 24, 1.0)
var _toast_label: Label = SpotifyTapButton.create_label("", 16, 0.8)
var _toast_timer: Timer = Timer.new()
var _warning_label: Label = Label.new()
var _sidebar_scroll: ScrollContainer = ScrollContainer.new()
var _sidebar: VBoxContainer = VBoxContainer.new()
var _sidebar_group: ButtonGroup = ButtonGroup.new()
# The selected sidebar entry, and where the press on an entry started, see
# _on_sidebar_button_pressed()
var _sidebar_button: Button = null
var _sidebar_drag: SpotifyDragScroll
var _mini_player: SpotifyMiniPlayer

var _track_menu: PopupMenu = PopupMenu.new()
var _menu_actions: Array[Callable] = []
var _menu_track_uri: String = ""
# Set by a press that closed the track menu, until the next press
var _swallow_releases: bool = false

var _session_dialog: ConfirmationDialog = ConfirmationDialog.new()
var _session_only_add_button: Button
# What "Add to session" got pressed for and what's playing, while the dialog asks whether to add
# that too: {source, context_uri, track, same, shuffle, repeat}, see
# _on_player_for_session_response()
var _session_offer: Dictionary = {}

# Selected song rows of the current page, in the order they got selected
var _selected_rows: Array[SpotifyTrackRow] = []
var _last_tapped_row: SpotifyTrackRow = null
# Where a shift click's range starts: the last row selected by a plain tap
var _anchor_row: SpotifyTrackRow = null
var _last_tap_ticks: int = 0


func _init(spotify_controller: SpotifyController) -> void:
	# Hidden until open(), a new Window is visible by default
	visible = false
	controller = spotify_controller
	image_cache = controller.image_cache
	title = "Spotify"
	theme_type_variation = &"LargeWindow"
	min_size = MIN_SIZE
	close_requested.connect(hide)

	_command_api = controller.create_request_queue()
	add_child(_command_api)
	view_api = controller.create_request_queue()
	add_child(view_api)

	_mini_player = SpotifyMiniPlayer.new(self)
	theme = _create_theme()
	_build_ui()
	controller.authentication_changed.connect(_update_warning)
	_update_warning()

	_add_sidebar_entry("Search", func() -> SpotifyBrowserView: return _search_view)
	_add_sidebar_entry(
		"Recently played", func() -> SpotifyBrowserView: return SpotifyRecentlyPlayedView.new()
	)
	_add_sidebar_entry(
		"Liked Songs", func() -> SpotifyBrowserView: return SpotifyLikedSongsView.new()
	)
	_add_sidebar_entry(
		"Playlists",
		func() -> SpotifyBrowserView:
			return SpotifyLibraryGridView.new("Playlists", "/me/playlists?limit=50", "", "")
	)
	_add_sidebar_entry(
		"Albums",
		func() -> SpotifyBrowserView:
			return SpotifyLibraryGridView.new("Albums", "/me/albums?limit=50", "", "album")
	)
	_add_sidebar_entry(
		"Artists",
		func() -> SpotifyBrowserView:
			return SpotifyLibraryGridView.new(
				"Artists", "/me/following?type=artist&limit=50", "artists", ""
			)
	)
	_add_sidebar_entry("Queue", func() -> SpotifyBrowserView: return SpotifyQueueView.new())
	_add_sidebar_entry("Session", func() -> SpotifyBrowserView: return SpotifySessionView.new())
	controller.session.message.connect(show_toast)
	_set_root_view(_search_view)


func _ready() -> void:
	_set_up_title_bar()
	get_tree().root.size_changed.connect(_on_dreamdeck_resized)
	size_changed.connect(_on_size_changed)


## Shows the window, or brings it to the front if already shown.
func open() -> void:
	if not _shown_before:
		_shown_before = true
		popup_centered_ratio(SIZE_RATIO)
	else:
		show()
		_on_view_shown_again()
	grab_focus()
	if _current_view() == _search_view:
		_search_view.focus_search()


## Navigates to [param view], the back button returns to the current one.
func open_view(view: SpotifyBrowserView) -> void:
	clear_selection()
	if not _stack.is_empty():
		_stack.back().hide()
	_add_view(view)
	_stack.append(view)
	_update_top_bar()


## Opens the view matching an album, artist or playlist object, unless it's already shown.
func open_item(item: Dictionary) -> void:
	var id: String = str(item.get("id", ""))
	var type: String = str(item.get("type", ""))
	var key: String = "%s:%s" % [type, id]
	if id.is_empty() or (_current_view() and _current_view().item_key == key):
		return
	var create_view: Callable = _create_item_view.bind(type, id)
	var view: SpotifyBrowserView = create_view.call()
	if not view:
		return
	view.item_key = key
	view.recreate = create_view
	open_view(view)


## Reloads the current view, showing what the background checks of its cached data found.
func reload_view() -> void:
	var view: SpotifyBrowserView = _current_view()
	if view == _search_view:
		_search_view.reload()
		return
	if not view or not view.recreate.is_valid():
		return
	var new_view: SpotifyBrowserView = view.recreate.call()
	new_view.recreate = view.recreate
	new_view.item_key = view.item_key
	new_view.restore_scroll = view.scroll_vertical
	clear_selection()
	view.hide()
	view.queue_free()
	_stack[-1] = new_view
	_add_view(new_view)
	_update_top_bar()


func go_back() -> void:
	if _stack.size() <= 1:
		return
	clear_selection()
	_stack.pop_back().queue_free()
	_stack.back().show()
	_update_top_bar()
	_on_view_shown_again()


## Creates a row for [param track] with its menu hooked up. Tapping the row selects it,
## double tapping calls [param on_play], unless it's empty. [param extra_actions] gets called with
## the rows the menu acts on (the selection, or just this row) and returns more menu entries to
## show first, text -> Callable.
func create_track_row(
	track: Dictionary,
	index: int,
	show_cover: bool,
	on_play: Callable = Callable(),
	extra_actions: Callable = Callable()
) -> SpotifyTrackRow:
	var row: SpotifyTrackRow = SpotifyTrackRow.new(track, index, show_cover, image_cache)
	row.tapped.connect(_on_track_row_tapped.bind(row, on_play))
	row.tree_exiting.connect(_forget_row.bind(row))
	row.menu_requested.connect(show_track_menu.bind(on_play, extra_actions))
	return row


## Deselects all songs.
func clear_selection() -> void:
	for row in _selected_rows:
		row.selected = false
	_selected_rows.clear()
	_last_tapped_row = null
	_anchor_row = null


## Starts playback of [param context_uri] (an album, playlist or artist) at [param offset]
## ({"uri": ...} or {"position": ...}), or of [param uris] if there's no context. If that fails,
## [param fallback_uris] get played instead, unless empty.
func play(
	context_uri: String,
	offset: Dictionary = {},
	uris: PackedStringArray = [],
	fallback_uris: PackedStringArray = []
) -> void:
	var body: Dictionary = {}
	if not context_uri.is_empty():
		body["context_uri"] = context_uri
		if not offset.is_empty():
			body["offset"] = offset
	else:
		body["uris"] = Array(uris)
	var on_failed: Callable = Callable()
	if not fallback_uris.is_empty():
		on_failed = play.bind("", {}, fallback_uris)
	if controller.session.running:
		controller.session.stop()
		show_toast("Session stopped")
	send_player_command(
		"/me/player/play", HTTPClient.METHOD_PUT, JSON.stringify(body), "", on_failed
	)


## Plays the playable ones of [param tracks] in order, on their own without a context.
func play_tracks(tracks: Array) -> void:
	var uris: PackedStringArray = _playable_uris(tracks)
	if uris.is_empty():
		show_toast("Nothing to play")
		return
	play("", {}, uris)


## Adds the playable ones of [param tracks] to the playback queue, in order.
func add_to_queue(tracks: Array) -> void:
	var uris: PackedStringArray = _playable_uris(tracks)
	if uris.is_empty():
		show_toast("Nothing to add to the queue")
		return

	for i in uris.size():
		# Only the last one confirms, so adding a whole album doesn't flicker through messages
		var message: String = ""
		if i == uris.size() - 1:
			message = (
				"Added to queue" if uris.size() == 1 else "Added %d songs to queue" % uris.size()
			)
		send_player_command(
			"/me/player/queue?uri=" + uris[i].uri_encode(), HTTPClient.METHOD_POST, "", message
		)


## Adds [param tracks] to the session as songs of their own, see [method add_to_session].
func add_songs_to_session(tracks: Array) -> void:
	tracks = tracks.filter(
		func(track: Dictionary) -> bool:
			return SpotifyItems.is_playable(track) and track.get("type", "track") == "track"
	)
	if tracks.is_empty():
		show_toast("Nothing to add to the session")
		return
	if tracks.size() == 1:
		add_to_session(tracks[0])
		return
	add_to_session({"type": SONGS_SOURCE, "name": "%d songs" % tracks.size(), "tracks": tracks})


## Adds [param source] to the session, see [method SpotifySession.add]. Without a session yet,
## what's playing can go in first, see [member SpotifyController.session_first_add].
func add_to_session(source: Dictionary) -> void:
	var session: SpotifySession = controller.session
	if not session.is_empty() or controller.session_first_add == SpotifyController.FIRST_ADD_ONLY:
		_add_to_session_now(source)
		return
	_command_api.send_request("/me/player", _on_player_for_session_response.bind(source))


## Sends a playback command, see [method SpotifyRequestQueue.send_player_request].
## [param on_failed] replaces the error message if the command fails.
func send_player_command(
	endpoint: String,
	method: HTTPClient.Method,
	body: String = "",
	success_message: String = "",
	on_failed: Callable = Callable()
) -> void:
	_command_api.send_player_request(
		endpoint, _on_player_command_response.bind(success_message, on_failed), method, body
	)


## Remembers whether [param uris] are in the user's Liked Songs.
func mark_liked(uris: PackedStringArray, liked: bool) -> void:
	for uri in uris:
		_liked[uri] = liked


## Calls [param callback] with the user's id, empty if it couldn't be fetched.
func fetch_user_id(callback: Callable) -> void:
	if not _user_id.is_empty():
		callback.call(_user_id)
		return
	_command_api.send_request(
		"/me",
		func(response_code: int, data: Variant) -> void:
			if response_code == HTTPClient.RESPONSE_OK and typeof(data) == TYPE_DICTIONARY:
				_user_id = str(data.get("id", ""))
			if callback.is_valid():
				callback.call(_user_id)
	)


## Shows the actions for the track of [param row] at [param anchor] (a global rect, zero size
## for the cursor), [param on_play] plays it in its context. [param extra_actions]: see
## [method create_track_row].
func show_track_menu(
	row: SpotifyTrackRow, anchor: Rect2, on_play: Callable, extra_actions: Callable = Callable()
) -> void:
	var track: Dictionary = row.track
	_track_menu.clear()
	_menu_actions.clear()
	_menu_track_uri = str(track.get("uri", ""))
	# The selection only counts when the menu is opened on one of its songs
	var rows: Array[SpotifyTrackRow] = [row]
	if row.selected:
		rows = _selected_rows.duplicate()
	var tracks: Array[Dictionary] = []
	for menu_row in rows:
		tracks.append(menu_row.track)
	if extra_actions.is_valid():
		var actions: Dictionary = extra_actions.call(rows)
		for text: String in actions:
			_add_menu_action(text, _run_menu_action.bind(actions[text], row.selected))
	var count: int = tracks.size()
	var playable: bool = SpotifyItems.is_playable(track)
	if playable and on_play.is_valid():
		_add_menu_action("Play", on_play)
	if count > 1:
		_add_menu_action(
			"Play %d songs" % count, _run_menu_action.bind(play_tracks.bind(tracks), true)
		)
	if count > 1 or playable:
		_add_menu_action(
			"Add %d songs to queue" % count if count > 1 else "Add to queue",
			_run_menu_action.bind(add_to_queue.bind(tracks), row.selected)
		)
	# The session view offers its own, to put removed songs back
	var in_session: bool = _current_view() is SpotifySessionView
	if not in_session and (count > 1 or (playable and track.get("type", "track") == "track")):
		_add_menu_action(
			"Add %d songs to session" % count if count > 1 else "Add to session",
			_run_menu_action.bind(add_songs_to_session.bind(tracks), row.selected)
		)
	if playable and _menu_track_uri.begins_with("spotify:track:"):
		_add_liked_menu_item(_menu_track_uri)
	var album: Variant = track.get("album")
	if typeof(album) == TYPE_DICTIONARY and album.get("id"):
		_add_menu_action("Go to album", open_item.bind(album))
	for artist: Dictionary in track.get("artists", []):
		if artist.get("id"):
			_add_menu_action("Go to %s" % artist.get("name", "artist"), open_item.bind(artist))
	if _menu_actions.is_empty():
		return
	_track_menu.reset_size()

	# Below the anchor, or above it if there's no room below. Right aligned to a button, left
	# aligned to the cursor.
	var menu_size: Vector2 = Vector2(_track_menu.size)
	var menu_position: Vector2 = Vector2(anchor.end.x - menu_size.x, anchor.end.y)
	if anchor.size == Vector2.ZERO:
		menu_position.x = minf(anchor.position.x, size.x - menu_size.x)
	if menu_position.y + menu_size.y > size.y:
		menu_position.y = anchor.position.y - menu_size.y
	menu_position = menu_position.max(Vector2.ZERO)
	var menu_rect: Rect2i = Rect2i(Vector2i(menu_position), Vector2i(menu_size))
	if _track_menu.is_embedded():
		# popup_on_parent() only offsets native popups by the parent, embedded ones are
		# positioned in the embedder's coordinates
		menu_rect.position += position
		_track_menu.popup(menu_rect)
	else:
		_track_menu.popup_on_parent(menu_rect)


# Godot passes the click that closes the track menu on to whatever is below it, which would
# e.g. play the tapped song. Swallows that click until it's released.
# A click selects only the row, ctrl toggles it and shift adds the rows from the anchor to it.
# Touch has no modifier keys, so a tap toggles. A second tap right after plays the song.
func _on_track_row_tapped(row: SpotifyTrackRow, on_play: Callable) -> void:
	var press: InputEventMouseButton = row.press_event
	if (
		press.shift_pressed
		and is_instance_valid(_anchor_row)
		and _anchor_row.get_parent() == row.get_parent()
	):
		_select_range(_anchor_row, row)
		_last_tapped_row = null
		return
	var now: int = Time.get_ticks_msec()
	var double_tap: bool = row == _last_tapped_row and now - _last_tap_ticks <= DOUBLE_TAP_MS
	if press.device == InputEvent.DEVICE_ID_EMULATION or press.is_command_or_control_pressed():
		# The second tap undoes the first one's toggle
		_set_row_selected(row, not row.selected)
	elif not double_tap:
		clear_selection()
		_set_row_selected(row, true)
	if row.selected:
		_anchor_row = row
	_last_tapped_row = null if double_tap else row
	_last_tap_ticks = now
	if double_tap and on_play.is_valid():
		on_play.call()


# Selects the rows from [param from] to [param to] (siblings), adding them in list order.
func _select_range(from: SpotifyTrackRow, to: SpotifyTrackRow) -> void:
	var parent: Node = to.get_parent()
	var first: int = mini(from.get_index(), to.get_index())
	var last: int = maxi(from.get_index(), to.get_index())
	for i in range(first, last + 1):
		var row: SpotifyTrackRow = parent.get_child(i) as SpotifyTrackRow
		if row and not row.selected:
			_set_row_selected(row, true)


func _set_row_selected(row: SpotifyTrackRow, selected: bool) -> void:
	row.selected = selected
	_selected_rows.erase(row)
	if selected:
		_selected_rows.append(row)


# Drops a row that's leaving the tree, e.g. when a list gets rebuilt.
func _forget_row(row: SpotifyTrackRow) -> void:
	if row.selected:
		_set_row_selected(row, false)
	if row == _last_tapped_row:
		_last_tapped_row = null
	if row == _anchor_row:
		_anchor_row = null


static func _playable_uris(tracks: Array) -> PackedStringArray:
	var uris: PackedStringArray = []
	for track: Dictionary in tracks:
		if SpotifyItems.is_playable(track) and track.get("uri"):
			uris.append(str(track["uri"]))
	return uris


# Calls [param action], clearing the selection if it acted on it.
func _run_menu_action(action: Callable, on_selection: bool) -> void:
	if on_selection:
		clear_selection()
	action.call()


# A press outside the track menu only closes it. The menu hides deferred, so the press would reach
# the control under it, and swallowing only the release would leave that control held.
func _input(event: InputEvent) -> void:
	# Here rather than in _unhandled_input, the focused search field takes the key otherwise
	if event.is_action_pressed("ui_close_dialog"):
		hide()
		set_input_as_handled()
		return

	var mouse_event: InputEventMouseButton = event as InputEventMouseButton
	if (
		not event is InputEventScreenTouch
		and not (mouse_event and mouse_event.button_index <= MOUSE_BUTTON_MIDDLE)
	):
		return
	if event.pressed:
		_swallow_releases = _track_menu.visible
	# Releases until the next press, as a touch also sends an emulated mouse release
	if _swallow_releases:
		set_input_as_handled()


## Briefly shows [param text] in the top bar.
func show_toast(text: String) -> void:
	_toast_label.text = text
	_toast_label.visible = true
	_toast_timer.start(TOAST_DURATION)


func _create_theme() -> Theme:
	var browser_theme: Theme = SpotifyTheme.create()
	browser_theme.set_type_variation(ROW_BUTTON, "Button")
	for style_name in ["normal", "disabled", "focus"]:
		browser_theme.set_stylebox(style_name, ROW_BUTTON, StyleBoxEmpty.new())
	browser_theme.set_stylebox("hover", ROW_BUTTON, _create_rounded_style(ROW_HOVER_COLOR))
	for style_name in ["pressed", "hover_pressed"]:
		browser_theme.set_stylebox(style_name, ROW_BUTTON, _create_rounded_style(ROW_PRESSED_COLOR))
	return browser_theme


# Replaces Godot's title bar with SpotifyTitleBar, at the top of the content. Godot's frame
# stays, for the shadow and resizing by the edges. Overrides, not theme items, so the session
# dialog keeps Godot's title bar.
func _set_up_title_bar() -> void:
	var title_height: int = get_theme_constant("title_height")
	_border = get_theme_stylebox("embedded_border").duplicate()
	var flat_border: StyleBoxFlat = _border as StyleBoxFlat
	var border_top: float = 0.0
	if flat_border:
		# Its top margin held Godot's title bar
		flat_border.expand_margin_top = flat_border.expand_margin_bottom
		border_top = flat_border.expand_margin_top
	_title_bar = SpotifyTitleBar.new(
		title,
		LOGO,
		title_height - border_top,
		get_theme_font("title_font"),
		get_theme_font_size("title_font_size"),
		get_theme_color("title_color"),
		get_theme_icon("close"),
		get_theme_icon("close_pressed")
	)
	_title_bar.maximize_pressed.connect(func() -> void: _set_maximized(not _maximized))
	_title_bar.close_pressed.connect(hide)
	_title_bar.drag_started.connect(_on_title_drag_started)
	_title_bar.dragged.connect(_on_title_dragged)
	_frame_box.add_child(_title_bar)
	_frame_box.move_child(_title_bar, 0)

	for style_name in ["embedded_border", "embedded_unfocused_border"]:
		add_theme_stylebox_override(style_name, _border)
	add_theme_constant_override("title_height", 0)
	# Godot still draws its title and close icon, though they can't be clicked anymore
	add_theme_color_override("title_color", Color.TRANSPARENT)
	var blank: ImageTexture = ImageTexture.create_from_image(
		Image.create_empty(1, 1, false, Image.FORMAT_RGBA8)
	)
	add_theme_icon_override("close", blank)
	add_theme_icon_override("close_pressed", blank)


# Fills DreamDeck's window, or returns to the size and position from before.
func _set_maximized(maximized: bool) -> void:
	if maximized == _maximized:
		return
	_maximized = maximized
	_title_bar.maximized = maximized
	if maximized:
		_restore_rect = Rect2i(position, size)
		_fill_dreamdeck()
	else:
		position = _restore_rect.position
		size = _restore_rect.size


func _fill_dreamdeck() -> void:
	var rect: Rect2i = _get_maximized_rect()
	position = rect.position
	size = rect.size


# DreamDeck's window minus the border around the content.
func _get_maximized_rect() -> Rect2i:
	var area: Rect2 = get_tree().root.get_visible_rect()
	var margins: Rect2 = Rect2()
	var flat_border: StyleBoxFlat = _border as StyleBoxFlat
	if flat_border:
		margins = Rect2(
			flat_border.expand_margin_left,
			flat_border.expand_margin_top,
			flat_border.expand_margin_right,
			flat_border.expand_margin_bottom
		)
	var start: Vector2 = area.position + margins.position
	var end: Vector2 = area.end - margins.size
	return Rect2i(Vector2i(start.ceil()), Vector2i((end - start).floor()))


func _on_dreamdeck_resized() -> void:
	if _maximized:
		_fill_dreamdeck()


# Resizing it by hand ends filling DreamDeck's window
func _on_size_changed() -> void:
	if _maximized and size != _get_maximized_rect().size:
		_maximized = false
		_title_bar.maximized = false


# Never narrower than the content, which would cut off the title bar's buttons on the right. Not
# wrap_controls, that grows the height too while views fill.
func _update_min_width() -> void:
	min_size.x = maxi(MIN_SIZE.x, ceili(_frame_box.get_combined_minimum_size().x))


func _on_title_drag_started(pointer: Vector2) -> void:
	_drag_start = pointer
	_drag_offset = pointer - Vector2(position)


func _on_title_dragged(pointer: Vector2) -> void:
	if _maximized:
		# Not for the jitter of a double tap
		if pointer.distance_to(_drag_start) < SpotifyTapButton.DRAG_THRESHOLD:
			return
		# Restored under the pointer, at the same spot of the title bar
		var grab_ratio: float = _drag_offset.x / size.x
		_set_maximized(false)
		_drag_offset.x = grab_ratio * size.x
	var area: Rect2 = get_tree().root.get_visible_rect()
	var new_position: Vector2 = pointer - _drag_offset
	new_position.x = clampf(
		new_position.x,
		area.position.x - size.x + TITLE_BAR_KEPT_WIDTH,
		area.end.x - TITLE_BAR_KEPT_WIDTH
	)
	new_position.y = clampf(new_position.y, area.position.y, area.end.y - _title_bar.size.y)
	position = Vector2i(new_position)


func _create_rounded_style(color: Color) -> StyleBoxFlat:
	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = color
	style.set_corner_radius_all(CORNER_RADIUS)
	return style


func _build_ui() -> void:
	var margin: MarginContainer = MarginContainer.new()
	for side in ["margin_left", "margin_top", "margin_right", "margin_bottom"]:
		margin.add_theme_constant_override(side, 8)
	_frame_box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_frame_box.add_theme_constant_override("separation", 0)
	add_child(_frame_box)
	_frame_box.minimum_size_changed.connect(_update_min_width)
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_frame_box.add_child(margin)
	var vbox: VBoxContainer = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	margin.add_child(vbox)

	var top_bar: HBoxContainer = HBoxContainer.new()
	top_bar.add_theme_constant_override("separation", 12)
	vbox.add_child(top_bar)
	_back_button.text = "Back"
	_back_button.theme_type_variation = SpotifyTheme.PADDED_BUTTON
	_back_button.focus_mode = Control.FOCUS_NONE
	_back_button.custom_minimum_size = Vector2(96, 48)
	_back_button.pressed.connect(go_back)
	top_bar.add_child(_back_button)
	_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	top_bar.add_child(_title_label)
	SpotifyTapButton.keep_full_width(_toast_label)
	_toast_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_toast_label.visible = false
	top_bar.add_child(_toast_label)
	_refresh_button.text = "Refresh"
	_refresh_button.theme_type_variation = SpotifyTheme.PADDED_BUTTON
	_refresh_button.focus_mode = Control.FOCUS_NONE
	_refresh_button.custom_minimum_size = Vector2(96, 48)
	_refresh_button.visible = false
	_refresh_button.pressed.connect(reload_view)
	top_bar.add_child(_refresh_button)
	_toast_timer.one_shot = true
	_toast_timer.timeout.connect(func() -> void: _toast_label.visible = false)
	add_child(_toast_timer)

	_warning_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_warning_label.add_theme_color_override("font_color", Color.ORANGE)
	vbox.add_child(_warning_label)

	var body: HBoxContainer = HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 8)
	vbox.add_child(body)
	_sidebar_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_sidebar_scroll.custom_minimum_size.x = SIDEBAR_WIDTH
	_sidebar_drag = SpotifyDragScroll.attach(_sidebar_scroll)
	body.add_child(_sidebar_scroll)
	var sidebar_margin: MarginContainer = MarginContainer.new()
	sidebar_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sidebar_scroll.add_child(sidebar_margin)
	var scrollbar: VScrollBar = _sidebar_scroll.get_v_scroll_bar()
	scrollbar.visibility_changed.connect(
		func() -> void:
			sidebar_margin.add_theme_constant_override(
				"margin_right", SIDEBAR_SCROLLBAR_GAP if scrollbar.visible else 0
			)
	)
	_sidebar.add_theme_constant_override("separation", 4)
	sidebar_margin.add_child(_sidebar)
	_view_parent.add_theme_stylebox_override("panel", _create_rounded_style(CONTENT_COLOR))
	_view_parent.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(_view_parent)

	# Keeps the repeat button off the window's edge
	var mini_player_margin: MarginContainer = MarginContainer.new()
	mini_player_margin.add_theme_constant_override("margin_right", 4)
	mini_player_margin.add_child(_mini_player)
	vbox.add_child(mini_player_margin)

	_track_menu.add_theme_font_size_override("font_size", 20)
	_track_menu.add_theme_constant_override("v_separation", 16)
	_track_menu.id_pressed.connect(func(id: int) -> void: _menu_actions[id].call())
	add_child(_track_menu)

	_session_dialog.dialog_autowrap = true
	_session_only_add_button = _session_dialog.add_button("", true, "only_add")
	_session_dialog.get_label().add_theme_font_size_override("font_size", 18)
	for child in _session_dialog.get_ok_button().get_parent().get_children():
		if child is Button:
			child.theme_type_variation = SpotifyTheme.PADDED_BUTTON
			child.custom_minimum_size.y = 48
	_session_dialog.confirmed.connect(_on_session_offer_confirmed)
	_session_dialog.custom_action.connect(_on_session_offer_declined)
	_session_dialog.canceled.connect(func() -> void: _session_offer = {})
	add_child(_session_dialog)


# [param get_view] returns the view to show as the new root of the navigation.
func _add_sidebar_entry(text: String, get_view: Callable) -> void:
	var button: Button = Button.new()
	button.text = text
	button.toggle_mode = true
	button.theme_type_variation = SpotifyTheme.PADDED_BUTTON
	button.button_group = _sidebar_group
	button.focus_mode = Control.FOCUS_NONE
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.custom_minimum_size.y = 56
	button.add_theme_font_size_override("font_size", 18)
	if _sidebar.get_child_count() == 0:
		button.button_pressed = true
		_sidebar_button = button
	# Lets a drag starting on an entry scroll the sidebar
	button.mouse_filter = Control.MOUSE_FILTER_PASS
	button.pressed.connect(_on_sidebar_button_pressed.bind(button, get_view))
	_sidebar.add_child(button)


func _on_sidebar_button_pressed(button: Button, get_view: Callable) -> void:
	if _sidebar_drag.dragged:
		# A scroll drag, the press already moved the selection to this entry
		button.set_pressed_no_signal(false)
		_sidebar_button.set_pressed_no_signal(true)
		return
	_sidebar_button = button
	var view: SpotifyBrowserView = get_view.call()
	if view != _search_view:
		view.recreate = get_view
	_set_root_view(view)


# Replaces the whole navigation with [param view]. The search view is kept, the others freed.
func _set_root_view(view: SpotifyBrowserView) -> void:
	var was_current: bool = _current_view() == view
	clear_selection()
	for old_view in _stack:
		if old_view == _search_view:
			old_view.hide()
		elif old_view != view:
			old_view.queue_free()
	_stack = [view]
	var shown_before: bool = view.get_parent() != null
	if not shown_before:
		_add_view(view)
	view.show()
	_update_top_bar()
	# Kept from before, like the search view. Already on screen, it only gets checked.
	if was_current:
		view.check_for_changes()
	elif shown_before:
		_on_view_shown_again()


func _add_view(view: SpotifyBrowserView) -> void:
	view.browser = self
	view.title_changed.connect(func(_title: String) -> void: _update_top_bar())
	view.outdated_changed.connect(_update_top_bar)
	_view_parent.add_child(view)


# For the current view after it was hidden. A pending refresh gets loaded right away, it can't
# move anything under the user's finger yet.
func _on_view_shown_again() -> void:
	if _current_view().outdated:
		reload_view()
	else:
		_current_view().check_for_changes()


func _create_item_view(type: String, id: String) -> SpotifyBrowserView:
	match type:
		"album":
			return SpotifyAlbumView.new(id)
		"artist":
			return SpotifyArtistView.new(id)
		"playlist":
			return SpotifyPlaylistView.new(id)
	return null


func _current_view() -> SpotifyBrowserView:
	return null if _stack.is_empty() else _stack.back()


func _update_top_bar() -> void:
	_back_button.disabled = _stack.size() <= 1
	_title_label.text = _current_view().title if _current_view() else ""
	_refresh_button.visible = _current_view() != null and _current_view().outdated


func _update_warning() -> void:
	if not controller.is_authenticated():
		_warning_label.text = "Connect a Spotify account in the Spotify plugin settings."
	elif controller.needs_reauthentication():
		_warning_label.text = (
			"Spotify needs to be authorized again for the browser, "
			+ "open the Spotify plugin settings to do so."
		)
	else:
		_warning_label.text = ""
	_warning_label.visible = not _warning_label.text.is_empty()


func _add_menu_action(text: String, action: Callable) -> void:
	_track_menu.add_item(text, _menu_actions.size())
	_menu_actions.append(action)


# A check item showing whether [param uri] is liked, disabled until that's known.
func _add_liked_menu_item(uri: String) -> void:
	var index: int = _menu_actions.size()
	_track_menu.add_check_item("Liked", index)
	_menu_actions.append(_toggle_liked.bind(uri))
	if _liked.has(uri):
		_track_menu.set_item_checked(index, _liked[uri])
		return
	_track_menu.set_item_disabled(index, true)
	_command_api.send_request(
		"/me/library/contains?uris=" + uri.uri_encode(), _on_liked_check_response.bind(uri, index)
	)


func _on_liked_check_response(
	response_code: int, data: Variant, uri: String, menu_index: int
) -> void:
	if (
		response_code == HTTPClient.RESPONSE_OK
		and typeof(data) == TYPE_ARRAY
		and not data.is_empty()
	):
		_liked[uri] = bool(data[0])
	# The menu may have been closed or opened for another track in the meantime
	if not _track_menu.visible or _menu_track_uri != uri:
		return
	_track_menu.set_item_checked(menu_index, _liked.get(uri, false))
	_track_menu.set_item_disabled(menu_index, false)


func _toggle_liked(uri: String) -> void:
	var liked: bool = not _liked.get(uri, false)
	var method: HTTPClient.Method = HTTPClient.METHOD_PUT if liked else HTTPClient.METHOD_DELETE
	_command_api.send_request(
		"/me/library?uris=" + uri.uri_encode(), _on_toggle_liked_response.bind(uri, liked), method
	)


func _on_toggle_liked_response(response_code: int, data: Variant, uri: String, liked: bool) -> void:
	if response_code < 200 or response_code >= 300:
		show_toast(SpotifyRequestQueue.error_text(response_code, data))
		return
	_liked[uri] = liked
	# So Liked Songs gets checked even if it was just loaded
	controller.response_cache.expire()
	show_toast("Added to Liked Songs" if liked else "Removed from Liked Songs")


func _on_player_for_session_response(response_code: int, data: Variant, source: Dictionary) -> void:
	var track: Dictionary = {}
	var context_uri: String = ""
	var shuffle: bool = false
	var repeat: String = "off"
	if response_code == HTTPClient.RESPONSE_OK and typeof(data) == TYPE_DICTIONARY:
		shuffle = bool(data.get("shuffle_state", false))
		repeat = str(data.get("repeat_state", "off"))
		var item: Variant = data.get("item")
		if typeof(item) == TYPE_DICTIONARY and item.get("type") == "track":
			track = item
		if typeof(data.get("context")) == TYPE_DICTIONARY:
			context_uri = str(data["context"].get("uri", ""))
	var session: SpotifySession = controller.session
	# Something may have been added while waiting for Spotify
	if track.is_empty() or not session.is_empty():
		_add_to_session_now(source)
		return
	if not SpotifySession.is_context_supported(context_uri):
		# Played on its own or e.g. from an artist, then only the song goes in
		context_uri = ""

	var offer: Dictionary = {
		"source": source,
		"context_uri": context_uri,
		"track": track,
		"same": _is_playing_source(source, context_uri, track),
		"shuffle": shuffle,
		"repeat": repeat,
	}
	if offer["same"] and not controller.session_auto_start:
		# Without starting, there's nothing to ask about
		_add_to_session_now(source)
		return
	if controller.session_first_add == SpotifyController.FIRST_ADD_PLAYING:
		_start_session_with_playing(offer)
		return
	var context_type: String = context_uri.get_slice(":", 1)
	var album: Variant = track.get("album")
	if (
		context_type == "album"
		and typeof(album) == TYPE_DICTIONARY
		and album.get("uri") == context_uri
	):
		_show_session_offer(offer, str(album.get("name", "")))
	elif context_type in ["album", "playlist"]:
		# The player state doesn't name the context, and a song played from the queue keeps the
		# context it was queued during, so the song's album may be another one
		var url: String = "/albums/%s" if context_type == "album" else "/playlists/%s?fields=name"
		_command_api.send_request(
			url % context_uri.get_slice(":", 2), _on_playing_context_response.bind(offer)
		)
	else:
		_show_session_offer(offer, "")


func _on_playing_context_response(response_code: int, data: Variant, offer: Dictionary) -> void:
	var context_name: String = offer["context_uri"].get_slice(":", 1).capitalize()
	if response_code == HTTPClient.RESPONSE_OK and typeof(data) == TYPE_DICTIONARY:
		context_name = str(data.get("name", context_name))
	_show_session_offer(offer, context_name)


# Whether [param source] is what's playing: the playing album, playlist or Liked Songs, or the
# song playing on its own.
func _is_playing_source(source: Dictionary, context_uri: String, track: Dictionary) -> bool:
	if context_uri.is_empty():
		return source.get("uri") == track.get("uri")
	if source.get("type") == "collection":
		return context_uri.ends_with(":collection")
	return source.get("uri") == context_uri


# Shows the session as it would become with what's playing added first. [param context_name] is
# the name of the playing album or playlist.
func _show_session_offer(offer: Dictionary, context_name: String) -> void:
	if not controller.session.is_empty():
		_add_to_session_now(offer["source"])
		return
	_session_offer = offer

	var track: Dictionary = offer["track"]
	var playing: String = "%s (song)" % str(track.get("name", ""))
	match offer["context_uri"].get_slice(":", 1):
		"album":
			playing = "%s (album)" % context_name
		"playlist":
			playing = "%s (playlist)" % context_name
		_:
			if offer["context_uri"].ends_with(":collection"):
				playing = "Liked Songs"

	var settings_hint: String = "A default for this can be set in the Spotify plugin settings, on the Session tab."
	if offer["same"]:
		_session_dialog.title = "Start from what's playing?"
		_session_dialog.dialog_text = (
			"Your session would start with:\n1. %s\n\n%s" % [playing, settings_hint]
		)
		_session_dialog.ok_button_text = "Start from here"
		_session_only_add_button.text = "Only add"
	else:
		var source: Dictionary = offer["source"]
		_session_dialog.title = "Add what's playing too?"
		_session_dialog.dialog_text = (
			"Your session would be:\n1. %s\n2. %s\n\n%s"
			% [playing, _describe_session_source(source), settings_hint]
		)
		_session_dialog.ok_button_text = "Add both"
		var source_name: String = _source_name(source)
		if source_name.length() > SESSION_BUTTON_NAME_LENGTH:
			source_name = source_name.left(SESSION_BUTTON_NAME_LENGTH - 1).strip_edges() + "…"
		_session_only_add_button.text = 'Only add "%s"' % source_name
		if source.get("type") == SONGS_SOURCE:
			_session_only_add_button.text = "Only add the %s" % source_name

	var dialog_size: Vector2i = Vector2i(mini(SESSION_DIALOG_WIDTH, size.x - 32), 0)
	@warning_ignore("integer_division")
	var dialog_position: Vector2i = Vector2i((size.x - dialog_size.x) / 2, size.y / 3)
	if _session_dialog.is_embedded():
		# Embedded dialogs are positioned in the embedder's coordinates, like the track menu
		dialog_position += position
	_session_dialog.popup(Rect2i(dialog_position, dialog_size))


func _source_name(source: Dictionary) -> String:
	if source.get("type") == "collection":
		return "Liked Songs"
	return str(source.get("name", ""))


# How [param source] shows in the list of the session offer, e.g. "Abbey Road (album)".
func _describe_session_source(source: Dictionary) -> String:
	match source.get("type"):
		"track":
			return "%s (song)" % _source_name(source)
		"album", "playlist":
			return "%s (%s)" % [_source_name(source), source["type"]]
	return _source_name(source)


func _on_session_offer_confirmed() -> void:
	var offer: Dictionary = _session_offer
	_session_offer = {}
	if not offer.is_empty():
		_start_session_with_playing(offer)


# Adds the picked item before starting, so with repeat on the session can't go around a lone
# playing song before the picked item is in.
func _start_session_with_playing(offer: Dictionary) -> void:
	var session: SpotifySession = controller.session
	if not offer["same"] and _add_source(offer["source"]) == 0:
		return
	session.apply_spotify_options(offer["shuffle"], offer["repeat"])
	var start: bool = controller.session_auto_start
	if session.start_from_playing(offer["context_uri"], offer["track"], start):
		show_toast("Session started" if start else "Added to session")
	elif offer["same"]:
		_add_to_session_now(offer["source"])
	else:
		show_toast("Added to session")


func _on_session_offer_declined(_action: StringName) -> void:
	_session_dialog.hide()
	var offer: Dictionary = _session_offer
	_session_offer = {}
	if not offer.is_empty():
		_add_to_session_now(offer["source"])


func _add_to_session_now(source: Dictionary) -> void:
	var added: int = _add_source(source)
	if added > 0:
		show_toast("Added to session" if added == 1 else "Added %d songs to session" % added)


# Adds [param source] to the session, the songs of a SONGS_SOURCE one by one. Returns how many
# items got added.
func _add_source(source: Dictionary) -> int:
	if source.get("type") != SONGS_SOURCE:
		return 1 if controller.session.add(source) else 0
	var added: int = 0
	for track: Dictionary in source["tracks"]:
		if controller.session.add(track):
			added += 1
	return added


func _on_player_command_response(
	response_code: int, data: Variant, success_message: String, on_failed: Callable
) -> void:
	if response_code >= 200 and response_code < 300:
		controller.playback_commanded.emit()
		if not success_message.is_empty():
			show_toast(success_message)
		return
	if on_failed.is_valid():
		on_failed.call()
	else:
		show_toast(SpotifyRequestQueue.error_text(response_code, data))

