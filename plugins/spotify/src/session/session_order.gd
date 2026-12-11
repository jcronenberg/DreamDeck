class_name SpotifySessionOrder
extends RefCounted
## The play order of a [SpotifySession]: passes through its tracks, how far they played and how
## far they were handed to Spotify's queue.
##
## Entries are {"key": "<item uid>:<track index>", "uri": ...}. Each pass plays every track once,
## in list order or shuffled. A shuffled pass keeps the previous pass's second half out of its
## first half, so no track comes back sooner than half a session later.

var entries: Array[Dictionary] = []
## Index of the playing entry, -1 before the session started.
var position: int = -1
## Index of the last entry handed to Spotify, the playing one included. The entries after
## [member position] up to this one are pending: queued in Spotify, not played yet.
var fed_until: int = -1
## Index of the first entry of the latest pass.
var pass_start: int = 0
var shuffle: bool = false
var repeat: bool = false
## How many entries got dropped from the front so far, so indices can be kept across that.
var dropped: int = 0
# Uris of the previous pass's second half
var _previous_tail: PackedStringArray = []


func is_started() -> bool:
	return position >= 0 and position < entries.size()


func has_pending() -> bool:
	return fed_until > position


func pending_count() -> int:
	return maxi(fed_until - position, 0)


## The playing entry, empty before the start.
func current() -> Dictionary:
	return entries[position] if is_started() else {}


## Starts over with a new first pass through [param tracks] (the session's playable tracks in
## list order), beginning with the entry of [param first_key] if it's given and found. The first
## entry counts as fed, since starting plays it.
func restart(tracks: Array[Dictionary], first_key: String = "") -> void:
	entries = []
	position = -1
	fed_until = -1
	pass_start = 0
	_previous_tail = []
	if not first_key.is_empty():
		for track in tracks:
			if track["key"] == first_key:
				entries.append(track)
				position = 0
				fed_until = 0
				break
	rebuild(tracks)
	if not entries.is_empty():
		position = 0
		fed_until = 0


## Starts a new pass with the entry of [param first_key] playing, followed by [param queued]:
## entries already in Spotify's queue, which play next anyway. The rest continues after
## [param first_key] in list order, or shuffled.
func jump(tracks: Array[Dictionary], first_key: String, queued: Array[Dictionary]) -> void:
	var first: Dictionary = {}
	for track in tracks:
		if track["key"] == first_key:
			first = track
			break
	if first.is_empty():
		return
	entries = [first]
	for entry in queued:
		if entry["key"] != first_key:
			entries.append(entry)
	position = 0
	fed_until = entries.size() - 1
	pass_start = 0
	_previous_tail = []
	rebuild(tracks, first_key)


## Rebuilds the unfed rest of the latest pass after [param tracks] or the shuffle setting
## changed. Tracks fed in this pass don't come again in it. In list order the rest continues
## after [param anchor_key], by default the last fed entry.
func rebuild(tracks: Array[Dictionary], anchor_key: String = "") -> void:
	var keep: int = maxi(fed_until + 1, pass_start)
	entries.resize(mini(keep, entries.size()))
	var played: Dictionary = {}
	for i in range(pass_start, entries.size()):
		played[entries[i]["key"]] = true

	if shuffle:
		var rest: Array[Dictionary] = []
		for track in tracks:
			if not played.has(track["key"]):
				rest.append(track)
		rest.shuffle()
		entries.append_array(rest)
		_spread_pass_start(entries.size() - rest.size())
		return

	# In list order after the last fed track, or from the top if that's gone
	var start: int = 0
	if anchor_key.is_empty() and entries.size() > pass_start:
		anchor_key = entries.back()["key"]
	if not anchor_key.is_empty():
		for i in tracks.size():
			if tracks[i]["key"] == anchor_key:
				start = i + 1
				break
	for i in range(start, tracks.size()):
		if not played.has(tracks[i]["key"]):
			entries.append(tracks[i])


## The next entry to hand to Spotify, marked as fed. Starts a new pass if the latest one is fed
## completely and the session repeats. Empty once the session is through.
func feed_next(tracks: Array[Dictionary]) -> Dictionary:
	if fed_until + 1 >= entries.size():
		if not repeat or tracks.is_empty():
			return {}
		_start_pass(tracks)
		if fed_until + 1 >= entries.size():
			return {}
	fed_until += 1
	return entries[fed_until]


## Takes back the entries from [param index] on, after handing them to Spotify failed.
## [param index] counts [member dropped] entries too.
func unfeed(index: int) -> void:
	fed_until = maxi(mini(fed_until, index - dropped - 1), position)


## The index of the entry with [param uri] where playback can be expected: a pending one, the
## current one or the one before it (after skipping back). -1 if it's none of them.
func find_playing(uri: String) -> int:
	for i in range(position + 1, mini(fed_until + 1, entries.size())):
		if entries[i]["uri"] == uri:
			return i
	for i in [position, position - 1]:
		if i >= 0 and i < entries.size() and entries[i]["uri"] == uri:
			return i
	return -1


func to_dict() -> Dictionary:
	return {
		"entries": entries,
		"position": position,
		"fed_until": fed_until,
		"pass_start": pass_start,
		"shuffle": shuffle,
		"repeat": repeat,
		"previous_tail": _previous_tail,
	}


func load_dict(data: Dictionary) -> void:
	entries = []
	for entry: Variant in data.get("entries", []):
		if typeof(entry) == TYPE_DICTIONARY and entry.has("key") and entry.has("uri"):
			entries.append({"key": str(entry["key"]), "uri": str(entry["uri"])})
	position = clampi(int(data.get("position", -1)), -1, entries.size() - 1)
	fed_until = clampi(int(data.get("fed_until", -1)), position, entries.size() - 1)
	pass_start = clampi(int(data.get("pass_start", 0)), 0, entries.size())
	shuffle = bool(data.get("shuffle", false))
	repeat = bool(data.get("repeat", false))
	_previous_tail = PackedStringArray(data.get("previous_tail", []))


func _start_pass(tracks: Array[Dictionary]) -> void:
	@warning_ignore("integer_division")
	var tail_size: int = (entries.size() - pass_start) / 2
	_previous_tail = []
	for i in range(entries.size() - tail_size, entries.size()):
		_previous_tail.append(entries[i]["uri"])

	# Only the playing entry and the one before it are still needed
	var drop: int = mini(pass_start, maxi(position - 1, 0))
	if drop > 0:
		entries = entries.slice(drop)
		position -= drop
		fed_until -= drop
		dropped += drop
	pass_start = entries.size()
	rebuild(tracks)


# Swaps tracks of the previous pass's second half out of the latest pass's first half, into
# random later slots. Only entries from [param first_free] on can move, the others are fed.
func _spread_pass_start(first_free: int) -> void:
	if _previous_tail.is_empty():
		return
	var tail: Dictionary = {}
	for uri in _previous_tail:
		tail[uri] = true
	@warning_ignore("integer_division")
	var half_end: int = pass_start + (entries.size() - pass_start) / 2

	var targets: Array[int] = []
	for i in range(maxi(half_end, first_free), entries.size()):
		if not tail.has(entries[i]["uri"]):
			targets.append(i)
	targets.shuffle()
	for i in range(first_free, half_end):
		if targets.is_empty():
			return
		if tail.has(entries[i]["uri"]):
			var j: int = targets.pop_back()
			var entry: Dictionary = entries[i]
			entries[i] = entries[j]
			entries[j] = entry
