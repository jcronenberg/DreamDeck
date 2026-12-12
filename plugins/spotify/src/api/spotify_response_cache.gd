class_name SpotifyResponseCache
extends Node
## Spotify api responses kept on disk, so the browser can show pages right away and check for
## changes in the background.
##
## The request queues live here rather than in the views: freeing an HTTPRequest mid-request
## blocks until it's done, which stalled quickly switching between pages.

## Emitted when a background check found the response for [param url] (absolute) changed.
signal changed(url: String)

## Within this long after a response got stored, it's taken as current without asking Spotify
## again, e.g. when a page gets reopened from its refresh button.
const FRESH_MS: int = 10000
# Unused fields that change often, they'd make unchanged pages count as changed
const IGNORED_KEYS: Array[String] = ["available_markets", "popularity", "followers", "snapshot_id"]

var _disk: SpotifyDiskCache
# Absolute url -> Time.get_ticks_msec() it was last stored at
var _stored_ticks: Dictionary = {}
var _load_api: SpotifyRequestQueue
# Separate, so checks don't hold up loading what isn't cached
var _check_api: SpotifyRequestQueue
# Absolute url -> Array[Callable] waiting for it to load
var _waiting: Dictionary = {}
# Increased by clear(), answers to requests sent before don't get stored
var _generation: int = 0


func _init(controller: SpotifyController, dir: String) -> void:
	_disk = SpotifyDiskCache.new(dir)
	_load_api = controller.create_request_queue()
	add_child(_load_api)
	_check_api = controller.create_request_queue()
	add_child(_check_api)


func _exit_tree() -> void:
	_disk.finish()


## Calls [param callback] with (response_code: int, data: Variant) for the GET request to
## [param url] (see [method SpotifyRequestQueue.send_request]). If cached, right away, and Spotify
## gets asked in the background, see [signal changed].
func request(url: String, callback: Callable) -> void:
	url = SpotifyRequestQueue.absolute_url(url)
	var cached: Variant = get_data(url)
	if cached == null:
		_load(url, callback)
		return
	check(url)
	callback.call(HTTPClient.RESPONSE_OK, cached)


## Asks Spotify in the background whether the cached response for [param url] changed, see
## [signal changed]. Skipped if it was stored within [constant FRESH_MS].
func check(url: String) -> void:
	url = SpotifyRequestQueue.absolute_url(url)
	if _disk.has(url) and not is_fresh(url) and not _check_api.is_pending(url):
		_check_api.send_request(url, _on_check_response.bind(url, _generation))


## Drops the callbacks of [param requester] waiting for loads, and the loads that aren't sent
## yet and nothing else waits for.
func cancel(requester: Object) -> void:
	for url: String in _waiting.keys():
		var callbacks: Array = _waiting[url].filter(
			func(callback: Callable) -> bool: return callback.get_object() != requester
		)
		_waiting[url] = callbacks
		if callbacks.is_empty():
			_load_api.cancel(url)
			# A load already sent keeps its entry, its answer still gets stored
			if not _load_api.is_pending(url):
				_waiting.erase(url)


## The cached response for [param url], null if there's none.
func get_data(url: String) -> Variant:
	var text: String = _disk.read_text(SpotifyRequestQueue.absolute_url(url))
	return null if text.is_empty() else JSON.parse_string(text)


## Whether the cached response for [param url] got stored within [constant FRESH_MS].
func is_fresh(url: String) -> bool:
	url = SpotifyRequestQueue.absolute_url(url)
	return _stored_ticks.has(url) and Time.get_ticks_msec() - _stored_ticks[url] < FRESH_MS


## Caches [param data] as the response for [param url]. Returns whether it differs from the
## cached one, or there was none.
func store(url: String, data: Variant) -> bool:
	url = SpotifyRequestQueue.absolute_url(url)
	var text: String = JSON.stringify(_strip(data))
	var is_changed: bool = text != _disk.read_text(url)
	# Written even if unchanged, the trim deletes the least recently written files
	_disk.write(url, text.to_utf8_buffer())
	_stored_ticks[url] = Time.get_ticks_msec()
	return is_changed


## Without the cache every request loads from Spotify, see [method SpotifyDiskCache.set_enabled].
func set_enabled(enabled: bool) -> void:
	_disk.set_enabled(enabled)


## The disk space the cached responses may take.
func set_max_bytes(max_bytes: int) -> void:
	_disk.set_max_bytes(max_bytes)


## Makes every response get checked again next time, e.g. after changing the library.
func expire() -> void:
	_stored_ticks.clear()


## Deletes all responses, e.g. when another account got connected.
func clear() -> void:
	_generation += 1
	_check_api.clear()
	_stored_ticks.clear()
	_disk.clear()


# A load gets shared by everything requesting its url meanwhile. Sent again if the queue dropped
# it without an answer, which it does while no account is connected.
func _load(url: String, callback: Callable) -> void:
	var callbacks: Array = _waiting.get(url, [])
	callbacks.append(callback)
	_waiting[url] = callbacks
	if not _load_api.is_pending(url):
		_load_api.send_request(url, _on_load_response.bind(url, _generation))


# Stored even if nothing waits for it anymore, it got loaded anyway.
func _on_load_response(response_code: int, data: Variant, url: String, generation: int) -> void:
	var callbacks: Array = _waiting.get(url, [])
	_waiting.erase(url)
	if response_code == HTTPClient.RESPONSE_OK and data != null and generation == _generation:
		store(url, data)
	for callback: Callable in callbacks:
		if callback.is_valid():
			callback.call(response_code, data)


# Failed checks keep the cached response, it's the best there is.
func _on_check_response(response_code: int, data: Variant, url: String, generation: int) -> void:
	if response_code != HTTPClient.RESPONSE_OK or data == null or generation != _generation:
		return
	# A response trimmed (or the cache turned off) in the meantime isn't a change
	var was_cached: bool = _disk.has(url)
	if store(url, data) and was_cached:
		changed.emit(url)


static func _strip(data: Variant) -> Variant:
	if typeof(data) == TYPE_DICTIONARY:
		var stripped: Dictionary = {}
		for key: Variant in data:
			if not key in IGNORED_KEYS:
				stripped[key] = _strip(data[key])
		return stripped
	if typeof(data) == TYPE_ARRAY:
		var stripped: Array = []
		for value: Variant in data:
			stripped.append(_strip(value))
		return stripped
	return data
