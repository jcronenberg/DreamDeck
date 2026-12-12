class_name SpotifyRequestQueue
extends Node
## Sends Spotify api requests one at a time, in order.
##
## Every user of the api gets its own queue, so e.g. a slow browser page load can't hold up the
## panel's playback commands, while requests within one queue keep their order. The access token
## is shared through [SpotifyController].

## Without it a request that never gets an answer would hold up its queue for good.
const REQUEST_TIMEOUT: float = 20.0
# Longer waits get reported to the callback as a 429 instead of stalling the queue
const MAX_RATE_LIMIT_WAIT: float = 30.0
const MAX_RATE_LIMIT_RETRIES: int = 3

var _controller: SpotifyController
var _queue: Array[Request] = []
var _active_request: Request = null
var _waiting_for_token: bool = false
var _rate_limited: bool = false
var _http_request: HTTPRequest = HTTPRequest.new()


func _init(controller: SpotifyController) -> void:
	_controller = controller
	_http_request.timeout = REQUEST_TIMEOUT
	# Low processor mode spaces frames out, without threads a request only advances once per frame
	_http_request.use_threads = true
	_http_request.request_completed.connect(_on_request_completed)
	add_child(_http_request)


## Queues a request. [param url] can be relative to the api base url. [param callback] gets
## called with (response_code: int, parsed_json: Variant), the code is 0 if the request failed.
func send_request(
	url: String,
	callback: Callable = Callable(),
	method: HTTPClient.Method = HTTPClient.METHOD_GET,
	body: String = ""
) -> void:
	_queue.append(Request.new(absolute_url(url), callback, method, body))
	_process_queue()


## Like [method send_request], for playback commands. Without an active device Spotify answers
## 404, then the command is retried once on the device last seen active.
func send_player_request(
	url: String,
	callback: Callable = Callable(),
	method: HTTPClient.Method = HTTPClient.METHOD_PUT,
	body: String = ""
) -> void:
	send_request(url, _on_player_response.bind(url, callback, method, body), method, body)


## Whether a request for [param url] (see [method send_request]) is queued or being sent.
func is_pending(url: String) -> bool:
	url = absolute_url(url)
	if _active_request and _active_request.url == url:
		return true
	for request in _queue:
		if request.url == url:
			return true
	return false


## Drops the requests for [param url] that haven't been sent yet. Returns whether there were any.
func cancel(url: String) -> bool:
	url = absolute_url(url)
	var found: bool = false
	for i in range(_queue.size() - 1, -1, -1):
		if _queue[i].url == url:
			_queue.remove_at(i)
			found = true
	return found


## Drops all requests that haven't been sent yet.
func clear() -> void:
	_queue.clear()


## A user facing message for a failed request.
static func error_text(response_code: int, data: Variant) -> String:
	var reason: String = ""
	var message: String = ""
	if typeof(data) == TYPE_DICTIONARY and typeof(data.get("error")) == TYPE_DICTIONARY:
		reason = str(data["error"].get("reason", ""))
		message = str(data["error"].get("message", ""))
	if reason == "NO_ACTIVE_DEVICE":
		return "No active device. Start playback on a device or pick one in the Spotify panel."
	if reason == "PREMIUM_REQUIRED":
		return "This needs Spotify Premium."
	match response_code:
		0:
			return "Couldn't reach Spotify."
		HTTPClient.RESPONSE_UNAUTHORIZED:
			return "Spotify rejected the login, try authenticating again."
		HTTPClient.RESPONSE_TOO_MANY_REQUESTS:
			return "Spotify's request limit was reached, try again later."
	if not message.is_empty():
		return "Spotify: %s" % message
	return "Request failed (%d)." % response_code


## [param url] prefixed with the api base url, if it's relative.
static func absolute_url(url: String) -> String:
	return url if url.begins_with("https://") else SpotifyController.BASE_API_URL + url


# Sends the next queued request if none is currently active, fetching an access token first.
func _process_queue() -> void:
	if _active_request or _waiting_for_token or _rate_limited or _queue.is_empty():
		return
	if not _controller.is_authenticated():
		_queue.clear()
		return

	if _controller.access_token.is_empty():
		_waiting_for_token = true
		_controller.refresh_access_token(_on_access_token_refreshed)
		return

	var request: Request = _queue.pop_front()
	_active_request = request
	request.sent_token = _controller.access_token
	var headers: PackedStringArray = ["Authorization: Bearer " + request.sent_token]
	if request.body.is_empty() and request.method != HTTPClient.METHOD_GET:
		headers.append("Content-Length: 0")

	var error: Error = _http_request.request(request.url, headers, request.method, request.body)
	if error != OK:
		push_error("Failed to send request to %s: %s" % [request.url, error_string(error)])
		_active_request = null
		if request.callback.is_valid():
			request.callback.call(0, null)
		# Deferred, so a run of failing requests can't recurse
		_process_queue.call_deferred()


func _on_access_token_refreshed(success: bool) -> void:
	_waiting_for_token = false
	if not success:
		_fail_pending()
		return
	_process_queue()


func _on_request_completed(
	result: int, response_code: int, response_headers: PackedStringArray, body: PackedByteArray
) -> void:
	var request: Request = _active_request
	_active_request = null

	if result != HTTPRequest.RESULT_SUCCESS:
		if OS.has_feature("editor"):
			push_warning("Spotify request to %s failed with result %d" % [request.url, result])
		# Fail all pending requests too, so e.g. a missing connection can't loop token refreshes
		_queue.push_front(request)
		_fail_pending()
		return

	# Refresh the expired access token and retry the request once
	if response_code == HTTPClient.RESPONSE_UNAUTHORIZED and not request.retried:
		_controller.invalidate_access_token(request.sent_token)
		request.retried = true
		_queue.push_front(request)
		_process_queue()
		return

	if (
		response_code == HTTPClient.RESPONSE_TOO_MANY_REQUESTS
		and request.rate_limit_retries < MAX_RATE_LIMIT_RETRIES
	):
		var wait: float = _retry_after_seconds(response_headers)
		if wait <= MAX_RATE_LIMIT_WAIT:
			request.rate_limit_retries += 1
			_queue.push_front(request)
			_rate_limited = true
			get_tree().create_timer(wait).timeout.connect(_on_rate_limit_timeout)
			return

	if request.callback.is_valid():
		var data: Variant = null
		# Some player endpoints (e.g. adding to the queue) answer with a plain text body
		if not body.is_empty() and _is_json(response_headers):
			data = JSON.parse_string(body.get_string_from_utf8())
			if data == null and OS.has_feature("editor"):
				push_warning(
					"Failed to parse JSON response from %s (%d bytes)" % [request.url, body.size()]
				)
		request.callback.call(response_code, data)

	_process_queue()


func _on_player_response(
	response_code: int,
	data: Variant,
	url: String,
	callback: Callable,
	method: HTTPClient.Method,
	body: String
) -> void:
	var device_id: String = _controller.last_active_device_id
	if (
		response_code == HTTPClient.RESPONSE_NOT_FOUND
		and not device_id.is_empty()
		and not "device_id=" in url
	):
		var separator: String = "&" if "?" in url else "?"
		var retry_url: String = absolute_url(url + separator + "device_id=" + device_id)
		# Ahead of the commands sent after it, so they keep their order
		_queue.push_front(Request.new(retry_url, callback, method, body))
		return
	if callback.is_valid():
		callback.call(response_code, data)


# Drops all queued requests, calling their callbacks with response code 0.
func _fail_pending() -> void:
	var failed: Array[Request] = _queue
	_queue = []
	for request in failed:
		if request.callback.is_valid():
			request.callback.call(0, null)


func _on_rate_limit_timeout() -> void:
	_rate_limited = false
	_process_queue()


func _is_json(headers: PackedStringArray) -> bool:
	for header in headers:
		if header.to_lower().begins_with("content-type:"):
			return header.to_lower().contains("json")
	return false


func _retry_after_seconds(headers: PackedStringArray) -> float:
	for header in headers:
		if header.to_lower().begins_with("retry-after:"):
			return maxf(header.get_slice(":", 1).strip_edges().to_float(), 1.0)
	return 1.0


## A request waiting in the queue.
class Request:
	extends RefCounted

	var url: String
	var callback: Callable
	var method: HTTPClient.Method
	var body: String
	# True once the request got retried after refreshing an expired access token
	var retried: bool = false
	# The access token the request was last sent with, so a 401 only invalidates that token and
	# not one another queue refreshed in the meantime
	var sent_token: String = ""
	# How often the request got requeued after a 429
	var rate_limit_retries: int = 0

	func _init(
		request_url: String,
		request_callback: Callable,
		request_method: HTTPClient.Method,
		request_body: String
	) -> void:
		url = request_url
		callback = request_callback
		method = request_method
		body = request_body
