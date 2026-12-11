class_name SpotifyLibraryGridView
extends SpotifyBrowserView
## A grid of the user's saved playlists, albums or followed artists.

var _url: String
var _response_page_key: String
var _entry_key: String
var _grid: HFlowContainer = HFlowContainer.new()


## [param page_key]: key the paging object is nested under in the response, if it is.
## [param entry_key]: key the album/playlist/artist is nested under in each entry, if it is.
func _init(view_title: String, url: String, page_key: String, entry_key: String) -> void:
	title = view_title
	_url = url
	_response_page_key = page_key
	_entry_key = entry_key


func _load_view() -> void:
	content.add_child(_grid)
	request_pages(_url, _add_items, _response_page_key)


func _add_items(entries: Array) -> void:
	for entry: Variant in entries:
		var item: Variant = entry
		if not _entry_key.is_empty() and typeof(entry) == TYPE_DICTIONARY:
			item = entry.get(_entry_key)
		if typeof(item) != TYPE_DICTIONARY:
			continue
		var tile: SpotifyMediaTile = SpotifyMediaTile.new(
			item, SpotifyItems.describe(item), browser.image_cache
		)
		tile.tapped.connect(browser.open_item.bind(item))
		_grid.add_child(tile)
	if _grid.get_child_count() == 0 and _next_page_url.is_empty():
		show_message("Nothing here yet")
