class_name SpotifySearchView
extends SpotifyBrowserView
## Searches songs, artists, albums and playlists while typing.

const SEARCH_DELAY: float = 0.4
# Spotify caps search at 10 results per type and request
const PAGE_SIZE: int = 10
const TYPES: Array[String] = ["track", "artist", "album", "playlist"]
const SECTION_TITLES: Dictionary = {
	"track": "Songs", "artist": "Artists", "album": "Albums", "playlist": "Playlists"
}

var _search_edit: LineEdit = LineEdit.new()
var _delay_timer: Timer = Timer.new()
var _sections: Dictionary = {}  # type -> ResultSection
# The query the shown results belong to, responses for older queries get dropped
var _query: String = ""


func _load_view() -> void:
	title = "Search"

	_search_edit.placeholder_text = "Songs, artists, albums or playlists"
	_search_edit.clear_button_enabled = true
	_search_edit.custom_minimum_size.y = 48
	_search_edit.add_theme_font_size_override("font_size", 20)
	_search_edit.text_changed.connect(func(_text: String) -> void: _delay_timer.start())
	_search_edit.text_submitted.connect(_on_search_submitted)
	content.add_child(_search_edit)

	_delay_timer.one_shot = true
	_delay_timer.wait_time = SEARCH_DELAY
	_delay_timer.timeout.connect(_search)
	add_child(_delay_timer)

	for type in TYPES:
		var section: ResultSection = ResultSection.new(SECTION_TITLES[type], type == "track")
		section.more_requested.connect(_on_more_requested.bind(type))
		content.add_child(section)
		_sections[type] = section


func focus_search() -> void:
	_search_edit.grab_focus()


## Searches again, showing the results the background check cached.
func reload() -> void:
	_search(true)


# Searches again even for the same text, e.g. to retry after an error.
func _on_search_submitted(_text: String) -> void:
	_delay_timer.stop()
	_search(true)


func _search(force: bool = false) -> void:
	var query: String = _search_edit.text.strip_edges()
	if query == _query and not force:
		return
	_query = query
	forget_shown()
	for section: ResultSection in _sections.values():
		section.reset()
	if query.is_empty():
		show_message("")
		return

	show_message("Searching...")
	var url: String = (
		"/search?q=%s&type=%s&limit=%d" % [query.uri_encode(), ",".join(TYPES), PAGE_SIZE]
	)
	cached_request(url, _on_search_response.bind(query))


func _on_search_response(response_code: int, data: Variant, query: String) -> void:
	if query != _query:
		return
	if response_code != HTTPClient.RESPONSE_OK or typeof(data) != TYPE_DICTIONARY:
		show_error(response_code, data)
		return

	show_message("")
	var found: bool = false
	for type in TYPES:
		found = _add_page(type, data.get(type + "s")) or found
	if not found:
		show_message("No results")


func _on_more_requested(type: String) -> void:
	var section: ResultSection = _sections[type]
	section.set_loading(true)
	cached_request(section.next_url, _on_more_response.bind(type, _query))


func _on_more_response(response_code: int, data: Variant, type: String, query: String) -> void:
	if query != _query:
		return
	_sections[type].set_loading(false)
	if response_code != HTTPClient.RESPONSE_OK or typeof(data) != TYPE_DICTIONARY:
		browser.show_toast(SpotifyRequestQueue.error_text(response_code, data))
		return
	_add_page(type, data.get(type + "s"))


# Adds the items of a search paging object to its section, returns whether there were any.
func _add_page(type: String, page: Variant) -> bool:
	if typeof(page) != TYPE_DICTIONARY:
		return false
	var section: ResultSection = _sections[type]
	section.next_url = str(page["next"]) if page.get("next") != null else ""
	var added: bool = false
	for item: Variant in page.get("items", []):
		# Results can contain null entries, e.g. for unavailable playlists
		if typeof(item) != TYPE_DICTIONARY:
			continue
		section.add_item(_create_result(type, item, section.item_count()))
		added = true
	section.update()
	return added


func _create_result(type: String, item: Dictionary, index: int) -> Control:
	if type == "track":
		var play: Callable = browser.play.bind("", {}, PackedStringArray([item.get("uri", "")]))
		return browser.create_track_row(item, index, true, play)

	var tile: SpotifyMediaTile = SpotifyMediaTile.new(
		item, SpotifyItems.describe(item), browser.image_cache
	)
	tile.tapped.connect(browser.open_item.bind(item))
	return tile


## A titled group of results with a "Show more" button.
class ResultSection:
	extends VBoxContainer

	signal more_requested

	var next_url: String = ""

	var _items: Container
	var _more_button: Button = Button.new()

	func _init(section_title: String, as_list: bool) -> void:
		add_theme_constant_override("separation", 4)
		visible = false
		var header: Label = SpotifyTapButton.create_label(section_title, 22, 1.0)
		add_child(header)
		if as_list:
			_items = VBoxContainer.new()
		else:
			_items = HFlowContainer.new()
		add_child(_items)
		_more_button.text = "Show more"
		_more_button.flat = true
		_more_button.focus_mode = Control.FOCUS_NONE
		_more_button.custom_minimum_size.y = 48
		_more_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		_more_button.pressed.connect(func() -> void: more_requested.emit())
		add_child(_more_button)

	func reset() -> void:
		next_url = ""
		set_loading(false)
		for child in _items.get_children():
			_items.remove_child(child)
			child.queue_free()
		update()

	func add_item(item: Control) -> void:
		_items.add_child(item)

	func item_count() -> int:
		return _items.get_child_count()

	func set_loading(loading: bool) -> void:
		_more_button.disabled = loading

	func update() -> void:
		visible = item_count() > 0
		_more_button.visible = not next_url.is_empty()
