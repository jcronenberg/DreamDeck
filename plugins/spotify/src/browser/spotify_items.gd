class_name SpotifyItems
extends RefCounted
## Helpers for reading Spotify Web API objects (tracks, albums, artists, playlists).


## The url of the smallest image in [param images] that is at least [param min_size] pixels
## wide, or the largest one if none is. Empty if there are no images.
static func image_url(images: Variant, min_size: int) -> String:
	if typeof(images) != TYPE_ARRAY:
		return ""
	var best_url: String = ""
	var best_width: int = -1
	var largest_url: String = ""
	var largest_width: int = -1
	for image: Dictionary in images:
		# Some images (e.g. of user playlists) come without a size
		var width: int = int(image["width"]) if image.get("width") != null else 0
		if width > largest_width:
			largest_url = str(image.get("url", ""))
			largest_width = width
		if width >= min_size and (best_width < 0 or width < best_width):
			best_url = str(image.get("url", ""))
			best_width = width
	return best_url if not best_url.is_empty() else largest_url


## The cover of a track (its album's images) or of an album/artist/playlist.
static func cover_url(item: Dictionary, min_size: int) -> String:
	if item.has("album"):
		return image_url(item["album"].get("images"), min_size)
	return image_url(item.get("images"), min_size)


## Comma separated names of [param item]'s artists.
static func artist_names(item: Dictionary) -> String:
	var names: PackedStringArray = []
	for artist: Dictionary in item.get("artists", []):
		names.append(str(artist.get("name", "")))
	return ", ".join(names)


static func format_duration(ms: int) -> String:
	@warning_ignore("integer_division")
	var total_seconds: int = maxi(ms, 0) / 1000
	@warning_ignore("integer_division")
	return "%d:%02d" % [total_seconds / 60, total_seconds % 60]


## The year part of an album's release_date.
static func release_year(album: Dictionary) -> String:
	return str(album.get("release_date", "")).get_slice("-", 0)


## Whether [param track] can be played or queued, local files and unavailable tracks can't.
static func is_playable(track: Dictionary) -> bool:
	return not track.get("is_local", false) and track.get("is_playable", true) != false


## A short description of an album, artist or playlist, e.g. for the subtitle of a tile.
static func describe(item: Dictionary, include_artists: bool = true) -> String:
	var parts: PackedStringArray = []
	match item.get("type"):
		"album":
			parts.append(str(item.get("album_type", "album")).capitalize())
			parts.append(release_year(item))
			if include_artists:
				parts.append(artist_names(item))
		"artist":
			parts.append("Artist")
		"playlist":
			var owner: Variant = item.get("owner")
			if typeof(owner) == TYPE_DICTIONARY and owner.get("display_name"):
				parts.append("By " + str(owner["display_name"]))
			else:
				parts.append("Playlist")
		_:
			parts.append(artist_names(item))
	var non_empty: PackedStringArray = []
	for part in parts:
		if not part.is_empty():
			non_empty.append(part)
	return " · ".join(non_empty)
