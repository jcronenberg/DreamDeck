class_name SpotifyImageCache
extends Node
## Downloads cover images with a few parallel requests, keeps them on disk and keeps recently used
## ones in memory.
##
## Cover urls point to fixed images, so cached ones never need checking for changes.

const MAX_PARALLEL_DOWNLOADS: int = 8
# By size rather than count, since a panel's large covers take up to 25 times a small one's
const MAX_CACHED_BYTES: int = 128 << 20

# url -> Texture2D, in least to most recently used order
var _textures: Dictionary = {}
var _cached_bytes: int = 0
# url -> Array[Callable] waiting for it
var _waiting: Dictionary = {}
var _download_queue: Array[String] = []
var _idle_requests: Array[HTTPRequest] = []
var _disk: SpotifyDiskCache = SpotifyDiskCache.new(
	PluginCoordinator.get_cache_dir("Spotify Images")
)
# url -> WorkerThreadPool task loading it from disk
var _disk_tasks: Dictionary = {}


func _ready() -> void:
	for i in MAX_PARALLEL_DOWNLOADS:
		var http_request: HTTPRequest = HTTPRequest.new()
		http_request.timeout = SpotifyRequestQueue.REQUEST_TIMEOUT
		# Low processor mode spaces frames out, without threads a download only advances once per
		# frame
		http_request.use_threads = true
		add_child(http_request)
		_idle_requests.append(http_request)


func _exit_tree() -> void:
	for task: int in _disk_tasks.values():
		WorkerThreadPool.wait_for_task_completion(task)
	_disk_tasks.clear()
	_disk.finish()


## Without the disk cache covers are only kept in memory.
func set_disk_enabled(enabled: bool) -> void:
	_disk.set_enabled(enabled)


## The disk space the cached covers may take.
func set_max_disk_bytes(max_bytes: int) -> void:
	_disk.set_max_bytes(max_bytes)


## Calls [param callback] with the texture for [param url] once available. Never called if the
## download fails. Without a callback the texture only gets loaded, to have it ready.
func fetch(url: String, callback: Callable = Callable()) -> void:
	if url.is_empty():
		return
	if _textures.has(url):
		var texture: Texture2D = _textures[url]
		# Re-insert to mark it as most recently used
		_textures.erase(url)
		_textures[url] = texture
		if callback.is_valid():
			callback.call(texture)
		return

	if _waiting.has(url):
		_waiting[url].append(callback)
		return
	_waiting[url] = [callback]
	if _disk.has(url):
		# Decoding takes a few milliseconds per cover, too long for a page of them on one frame
		_disk_tasks[url] = WorkerThreadPool.add_task(_load_from_disk.bind(url, _disk.path_for(url)))
		return
	_download_queue.append(url)
	_start_downloads()


## Loads [param url] into [param target], unless the target got another url assigned in the
## meantime (e.g. a reused row) or got freed.
func fetch_into(url: String, target: TextureRect) -> void:
	target.set_meta("cover_url", url)
	# Capturing the target itself errors on call once it's freed, a WeakRef doesn't
	var target_ref: WeakRef = weakref(target)
	fetch(
		url,
		func(texture: Texture2D) -> void:
			var current: TextureRect = target_ref.get_ref()
			if current and current.get_meta("cover_url", "") == url:
				current.texture = texture
	)


# Runs in a worker thread.
func _load_from_disk(url: String, path: String) -> void:
	var image: Image = null
	if FileAccess.file_exists(path):
		image = _decode(FileAccess.get_file_as_bytes(path))
	_on_disk_loaded.call_deferred(url, image)


func _on_disk_loaded(url: String, image: Image) -> void:
	# Already waited for when leaving the tree
	if not _disk_tasks.has(url):
		return
	WorkerThreadPool.wait_for_task_completion(_disk_tasks[url])
	_disk_tasks.erase(url)
	if image:
		_add_texture(url, image)
		return
	# Trimmed in the meantime, or unreadable
	_download_queue.append(url)
	_start_downloads()


func _start_downloads() -> void:
	while not _idle_requests.is_empty() and not _download_queue.is_empty():
		var url: String = _download_queue.pop_front()
		var http_request: HTTPRequest = _idle_requests.pop_back()
		var on_completed: Callable = _on_download_completed.bind(url, http_request)
		http_request.request_completed.connect(on_completed, CONNECT_ONE_SHOT)
		if http_request.request(url) != OK:
			http_request.request_completed.disconnect(on_completed)
			_idle_requests.append(http_request)
			_waiting.erase(url)


func _on_download_completed(
	result: int,
	response_code: int,
	_headers: PackedStringArray,
	body: PackedByteArray,
	url: String,
	http_request: HTTPRequest
) -> void:
	_idle_requests.append(http_request)

	var image: Image = null
	if result == HTTPRequest.RESULT_SUCCESS and response_code == HTTPClient.RESPONSE_OK:
		image = _decode(body)
	if image:
		_disk.write(url, body)
		_add_texture(url, image)
		_start_downloads()
		return

	_waiting.erase(url)
	if OS.has_feature("editor"):
		push_warning(
			"Failed to load Spotify image %s (result %d, code %d)" % [url, result, response_code]
		)
	_start_downloads()


# Caches [param image] and hands it to the callbacks waiting for [param url].
func _add_texture(url: String, image: Image) -> void:
	var callbacks: Array = _waiting.get(url, [])
	_waiting.erase(url)
	var texture: ImageTexture = ImageTexture.create_from_image(image)
	_textures[url] = texture
	_cached_bytes += _byte_size(texture)
	while _cached_bytes > MAX_CACHED_BYTES and _textures.size() > 1:
		var oldest: String = _textures.keys()[0]
		_cached_bytes -= _byte_size(_textures[oldest])
		_textures.erase(oldest)
	for callback: Callable in callbacks:
		if callback.is_valid():
			callback.call(texture)


func _byte_size(texture: Texture2D) -> int:
	return texture.get_width() * texture.get_height() * 4


static func _decode(data: PackedByteArray) -> Image:
	if data.size() < 12:
		return null
	var image: Image = Image.new()
	var error: Error = ERR_FILE_UNRECOGNIZED
	if data[0] == 0xFF and data[1] == 0xD8:
		error = image.load_jpg_from_buffer(data)
	elif data[0] == 0x89 and data[1] == 0x50:
		error = image.load_png_from_buffer(data)
	elif data.slice(8, 12).get_string_from_ascii() == "WEBP":
		error = image.load_webp_from_buffer(data)
	return image if error == OK else null
