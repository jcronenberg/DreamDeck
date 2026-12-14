class_name PluginIndex
extends Node
## The plugins offered by the official index and the additional indexes from the settings.
##
## Nothing is fetched at startup, [method fetch] runs when the plugin browser opens. Each index is
## cached, so the last fetched copy is shown while fetching and offline.

## Emitted when the entries or the fetch state changed.
signal changed
## Emitted when the icon at [param url] finished loading.
signal icon_loaded(url: String)

const OFFICIAL_URL: String = "https://github.com/jcronenberg/DreamDeck-plugins/releases/download/index/index.json"
const FORMAT: int = 1
const TIMEOUT: float = 20.0
const MAX_INDEX_SIZE: int = 4 << 20
const MAX_ICON_SIZE: int = 1 << 20
## Icons larger than this, in pixels, aren't shown.
const MAX_ICON_DIMENSION: int = 1024
# Host suffixes that only resolve in a local network.
const LOCAL_HOST_SUFFIXES: Array[String] = [".local", ".lan", ".home.arpa", ".internal"]

# Parsed index data by URL, from the cache or the last fetch.
var _indexes: Dictionary[String, Dictionary] = {}
var _entries: Dictionary[String, Entry] = {}
# Error messages of the last fetch by index URL.
var _errors: Dictionary[String, String] = {}
var _running_fetches: int = 0
var _icons: Dictionary[String, Texture2D] = {}
var _icon_requests: Array[String] = []
# Icons that failed to load, so they aren't fetched again on every refresh of the list.
var _failed_icons: Array[String] = []


## The URLs of all indexes, official first. Earlier indexes win when two offer the same plugin.
static func get_urls() -> Array[String]:
	var urls: Array[String] = [OFFICIAL_URL]
	for url in ConfigLoader.config.get_object("plugin_index_urls").get_value():
		if url not in urls:
			urls.append(url)
	return urls


## The platform builds are made for, in Godot's feature tag naming, e.g. `linux.x86_64`.
static func get_platform() -> String:
	return "%s.%s" % [OS.get_name().to_lower(), Engine.get_architecture_name()]


## Compares dotted version numbers, which may have a test build suffix like `1.2.3-dev.abc1234`.
## Negative if [param a] is older than [param b], 0 if they're equal, positive if it's newer.
static func compare_versions(a: String, b: String) -> int:
	var a_parts: PackedStringArray = a.get_slice("-", 0).split(".")
	var b_parts: PackedStringArray = b.get_slice("-", 0).split(".")
	for i in maxi(a_parts.size(), b_parts.size()):
		var a_part: int = a_parts[i].to_int() if i < a_parts.size() else 0
		var b_part: int = b_parts[i].to_int() if i < b_parts.size() else 0
		if a_part != b_part:
			return signi(a_part - b_part)
	# A test build comes before the release of its version, so the release is offered as an update.
	return int(b.contains("-")) - int(a.contains("-"))


## The host of [param url], e.g. `github.com`.
static func get_host(url: String) -> String:
	return url.get_slice("://", 1).get_slice("/", 0)


## Whether [param url] may be used as an index: https, or http in the local network. A network
## attacker could swap the plugins of an http index, checksums included.
static func is_index_url_allowed(url: String) -> bool:
	if url.begins_with("https://"):
		return true
	return url.begins_with("http://") and is_local_host(get_host(url))


## Whether [param host], which may include a port, is in the local network.
static func is_local_host(host: String) -> bool:
	host = host.to_lower()
	if host.begins_with("["):
		var ipv6: String = host.trim_prefix("[").get_slice("]", 0)
		return ipv6 == "::1" or ipv6.substr(0, 2) in ["fc", "fd"] or ipv6.begins_with("fe80:")
	host = host.get_slice(":", 0)
	if host.is_valid_ip_address():
		return _is_local_ipv4(host)
	if host == "localhost" or "." not in host:
		return true
	return LOCAL_HOST_SUFFIXES.any(func(suffix: String) -> bool: return host.ends_with(suffix))


static func _is_local_ipv4(address: String) -> bool:
	var octets: PackedStringArray = address.split(".")
	var second: int = octets[1].to_int()
	match octets[0].to_int():
		10, 127:
			return true
		172:
			return second >= 16 and second <= 31
		192:
			return second == 168
		169:
			return second == 254
	return false


## Fetches all indexes. Until they arrive, the cached copies are used.
func fetch() -> void:
	_load_cached()
	if _running_fetches > 0:
		return

	for url in get_urls():
		if not is_index_url_allowed(url):
			_errors[url] = "%s isn't https, plain http is only allowed in the local network" % url
			continue
		var http: HTTPRequest = _create_request(MAX_INDEX_SIZE)
		http.request_completed.connect(_on_index_fetched.bind(url, http))
		if http.request(url) != OK:
			_errors[url] = "Invalid URL %s" % url
			http.queue_free()
			continue
		_running_fetches += 1
	changed.emit()


func is_fetching() -> bool:
	return _running_fetches > 0


## Error messages of the last fetch by index URL.
func get_errors() -> Dictionary[String, String]:
	var errors: Dictionary[String, String] = {}
	for url in get_urls():
		if _errors.has(url):
			errors[url] = _errors[url]
	return errors


## Whether any index was fetched or cached.
func has_data() -> bool:
	return not _indexes.is_empty()


## The plugins that can be offered on this OS, sorted by name.
func get_entries() -> Array[Entry]:
	var entries: Array[Entry] = []
	for entry in _entries.values():
		if entry.is_os_allowed():
			entries.append(entry)
	entries.sort_custom(
		func(a: Entry, b: Entry) -> bool:
			return a.plugin_name.naturalnocasecmp_to(b.plugin_name) < 0
	)
	return entries


## The entry of the plugin in [param dir_name], null if no index offers it.
func get_entry(dir_name: String) -> Entry:
	return _entries.get(dir_name)


## The icon at [param url] if it's loaded, otherwise null and it starts loading, see
## [signal icon_loaded].
func get_icon(url: String) -> Texture2D:
	if url.is_empty() or url in _failed_icons:
		return null
	if _icons.has(url):
		return _icons[url]

	var extension: String = url.get_slice("?", 0).get_slice("#", 0).get_extension().to_lower()
	var path: String = _get_cache_dir().path_join("icon_%s.%s" % [url.sha256_text(), extension])
	if FileAccess.file_exists(path):
		var texture: Texture2D = _load_icon(FileAccess.get_file_as_bytes(path), extension)
		if texture:
			_icons[url] = texture
			return texture

	if url not in _icon_requests:
		_icon_requests.append(url)
		var http: HTTPRequest = _create_request(MAX_ICON_SIZE)
		http.request_completed.connect(_on_icon_fetched.bind(url, path, extension, http))
		if http.request(url) != OK:
			_icon_requests.erase(url)
			_failed_icons.append(url)
			http.queue_free()
	return null


func _on_index_fetched(
	result: int,
	response_code: int,
	_headers: PackedStringArray,
	body: PackedByteArray,
	url: String,
	http: HTTPRequest
) -> void:
	http.queue_free()
	_running_fetches -= 1

	var data: Dictionary = {}
	if result != HTTPRequest.RESULT_SUCCESS:
		_errors[url] = "Couldn't reach %s" % get_host(url)
	elif response_code != HTTPClient.RESPONSE_OK:
		_errors[url] = "%s answered %d" % [get_host(url), response_code]
	else:
		data = _parse_index(body.get_string_from_utf8())
		if data.is_empty():
			_errors[url] = "%s sent an invalid plugin index" % get_host(url)

	if not data.is_empty():
		_errors.erase(url)
		_indexes[url] = data
		var file: FileAccess = FileAccess.open(_get_index_cache_path(url), FileAccess.WRITE)
		if file:
			file.store_buffer(body)
	elif _indexes.has(url):
		_errors[url] += ", showing the last fetched list"

	_rebuild()
	changed.emit()


func _on_icon_fetched(
	result: int,
	response_code: int,
	_headers: PackedStringArray,
	body: PackedByteArray,
	url: String,
	path: String,
	extension: String,
	http: HTTPRequest
) -> void:
	http.queue_free()
	_icon_requests.erase(url)
	var texture: Texture2D = (
		_load_icon(body, extension)
		if result == HTTPRequest.RESULT_SUCCESS and response_code == HTTPClient.RESPONSE_OK
		else null
	)
	if not texture:
		_failed_icons.append(url)
		return
	_icons[url] = texture
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file:
		file.store_buffer(body)
	icon_loaded.emit(url)


func _create_request(size_limit: int) -> HTTPRequest:
	var http: HTTPRequest = HTTPRequest.new()
	http.timeout = TIMEOUT
	# The size limit only applies to the compressed body.
	http.accept_gzip = false
	http.body_size_limit = size_limit
	add_child(http)
	return http


# Only PNG and SVG, whose size can be checked before decoding, as decoding a huge image would
# freeze or crash DreamDeck.
func _load_icon(data: PackedByteArray, extension: String) -> Texture2D:
	var image: Image = Image.new()
	var err: Error = ERR_FILE_UNRECOGNIZED
	match extension:
		"png":
			# The width and height are big endian at bytes 16 and 20, in the IHDR chunk.
			if data.size() < 24:
				return null
			var width: int = (data[16] << 24) | (data[17] << 16) | (data[18] << 8) | data[19]
			var height: int = (data[20] << 24) | (data[21] << 16) | (data[22] << 8) | data[23]
			if maxi(width, height) > MAX_ICON_DIMENSION:
				return null
			err = image.load_png_from_buffer(data)
		"svg":
			var size: float = _get_svg_size(data.get_string_from_utf8())
			if size <= 0.0:
				return null
			# Rendered large enough for the plugin panel's 200px icon.
			err = image.load_svg_from_buffer(data, minf(4.0, MAX_ICON_DIMENSION / size))
	if err != OK:
		return null
	return ImageTexture.create_from_image(image)


# The larger side of the SVG in svg, from width and height or the viewBox. 0 if it isn't stated in
# pixels, as other units would make the rendered size unpredictable.
func _get_svg_size(svg: String) -> float:
	var match_result: RegExMatch = RegEx.create_from_string("<svg\\b[^>]*>").search(svg)
	if not match_result:
		return 0.0
	var tag: String = match_result.get_string()
	var sides: Array[float] = []
	for attribute in ["width", "height"]:
		match_result = RegEx.create_from_string("\\s%s=[\"']([^\"']*)[\"']" % attribute).search(tag)
		if not match_result:
			continue
		var value: String = match_result.get_string(1).strip_edges().trim_suffix("px")
		if not value.is_valid_float():
			return 0.0
		sides.append(value.to_float())
	if sides.size() < 2:
		match_result = RegEx.create_from_string("viewBox=[\"']([^\"']*)[\"']").search(tag)
		if not match_result:
			return 0.0
		var view_box: String = match_result.get_string(1).replace(",", " ")
		var values: PackedStringArray = view_box.split(" ", false)
		if values.size() != 4:
			return 0.0
		sides = [values[2].to_float(), values[3].to_float()]
	return maxf(sides[0], sides[1])


func _load_cached() -> void:
	for url in get_urls():
		if _indexes.has(url) or not FileAccess.file_exists(_get_index_cache_path(url)):
			continue
		var data: Dictionary = _parse_index(
			FileAccess.get_file_as_string(_get_index_cache_path(url))
		)
		if not data.is_empty():
			_indexes[url] = data
	_rebuild()


func _rebuild() -> void:
	_entries.clear()
	var taken_names: Array[String] = []
	for url in get_urls():
		if not _indexes.has(url):
			continue
		var plugins: Dictionary = _indexes[url]["plugins"]
		for dir_name in plugins:
			var entry: Entry = Entry.parse(str(dir_name), plugins[dir_name], url)
			if not entry or _entries.has(entry.dir_name):
				continue
			var names: Array[String] = entry.get_names()
			if names.any(func(entry_name: String) -> bool: return entry_name in taken_names):
				continue
			_entries[entry.dir_name] = entry
			taken_names.append_array(names)


func _parse_index(text: String) -> Dictionary:
	var data: Variant = JSON.parse_string(text)
	if (
		typeof(data) != TYPE_DICTIONARY
		or int(data.get("format", 0)) != FORMAT
		or typeof(data.get("plugins")) != TYPE_DICTIONARY
	):
		return {}
	return data


func _get_cache_dir() -> String:
	return PluginCoordinator.get_cache_dir("plugin_browser")


func _get_index_cache_path(url: String) -> String:
	return _get_cache_dir().path_join("index_%s.json" % url.sha256_text())


## A plugin offered by an index.
class Entry:
	## The plugin's dir name, which it's installed under.
	var dir_name: String
	var plugin_name: String
	var previous_names: Array[String] = []
	var description: String
	var icon_url: String
	var allow_os: Array[String] = []
	## The URL of the index offering it.
	var index_url: String
	## Newest first.
	var releases: Array[Release] = []

	## Returns null if [param data] isn't a valid entry.
	static func parse(entry_dir_name: String, data: Variant, entry_index_url: String) -> Entry:
		if (
			typeof(data) != TYPE_DICTIONARY
			or not InstalledPlugins.is_valid_dir_name(entry_dir_name)
			or typeof(data.get("name")) != TYPE_STRING
			or typeof(data.get("versions")) != TYPE_ARRAY
		):
			return null

		var entry: Entry = Entry.new()
		entry.dir_name = entry_dir_name
		entry.plugin_name = data["name"]
		entry.description = str(data.get("description", ""))
		entry.icon_url = str(data.get("icon", ""))
		entry.index_url = entry_index_url
		if typeof(data.get("previous_names")) == TYPE_ARRAY:
			for previous_name in data["previous_names"]:
				entry.previous_names.append(str(previous_name))
		if typeof(data.get("allow_os")) == TYPE_ARRAY:
			for os_name in data["allow_os"]:
				entry.allow_os.append(str(os_name))
		for release_data in data["versions"]:
			var release: Release = Release.parse(release_data)
			if release:
				entry.releases.append(release)
		entry.releases.sort_custom(
			func(a: Release, b: Release) -> bool:
				return PluginIndex.compare_versions(a.version, b.version) > 0
		)
		return entry

	func get_names() -> Array[String]:
		var names: Array[String] = [plugin_name]
		names.append_array(previous_names)
		return names

	func is_os_allowed() -> bool:
		return allow_os.is_empty() or OS.get_name() in allow_os

	func is_official() -> bool:
		return index_url == PluginIndex.OFFICIAL_URL

	## The newest release this DreamDeck can install, null if there's none.
	func get_installable() -> Release:
		for release in releases:
			if release.is_api_compatible() and not release.find_asset().is_empty():
				return release
		return null

	## Why no release can be installed.
	func get_unavailable_reason() -> String:
		if releases.is_empty():
			return "No release available"
		if not releases.any(func(release: Release) -> bool: return release.is_api_compatible()):
			return "Needs a newer DreamDeck"
		if releases.any(func(release: Release) -> bool: return release.has_platform()):
			return "Not available for this Godot version"
		return "Not available for %s" % PluginIndex.get_platform()


## A version of a plugin with its builds.
class Release:
	var version: String
	var min_api_version: String
	## Dictionaries with url, sha256, size, platform and godot.
	var assets: Array[Dictionary] = []

	## Returns null if [param data] isn't a valid release.
	static func parse(data: Variant) -> Release:
		if typeof(data) != TYPE_DICTIONARY or typeof(data.get("version")) != TYPE_STRING:
			return null
		var release: Release = Release.new()
		release.version = data["version"]
		release.min_api_version = str(data.get("min_api_version", ""))
		if typeof(data.get("assets")) == TYPE_ARRAY:
			for asset in data["assets"]:
				if (
					typeof(asset) == TYPE_DICTIONARY
					and typeof(asset.get("url")) == TYPE_STRING
					and typeof(asset.get("sha256")) == TYPE_STRING
					and typeof(asset.get("platform")) == TYPE_STRING
					and typeof(asset.get("godot")) == TYPE_STRING
				):
					release.assets.append(asset)
		return release

	func is_api_compatible() -> bool:
		return PluginCoordinator.is_api_compatible(min_api_version)

	## Whether there's a build for this platform, for any Godot version.
	func has_platform() -> bool:
		return assets.any(
			func(asset: Dictionary) -> bool:
				return asset["platform"] in ["any", PluginIndex.get_platform()]
		)

	## The build this DreamDeck can install, empty if there's none. Prefers the newest Godot
	## version it can load.
	func find_asset() -> Dictionary:
		var best: Dictionary = {}
		for asset in assets:
			if (
				asset["platform"] not in ["any", PluginIndex.get_platform()]
				or not InstalledPlugins.is_godot_version_compatible(asset["godot"])
			):
				continue
			if best.is_empty() or PluginIndex.compare_versions(asset["godot"], best["godot"]) > 0:
				best = asset
		return best
