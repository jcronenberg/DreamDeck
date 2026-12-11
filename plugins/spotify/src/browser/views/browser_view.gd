class_name SpotifyBrowserView
extends ScrollContainer
## Base for the pages of [SpotifyBrowserWindow].
##
## Subclasses fill [member content] in [method _load_view], which runs once the view entered the
## tree. Paged lists use [method request_pages], which loads further pages when scrolled near
## the end.

## Emitted when the view's title becomes known, e.g. once an album loaded.
signal title_changed(new_title: String)

const LOAD_MORE_DISTANCE: float = 600.0

var title: String = "":
	set(value):
		title = value
		title_changed.emit(value)
var browser: SpotifyBrowserWindow
## "type:id" of the album, artist or playlist shown, empty for other views.
var item_key: String = ""
## The view's own request queue, so requests of views navigated away from get dropped with them.
var api: SpotifyRequestQueue
var content: VBoxContainer = VBoxContainer.new()

var _message_label: Label = null
var _next_page_url: String = ""
var _page_callback: Callable
# Key the paging object is nested under in page responses, empty if it's the response itself
var _page_key: String = ""
var _loading_page: bool = false


func _ready() -> void:
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL

	var margin: MarginContainer = MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side in ["margin_left", "margin_top", "margin_right", "margin_bottom"]:
		margin.add_theme_constant_override(side, 16)
	add_child(margin)
	content.add_theme_constant_override("separation", 8)
	margin.add_child(content)

	api = browser.controller.create_request_queue()
	add_child(api)

	get_v_scroll_bar().value_changed.connect(func(_value: float) -> void: _check_load_more())
	SpotifyDragScroll.attach(self)
	_load_view()


## Overwrite to request and build the view's content.
func _load_view() -> void:
	pass


## Shows [param text] below the content, e.g. "Loading..." or an error. Empty hides it.
func show_message(text: String) -> void:
	if not _message_label:
		_message_label = Label.new()
		_message_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_message_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_message_label.modulate.a = 0.6
		content.add_child(_message_label)
	content.move_child(_message_label, -1)
	_message_label.text = text
	_message_label.visible = not text.is_empty()


## Shows the error for a failed request.
func show_error(response_code: int, data: Variant) -> void:
	show_message(SpotifyRequestQueue.error_text(response_code, data))


## Loads the paging object at [param url] and every further page once scrolled near the end,
## calling [param on_page] with each page's items. [param page_key] is the key the paging object
## is nested under in the response, if it is.
func request_pages(url: String, on_page: Callable, page_key: String = "") -> void:
	_page_callback = on_page
	_page_key = page_key
	_request_page(url)


## Handles a paging object that came embedded in another response, e.g. an album's tracks.
func handle_page(page: Variant, on_page: Callable) -> void:
	_page_callback = on_page
	_page_key = ""
	_on_page_response(HTTPClient.RESPONSE_OK, page)


func _request_page(url: String) -> void:
	_loading_page = true
	show_message("Loading...")
	api.send_request(url, _on_page_response)


func _on_page_response(response_code: int, data: Variant) -> void:
	_loading_page = false
	if not _page_key.is_empty() and typeof(data) == TYPE_DICTIONARY:
		data = data.get(_page_key)
	if response_code != HTTPClient.RESPONSE_OK or typeof(data) != TYPE_DICTIONARY:
		_next_page_url = ""
		_on_page_error(response_code, data)
		return
	show_message("")
	_next_page_url = str(data["next"]) if data.get("next") != null else ""
	_page_callback.call(data.get("items", []))
	# The new rows only get their size next frame, and may not fill the view yet
	if not get_tree().process_frame.is_connected(_check_load_more):
		get_tree().process_frame.connect(_check_load_more, CONNECT_ONE_SHOT)


## Overwrite to handle a failed page request differently.
func _on_page_error(response_code: int, data: Variant) -> void:
	show_error(response_code, data)


func _check_load_more() -> void:
	if _loading_page or _next_page_url.is_empty() or not is_visible_in_tree():
		return
	var bar: VScrollBar = get_v_scroll_bar()
	if bar.value + bar.page >= bar.max_value - LOAD_MORE_DISTANCE:
		_request_page(_next_page_url)
