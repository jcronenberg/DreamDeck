class_name SpotifyArtistView
extends SpotifyBrowserView
## An artist and their albums, singles and compilations.
##
## Spotify removed the artist top tracks endpoint for personal apps, so "Play" plays the artist
## context instead, which Spotify fills with their popular songs.

const PAGE_SIZE: int = 20

var _artist_id: String
var _header: SpotifyViewHeader = SpotifyViewHeader.new()
var _albums: HFlowContainer = HFlowContainer.new()


func _init(artist_id: String) -> void:
	_artist_id = artist_id


func _load_view() -> void:
	title = "Artist"
	_header.visible = false
	content.add_child(_header)
	content.add_child(SpotifyTapButton.create_label("Discography", 22, 1.0))
	content.add_child(_albums)
	show_message("Loading...")
	api.send_request("/artists/" + _artist_id, _on_artist_response)
	request_pages(
		(
			"/artists/%s/albums?include_groups=album,single,compilation&limit=%d"
			% [_artist_id, PAGE_SIZE]
		),
		_add_albums
	)


func _on_artist_response(response_code: int, data: Variant) -> void:
	if response_code != HTTPClient.RESPONSE_OK or typeof(data) != TYPE_DICTIONARY:
		show_error(response_code, data)
		return
	title = str(data.get("name", "Artist"))
	_header.set_item(data, "Artist", browser.image_cache)
	_header.add_action("Play", browser.play.bind("spotify:artist:" + _artist_id))
	_header.visible = true


func _add_albums(albums: Array) -> void:
	for album: Variant in albums:
		if typeof(album) != TYPE_DICTIONARY:
			continue
		var tile: SpotifyMediaTile = SpotifyMediaTile.new(
			album, SpotifyItems.describe(album, false), browser.image_cache
		)
		tile.tapped.connect(browser.open_item.bind(album))
		_albums.add_child(tile)
