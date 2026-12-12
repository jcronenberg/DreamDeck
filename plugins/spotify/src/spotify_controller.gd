class_name SpotifyController
extends PluginControllerBase
## Plugin-wide Spotify state: the account credentials and the access token shared by every
## [SpotifyRequestQueue], the song browser window and Soloist, which plays Spotify on this device.

## Emitted when the account got (re)connected, or when it turned out to be missing scopes.
signal authentication_changed
## Emitted after a playback command from the browser or the session succeeded, so whatever shows
## the playback can refresh right away.
@warning_ignore("unused_signal")  # Only emitted by the browser and the session
signal playback_commanded
## Emitted when [method get_soloist_state] may have changed.
signal soloist_state_changed

enum SoloistState {
	DISABLED,
	NO_BINARY,
	NO_API_KEY,
	STARTING,
	## Running, but no Spotify account got connected to it yet.
	NOT_PAIRED,
	READY,
	EXPIRED,
	FAILED,
}

const PLUGIN_NAME: String = "Spotify"
const BASE_API_URL: String = "https://api.spotify.com/v1"
const TOKEN_URL: String = "https://accounts.spotify.com/api/token"
const REQUIRED_SCOPES: PackedStringArray = [
	"user-modify-playback-state",
	"user-read-playback-state",
	"user-read-currently-playing",
	"user-read-recently-played",
	"user-library-read",
	"user-library-modify",
	"playlist-read-private",
	"playlist-read-collaborative",
	"user-follow-read",
]
## Below this point into a song, skip back goes to the previous track; from it on, skip back
## restarts the song instead, matching the official Spotify clients.
const SKIP_BACK_RESTART_THRESHOLD_MS: int = 10000
## Spotify's repeat states, in the order the repeat buttons cycle through them.
const REPEAT_MODES: Array[String] = ["off", "context", "track"]
## How long after a playback command Spotify's state is likely to reflect it.
const COMMAND_SETTLE_DELAY: float = 0.5
const SOLOIST_MIN_CACHE_SIZE_MB: int = 100
const BROWSER_MIN_CACHE_SIZE_MB: int = 50
# Of the browser cache size, the rest is for covers, which take far more space
const BROWSER_PAGES_CACHE_SHARE: float = 0.2
const SOLOIST_SETUP_TIMEOUT_MS: int = 10000
const SOLOIST_EXPIRY_WARNING_DAYS: int = 5
# Lets passing states settle (e.g. during a restart) before notifying about them
const SOLOIST_NOTICE_DELAY: float = 1.0
const SOLOIST_EXPIRY_CHECK_INTERVAL: float = 60 * 60
## Values of [member session_first_add].
const FIRST_ADD_ASK: String = "ask"
const FIRST_ADD_PLAYING: String = "add_playing"
const FIRST_ADD_ONLY: String = "only_add"

## The token with which a new [member access_token] can be generated.
var refresh_token: String = ""
## The token requests get made with, expires after 1 hour. Empty until first refreshed.
var access_token: String = ""
## Base64 encoded client_id:client_secret.
var encoded_client: String = ""
## The device last reported as active by a panel. Playback commands fall back to it while no
## device is active.
var last_active_device_id: String = ""
var image_cache: SpotifyImageCache = SpotifyImageCache.new()
var response_cache: SpotifyResponseCache
var soloist_process: SoloistProcess = SoloistProcess.new()
var soloist_socket: SoloistSocket = SoloistSocket.new()
## The account's playback as Soloist reports it, see [member SoloistPlayback.available].
var soloist_playback: SoloistPlayback = SoloistPlayback.new(soloist_socket)
var session: SpotifySession = SpotifySession.new()
## Settings of [member session], in their own tab of the plugin settings.
var session_config: Config = Config.new()
## Settings of the song browser, in their own tab of the plugin settings.
var browser_config: Config = Config.new()
## What adding to an empty session does with what's playing: ask, add it first or leave it out.
## One of the FIRST_ADD constants.
var session_first_add: String = FIRST_ADD_ASK
## Whether adding what's playing to an empty session also starts the session.
var session_auto_start: bool = true
## Set while an archive import or API key change is running, they stop Soloist meanwhile.
var soloist_busy: bool = false
# Space separated, as Spotify reports them. Empty if not known yet, which is the case for
# credentials created before scopes got stored, until the first token refresh reports them.
var _granted_scope: String = ""

var _credentials_config: Config = Config.new()
var _token_request: HTTPRequest = HTTPRequest.new()
# Callables waiting for the running token refresh, called with (success: bool)
var _token_waiters: Array[Callable] = []
var _browser: SpotifyBrowserWindow = null

# Absolute, so Soloist's command line doesn't depend on the working directory
var _soloist_root_dir: String = ""
var _soloist_enabled: bool = false
var _soloist_device_name: String = ""
var _soloist_audio_device: String = ""
var _soloist_initial_volume: int = 40
var _soloist_cache_size: int = 0
# Unix time the running build expires at, 0 if unknown
var _soloist_expiry_time: int = 0
var _soloist_notice: SoloistNoticeWindow = null
var _soloist_notice_timer: Timer = Timer.new()
var _soloist_expiry_timer: Timer = Timer.new()
# The problem state last notified about, so each problem is only shown once
var _soloist_notified_state: SoloistState = SoloistState.READY
# Day (days since the epoch) the expiry warning was last shown, it's shown once a day
var _soloist_expiry_notified_day: int = -1
# Whether the notice window shows a problem, which gets hidden once it's solved
var _soloist_notice_is_problem: bool = false
var _open_soloist_settings: int = 0


func _init() -> void:
	plugin_name = PLUGIN_NAME
	(
		config
		. add_bool(
			"Enable Soloist",
			"soloist_enabled",
			false,
			"Runs Soloist in the background, so DreamDeck shows up as a Spotify Connect device and plays music itself."
		)
	)
	config.add_string(
		"Device name",
		"soloist_device_name",
		"DreamDeck",
		"The name shown in Spotify's device list."
	)
	(
		config
		. add_string(
			"Audio device",
			"soloist_audio_device",
			"",
			"Output device for Soloist's audio driver, e.g. a PipeWire node name. Empty uses the default output."
		)
	)
	config.add_int("Initial volume", "soloist_initial_volume", 40, "0 to 100.")
	config.add_int(
		"Cache size (MB)",
		"soloist_cache_size",
		1024,
		"Space Soloist may use to cache music. At least 100, 0 for no limit."
	)


func init() -> void:
	super()
	# One per config dir, which may each have another account connected
	var conf_dir_hash: String = ProjectSettings.globalize_path(conf_dir).md5_text()
	var pages_cache_dir: String = PluginCoordinator.get_cache_dir("Spotify Browser").path_join(
		conf_dir_hash
	)
	ConfLib.ensure_dir_exists(pages_cache_dir)
	response_cache = SpotifyResponseCache.new(self, pages_cache_dir)
	_credentials_config.set_config_path(conf_dir.path_join("credentials.json"))
	_credentials_config.add_string("Refresh token", "refresh_token", "")
	_credentials_config.add_string("Encoded client", "encoded_client", "")
	_credentials_config.add_string("Scope", "scope", "")
	_credentials_config.load_config()
	var credentials: Dictionary = _credentials_config.get_as_dict()
	refresh_token = credentials["refresh_token"]
	encoded_client = credentials["encoded_client"]
	_granted_scope = credentials["scope"]

	session_config.add_int(
		"Songs queued ahead",
		"lookahead",
		1,
		(
			"How many songs of a session are kept in Spotify's queue ahead of the playing one. "
			+ "DreamDeck can't clear Spotify's queue, so more songs here means more of them "
			+ "still play after stopping the session or playing something else, and changes to "
			+ "the session take longer to apply. Only worth raising if quick skips run out of "
			+ "songs."
		)
	)
	(
		session_config
		. add_dict(
			"Adding to an empty session",
			"first_add",
			FIRST_ADD_ASK,
			{
				"Ask every time": FIRST_ADD_ASK,
				"Add what's playing too": FIRST_ADD_PLAYING,
				"Only add what I picked": FIRST_ADD_ONLY,
			},
			(
				'What "Add to session" does while the session is empty and something is playing. '
				+ '"Add what\'s playing too" puts the playing album, playlist or song first and '
				+ "continues it from the current song, without restarting it."
			)
		)
	)
	session_config.add_bool(
		'Start the session on "Add both"',
		"auto_start",
		true,
		(
			'Picking "Add both" (or having "Add what\'s playing too" as the default) starts '
			+ "the session right away, continuing from the current song. When off, both only get "
			+ "added."
		)
	)
	session_config.set_config_path(conf_dir.path_join("session_config.json"))
	session_config.load_config()
	session_config.config_changed.connect(_apply_session_config)

	browser_config.add_bool(
		"Cache pages and covers",
		"cache_enabled",
		true,
		(
			"Shows pages and covers seen before right away, while checking for changes in the "
			+ "background. A changed page offers a Refresh button. When off, every page loads from "
			+ "Spotify again."
		)
	)
	browser_config.add_int(
		"Cache size (MB)",
		"cache_size",
		320,
		(
			"Disk space for the pages and covers the song browser keeps, so they show right "
			+ "away. At least %d." % BROWSER_MIN_CACHE_SIZE_MB
		)
	)
	browser_config.set_config_path(conf_dir.path_join("browser_config.json"))
	browser_config.load_config()
	browser_config.config_changed.connect(_apply_browser_config)
	_apply_browser_config()

	# Panels used to download covers there, the image cache has a dir of its own now
	var old_cache_dir: String = PluginCoordinator.get_cache_dir("Spotify Panel")
	for file in ConfLib.list_files_in_dir(old_cache_dir):
		DirAccess.remove_absolute(file)
	DirAccess.remove_absolute(old_cache_dir)

	_soloist_root_dir = ProjectSettings.globalize_path(conf_dir.path_join("soloist"))
	ConfLib.ensure_dir_exists(_soloist_root_dir)
	_soloist_root_dir = ConfLib.get_absolute_path(_soloist_root_dir)


func _ready() -> void:
	_token_request.use_threads = true
	# A hanging refresh would hold up every request queue
	_token_request.timeout = SpotifyRequestQueue.REQUEST_TIMEOUT
	_token_request.request_completed.connect(_on_token_request_completed)
	add_child(_token_request)
	add_child(image_cache)
	add_child(response_cache)
	soloist_process.status_changed.connect(_on_soloist_process_status_changed)
	add_child(soloist_process)
	soloist_socket.auth_state_changed.connect(soloist_state_changed.emit)
	soloist_socket.connection_changed.connect(soloist_state_changed.emit)
	add_child(soloist_socket)
	add_child(soloist_playback)
	session.setup(self, conf_dir.path_join("session.json"))
	add_child(session)
	_apply_session_config()
	_soloist_notice_timer.one_shot = true
	_soloist_notice_timer.wait_time = SOLOIST_NOTICE_DELAY
	_soloist_notice_timer.timeout.connect(_check_soloist_notice)
	add_child(_soloist_notice_timer)
	soloist_state_changed.connect(_soloist_notice_timer.start)
	_soloist_expiry_timer.wait_time = SOLOIST_EXPIRY_CHECK_INTERVAL
	_soloist_expiry_timer.timeout.connect(_check_soloist_notice)
	add_child(_soloist_expiry_timer)
	_soloist_expiry_timer.start()
	# Calls handle_config(), which starts Soloist, so the nodes above must be ready
	super()


func handle_config() -> void:
	var data: Dictionary = config.get_as_dict()
	_soloist_enabled = data["soloist_enabled"]
	_soloist_device_name = data["soloist_device_name"].strip_edges()
	_soloist_audio_device = data["soloist_audio_device"].strip_edges()
	_soloist_initial_volume = clampi(data["soloist_initial_volume"], 0, 100)
	_soloist_cache_size = maxi(data["soloist_cache_size"], 0)
	if _soloist_cache_size > 0:
		_soloist_cache_size = maxi(_soloist_cache_size, SOLOIST_MIN_CACHE_SIZE_MB)
	_update_soloist()


func _exit_tree() -> void:
	# The window lives under the main scene, not under this controller
	if is_instance_valid(_browser):
		_browser.queue_free()
	if is_instance_valid(_soloist_notice):
		_soloist_notice.queue_free()


func is_authenticated() -> bool:
	return not refresh_token.is_empty()


## Whether the connected account was authorized with fewer scopes than [constant REQUIRED_SCOPES]
## and needs to go through the authentication wizard again.
func needs_reauthentication() -> bool:
	if not is_authenticated() or _granted_scope.is_empty():
		return false
	var granted: PackedStringArray = _granted_scope.split(" ", false)
	for scope in REQUIRED_SCOPES:
		if not scope in granted:
			return true
	return false


## Stores newly authorized credentials, e.g. from [SpotifyAuthWizard].
func set_credentials(
	new_encoded_client: String, new_refresh_token: String, new_access_token: String, scope: String
) -> void:
	encoded_client = new_encoded_client
	refresh_token = new_refresh_token
	access_token = new_access_token
	_granted_scope = scope
	_save_credentials()
	# It may be another account, with another library
	response_cache.clear()
	authentication_changed.emit()


## Takes over credentials that panels used to store themselves, unless an account is already
## connected. Returns whether they were taken over.
func adopt_legacy_credentials(legacy_encoded_client: String, legacy_refresh_token: String) -> bool:
	if is_authenticated() or legacy_refresh_token.is_empty():
		return false
	set_credentials(legacy_encoded_client, legacy_refresh_token, "", "")
	return true


## Fetches a new [member access_token] and calls [param on_done] with (success: bool) once done.
## Concurrent callers share one refresh.
func refresh_access_token(on_done: Callable) -> void:
	if not is_authenticated():
		on_done.call(false)
		return

	_token_waiters.append(on_done)
	if _token_waiters.size() > 1:
		return

	var headers: PackedStringArray = [
		"Content-Type: application/x-www-form-urlencoded",
		"Authorization: Basic " + encoded_client,
	]
	var body: String = "grant_type=refresh_token&refresh_token=" + refresh_token
	var error: Error = _token_request.request(TOKEN_URL, headers, HTTPClient.METHOD_POST, body)
	if error != OK:
		push_error("Failed to send Spotify token request: %s" % error_string(error))
		_finish_token_refresh(false)


## Drops [param token] after the api rejected it, unless it already got replaced.
func invalidate_access_token(token: String) -> void:
	if access_token == token:
		access_token = ""


## Opens the song browser window, creating it on first use.
func show_browser() -> void:
	if not is_instance_valid(_browser):
		_browser = SpotifyBrowserWindow.new(self)
		get_node("/root/Main").add_child(_browser)
	_browser.open()


## The "Open browser" action, see [method show_browser]. Actions can run on a worker thread, e.g.
## from macro buttons, so the window gets opened on the main thread.
func open_browser(_blocking: bool) -> void:
	show_browser.call_deferred()


## Opens the plugin settings: the authentication wizard, the Soloist tab, which comes first
## with [param soloist_first], and the session and browser tabs. Stacked onto a popup that's
## already open.
func open_settings(soloist_first: bool = false) -> void:
	var auth_wizard: SpotifyAuthWizard = SpotifyAuthWizard.new(self)
	auth_wizard.name = "Authentication Wizard"
	var soloist_settings: SoloistSettings = SoloistSettings.new(self)
	var tabs: Array[Control] = [auth_wizard, soloist_settings]
	if soloist_first:
		tabs.reverse()
	var session_editor: Config.ConfigEditor = session_config.generate_editor()
	session_editor.name = "Session"
	tabs.append(session_editor)
	var browser_editor: Config.ConfigEditor = browser_config.generate_editor()
	browser_editor.name = "Browser"
	tabs.append(browser_editor)
	PopupManager.push_stack_item(
		tabs,
		func() -> void:
			soloist_settings.apply()
			session_editor.apply()
			session_config.save()
			browser_editor.apply()
			browser_config.save()
	)


## Called by [SoloistSettings] when entering and leaving the tree.
func set_soloist_settings_open(open: bool) -> void:
	_open_soloist_settings += 1 if open else -1
	if _open_soloist_settings == 0:
		_soloist_notice_timer.start()


## Creates a [SpotifyRequestQueue] using this controller's credentials. The caller adds it to
## the tree.
func create_request_queue() -> SpotifyRequestQueue:
	return SpotifyRequestQueue.new(self)


func get_soloist_state() -> SoloistState:
	if not _soloist_enabled:
		return SoloistState.DISABLED
	if get_soloist_binary().is_empty():
		return SoloistState.NO_BINARY
	if not has_soloist_api_key():
		return SoloistState.NO_API_KEY
	return _get_soloist_run_state()


## The device name Soloist shows up as in Spotify.
func get_soloist_device_name() -> String:
	if soloist_socket.auth_known and not soloist_socket.device_name.is_empty():
		return soloist_socket.device_name
	return _soloist_device_name


## The executable that gets run: the imported one, otherwise one from PATH. Empty if neither
## exists.
func get_soloist_binary() -> String:
	return SoloistBinary.find(get_soloist_install_dir())


## Where an imported executable is kept.
func get_soloist_install_dir() -> String:
	return _soloist_root_dir.path_join("bin")


func has_soloist_api_key() -> bool:
	# Where `soloist setup-api-key` stores it
	return FileAccess.file_exists(_soloist_data_dir().path_join("credentials/api_key"))


## Imports Soloist from a downloaded release archive, then (re)starts it. Calls [param on_done]
## with an error message, empty on success.
func import_soloist_archive(archive_path: String, on_done: Callable) -> void:
	if soloist_busy:
		on_done.call("Soloist is busy, try again in a moment.")
		return
	soloist_busy = true
	soloist_state_changed.emit()

	# Unpacking takes a moment, let the UI show it's busy first
	await get_tree().process_frame
	var install_dir: String = get_soloist_install_dir()
	var error: String = SoloistBinary.stage_archive(archive_path, install_dir)
	if error.is_empty():
		await soloist_process.stop()
		error = SoloistBinary.install_staged(install_dir)
	_finish_soloist_task(error, on_done)


## Stores Soloist's API key through Soloist itself, so it never ends up in DreamDeck's config,
## then (re)starts it. Calls [param on_done] with an error message, empty on success.
func set_soloist_api_key(api_key: String, on_done: Callable) -> void:
	var binary: String = get_soloist_binary()
	if binary.is_empty():
		on_done.call("Import Soloist first.")
		return
	if soloist_busy:
		on_done.call("Soloist is busy, try again in a moment.")
		return
	soloist_busy = true
	soloist_state_changed.emit()

	# The running Soloist holds the data dir's lock
	await soloist_process.stop()
	var error: String = await _run_soloist_setup_api_key(binary, api_key.strip_edges())
	_finish_soloist_task(error, on_done)


# The state of a set up Soloist: its process and whether an account is connected to it.
func _get_soloist_run_state() -> SoloistState:
	match soloist_process.status:
		SoloistProcess.Status.EXPIRED:
			return SoloistState.EXPIRED
		SoloistProcess.Status.FAILED:
			return SoloistState.FAILED
		SoloistProcess.Status.RUNNING:
			if soloist_socket.auth_known:
				return SoloistState.READY if soloist_socket.logged_in else SoloistState.NOT_PAIRED
	return SoloistState.STARTING


func _finish_soloist_task(error: String, on_done: Callable) -> void:
	soloist_busy = false
	_update_soloist()
	soloist_state_changed.emit()
	if on_done.is_valid():
		on_done.call(error)


func _run_soloist_setup_api_key(binary: String, api_key: String) -> String:
	var process: Dictionary = OS.execute_with_pipe(
		binary, ["setup-api-key", "--data-dir", _soloist_data_dir()], false
	)
	if process.is_empty():
		return "Couldn't run %s." % binary
	var pid: int = process["pid"]
	var stdio: FileAccess = process["stdio"]
	var stderr: FileAccess = process["stderr"]
	stdio.store_string(api_key + "\n")
	stdio.flush()

	var deadline: int = Time.get_ticks_msec() + SOLOIST_SETUP_TIMEOUT_MS
	while OS.is_process_running(pid):
		if Time.get_ticks_msec() > deadline:
			OS.kill(pid)
			stdio.close()
			stderr.close()
			return "Soloist didn't respond while saving the API key."
		await get_tree().create_timer(0.1).timeout

	var output: String = (
		stdio.get_buffer(4096).get_string_from_utf8()
		+ stderr.get_buffer(4096).get_string_from_utf8()
	)
	stdio.close()
	stderr.close()
	if SoloistProcess.exit_code_of(pid) != 0:
		var message: String = output.strip_edges()
		return message if not message.is_empty() else "Soloist couldn't save the API key."
	return ""


# Starts, restarts or stops Soloist to match the settings.
func _update_soloist() -> void:
	if soloist_busy:
		return
	var binary: String = get_soloist_binary()
	if not _soloist_enabled or binary.is_empty() or not has_soloist_api_key():
		soloist_process.stop()
		soloist_state_changed.emit()
		return

	var arguments: PackedStringArray = [
		"--device-name",
		_soloist_device_name if not _soloist_device_name.is_empty() else "DreamDeck",
		"--initial-volume",
		str(_soloist_initial_volume),
	]
	if _soloist_cache_size > 0:
		arguments.append_array(["--cache-size", str(_soloist_cache_size)])
	if not _soloist_audio_device.is_empty():
		arguments.append_array(["--audio-device", _soloist_audio_device])
	var data_dir: String = _soloist_data_dir()
	var cache_dir: String = _soloist_cache_dir()
	if not soloist_process.is_running_with(binary, data_dir, cache_dir, arguments):
		_soloist_expiry_time = SoloistBinary.expiry_time(SoloistBinary.probe(binary)["version"])
		soloist_process.start(binary, data_dir, cache_dir, arguments)


func _on_soloist_process_status_changed() -> void:
	if soloist_process.status == SoloistProcess.Status.RUNNING:
		soloist_socket.connect_to(soloist_process.ws_url)
	else:
		soloist_socket.close()
	soloist_state_changed.emit()


# Shows the notice window for a new Soloist problem, or once a day while the build is about to
# expire.
func _check_soloist_notice() -> void:
	var state: SoloistState = get_soloist_state()
	if state in [SoloistState.DISABLED, SoloistState.READY]:
		_soloist_notified_state = state
		if _soloist_notice_is_problem and is_instance_valid(_soloist_notice):
			_soloist_notice.hide()
	var message: String = _soloist_problem_message(state)
	if not message.is_empty():
		# Open Soloist settings show the problem themselves, closing them checks again
		if state == _soloist_notified_state or _open_soloist_settings > 0:
			return
		_soloist_notified_state = state
		_show_soloist_notice(message, state in [SoloistState.NO_BINARY, SoloistState.EXPIRED], true)
		return

	if state != SoloistState.READY or _soloist_expiry_time == 0:
		return
	var days_left: int = SoloistBinary.days_left(_soloist_expiry_time)
	var today: int = floori(Time.get_unix_time_from_system() / SoloistBinary.SECONDS_PER_DAY)
	if days_left >= SOLOIST_EXPIRY_WARNING_DAYS or today == _soloist_expiry_notified_day:
		return
	_soloist_expiry_notified_day = today
	days_left = maxi(days_left, 0)
	var when: String = "within a day"
	if days_left == 1:
		when = "in 1 day"
	elif days_left > 1:
		when = "in %d days" % days_left
	_show_soloist_notice(
		(
			(
				"This Soloist build expires %s. Download the latest one from Spotify's Soloist page and "
				+ "import it in the Soloist settings."
			)
			% when
		),
		true,
		false
	)


# Empty if [param state] isn't a problem.
func _soloist_problem_message(state: SoloistState) -> String:
	match state:
		SoloistState.NO_BINARY:
			return (
				"Soloist is turned on, but isn't installed. Download it from Spotify's Soloist page "
				+ "and import it in the Soloist settings."
			)
		SoloistState.NO_API_KEY:
			return "Soloist needs its API key, enter it in the Soloist settings."
		SoloistState.NOT_PAIRED:
			return (
				(
					"Soloist isn't activated yet. Open an official Spotify app on a phone or computer "
					+ 'on the same network and pick "%s" as the playback device. This is only '
					+ "needed once."
				)
				% get_soloist_device_name()
			)
		SoloistState.EXPIRED:
			return (
				(
					"This Soloist build has expired, Spotify only lets each build run for %d days. "
					+ "Download the latest one from Spotify's Soloist page and import it in the "
					+ "Soloist settings."
				)
				% SoloistBinary.BUILD_LIFETIME_DAYS
			)
		SoloistState.FAILED:
			return "Soloist stopped with an error:\n" + soloist_process.error_text
	return ""


func _show_soloist_notice(message: String, show_download: bool, is_problem: bool) -> void:
	_soloist_notice_is_problem = is_problem
	if not is_instance_valid(_soloist_notice):
		_soloist_notice = SoloistNoticeWindow.new()
		_soloist_notice.settings_requested.connect(open_settings.bind(true))
		get_node("/root/Main").add_child(_soloist_notice)
	_soloist_notice.show_notice(message, show_download)


func _apply_session_config() -> void:
	var data: Dictionary = session_config.get_as_dict()
	session_first_add = data["first_add"]
	session_auto_start = data["auto_start"]
	session.set_lookahead(data["lookahead"])


func _apply_browser_config() -> void:
	var data: Dictionary = browser_config.get_as_dict()
	response_cache.set_enabled(data["cache_enabled"])
	image_cache.set_disk_enabled(data["cache_enabled"])
	var size_mb: int = maxi(data["cache_size"], BROWSER_MIN_CACHE_SIZE_MB)
	var pages_bytes: int = int((size_mb << 20) * BROWSER_PAGES_CACHE_SHARE)
	response_cache.set_max_bytes(pages_bytes)
	image_cache.set_max_disk_bytes((size_mb << 20) - pages_bytes)


func _soloist_data_dir() -> String:
	return _soloist_root_dir.path_join("data")


# Its own dir, the plugin's one gets cleared on start.
func _soloist_cache_dir() -> String:
	return ProjectSettings.globalize_path(PluginCoordinator.get_cache_dir("Spotify Soloist"))


func _on_token_request_completed(
	result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray
) -> void:
	var data: Variant = null
	if result == HTTPRequest.RESULT_SUCCESS:
		data = JSON.parse_string(body.get_string_from_utf8())
	if (
		response_code != HTTPClient.RESPONSE_OK
		or typeof(data) != TYPE_DICTIONARY
		or not data.has("access_token")
	):
		push_warning(
			(
				"Failed to refresh Spotify access token (result %d, response code %d)"
				% [result, response_code]
			)
		)
		_finish_token_refresh(false)
		return

	access_token = data["access_token"]
	var credentials_changed: bool = false
	# Spotify can rotate the refresh token
	if data.has("refresh_token") and data["refresh_token"] != refresh_token:
		refresh_token = data["refresh_token"]
		credentials_changed = true
	var scope_changed: bool = data.has("scope") and data["scope"] != _granted_scope
	if scope_changed:
		_granted_scope = data["scope"]
		credentials_changed = true
	if credentials_changed:
		_save_credentials()

	_finish_token_refresh(true)
	if scope_changed and needs_reauthentication():
		authentication_changed.emit()


func _finish_token_refresh(success: bool) -> void:
	var waiters: Array[Callable] = _token_waiters
	_token_waiters = []
	for waiter in waiters:
		# The waiting queue may have been freed in the meantime
		if waiter.is_valid():
			waiter.call(success)


func _save_credentials() -> void:
	_credentials_config.apply_dict(
		{"refresh_token": refresh_token, "encoded_client": encoded_client, "scope": _granted_scope}
	)
	_credentials_config.save()
