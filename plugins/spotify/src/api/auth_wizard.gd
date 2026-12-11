class_name SpotifyAuthWizard
extends VBoxContainer
## Connects a Spotify account and hands the credentials to [SpotifyController].

const REDIRECT_URI: String = "http://127.0.0.1:8888/callback"

var _controller: SpotifyController

var _auth_status_vbox: VBoxContainer = VBoxContainer.new()
var _auth_status_label: Label = Label.new()
var _setup_auth_button: Button = Button.new()

var _new_auth_vbox: VBoxContainer = VBoxContainer.new()
var _credentials_editor: Config.ConfigEditor
var _credentials_creation_config: Config = Config.new()
var _show_dev_setup_button: Button = Button.new()
var _start_auth_button: Button = Button.new()

var _auth_info_vbox: VBoxContainer = VBoxContainer.new()
var _auth_info_label: RichTextLabel = RichTextLabel.new()
var _auth_info_text_edit: LineEdit = LineEdit.new()

var _http_server: HttpServer
var _encoded_client: String
var _authorization_code: String
var _auth_request: HTTPRequest


func _init(controller: SpotifyController) -> void:
	_controller = controller
	add_theme_constant_override("separation", 20)

	_auth_status_vbox.add_theme_constant_override("separation", 10)
	_auth_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_update_auth_status_text()
	_setup_auth_button.text = "Authenticate new account"
	_setup_auth_button.pressed.connect(_on_setup_auth_button_pressed)
	_auth_status_vbox.add_child(_auth_status_label)
	_auth_status_vbox.add_child(_setup_auth_button)
	_auth_status_vbox.visible = _controller.is_authenticated()
	add_child(_auth_status_vbox)

	_new_auth_vbox.add_theme_constant_override("separation", 10)
	_credentials_creation_config.add_string("Client ID", "client_id", "")
	_credentials_creation_config.add_string("Client secret", "client_secret", "")
	# Prefilled so re-authenticating (e.g. for new scopes) only needs the browser step
	var client: PackedStringArray = Marshalls.base64_to_utf8(_controller.encoded_client).split(
		":", true, 1
	)
	if client.size() == 2:
		_credentials_creation_config.apply_dict(
			{"client_id": client[0], "client_secret": client[1]}
		)
	_credentials_editor = _credentials_creation_config.generate_editor()
	_show_dev_setup_button.text = "How do I get this info?"
	_show_dev_setup_button.pressed.connect(_on_show_dev_setup_button_pressed)
	_start_auth_button.text = "Start authentication"
	_start_auth_button.pressed.connect(_on_start_auth_button_pressed)
	_new_auth_vbox.add_child(_credentials_editor)
	_new_auth_vbox.add_child(_show_dev_setup_button)
	_new_auth_vbox.add_child(_start_auth_button)
	_new_auth_vbox.visible = not _auth_status_vbox.visible
	add_child(_new_auth_vbox)

	_auth_info_vbox.add_theme_constant_override("separation", 10)
	_auth_info_label.bbcode_enabled = true
	_auth_info_label.fit_content = true
	_auth_info_label.meta_clicked.connect(_on_meta_clicked)
	_auth_info_text_edit.editable = false
	_auth_info_vbox.add_child(_auth_info_label)
	_auth_info_vbox.add_child(_auth_info_text_edit)
	_auth_info_vbox.visible = false
	add_child(_auth_info_vbox)


## Handler for the auth callback http server
func handle_get(request, response):
	if request.query.has("code"):
		_authorization_code = request.query["code"]
		response.send(200, "You can now close this tab and continue in DreamDeck")
		_request_authorization()
		_http_server.queue_free()
		_http_server = null
	else:
		response.send(
			200, "Something went wrong, failed to extract authorization code from request url"
		)


func _update_auth_status_text() -> void:
	if _controller.needs_reauthentication():
		_auth_status_label.text = (
			"Your account is connected, but missing permissions that newer features need. "
			+ "Please authenticate again."
		)
	else:
		_auth_status_label.text = "You're authenticated"


func _on_setup_auth_button_pressed() -> void:
	_auth_status_vbox.visible = false
	_new_auth_vbox.visible = true


func _on_show_dev_setup_button_pressed() -> void:
	var dev_setup_label: RichTextLabel = RichTextLabel.new()
	dev_setup_label.bbcode_enabled = true
	dev_setup_label.selection_enabled = true
	dev_setup_label.meta_clicked.connect(_on_meta_clicked)
	dev_setup_label.text = (
		"""For this you will need Spotify Premium and create a developer account.

[ol type=1]
Go to the Spotify dashboard: [color=lightblue][url]https://developer.spotify.com/dashboard/applications[/url][/color]
Click \"Create app\" in the top right
Fill out the necessary info and add \"%s\" to the \"Redirect URIs\"
Click on \"Save\"
Click on \"Settings\" in the top right
Copy your \"Client ID\" and \"Client secret\" into DreamDeck
[/ol]
"""
		% REDIRECT_URI
	)
	PopupManager.push_stack_item([dev_setup_label])


func _on_start_auth_button_pressed() -> void:
	var abort: bool = false
	abort = not _credentials_editor.get_editor("client_id").validate("") or abort
	abort = not _credentials_editor.get_editor("client_secret").validate("") or abort
	if abort:
		return

	var creds: Dictionary = _credentials_editor.serialize()
	_encoded_client = Marshalls.utf8_to_base64(
		"%s:%s" % [creds["client_id"], creds["client_secret"]]
	)
	_setup_http_server()
	_show_auth_info(creds["client_id"])


func _setup_http_server() -> void:
	if _http_server and is_instance_valid(_http_server):
		_http_server.free()
	_http_server = HttpServer.new()
	_http_server.set("bind_address", "127.0.0.1")
	_http_server.set("port", 8888)
	_http_server.register_router("/callback", self)
	add_child(_http_server)
	_http_server.start()


func _request_authorization():
	var headers: Array = [
		"Content-Type: application/x-www-form-urlencoded",
		"Authorization: Basic %s" % _encoded_client
	]
	var data: String = (
		"grant_type=authorization_code&code=%s&redirect_uri=%s"
		% [_authorization_code, REDIRECT_URI]
	)
	if _auth_request and is_instance_valid(_auth_request):
		_auth_request.free()

	_auth_request = HTTPRequest.new()
	add_child(_auth_request)
	_auth_request.request_completed.connect(_on_auth_request_completed)
	_auth_request.request(SpotifyController.TOKEN_URL, headers, HTTPClient.METHOD_POST, data)


func _on_auth_request_completed(
	result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray
) -> void:
	if result != HTTPRequest.RESULT_SUCCESS:
		push_error("Auth request failed with result %s" % result)
		return
	if response_code != HTTPClient.RESPONSE_OK:
		push_error(
			(
				"Auth request failed with response code %s: %s"
				% [response_code, body.get_string_from_utf8()]
			)
		)
		return

	var json: JSON = JSON.new()
	var error: Error = json.parse(body.get_string_from_utf8())
	if error != OK:
		push_error("Error when parsing auth json: %s" % json.get_error_message())
		return

	if json.data.has("refresh_token"):
		_controller.set_credentials(
			_encoded_client,
			json.data["refresh_token"],
			json.data["access_token"],
			json.data.get("scope", "")
		)
		_hide_auth_setup()

	_auth_request.queue_free()
	_auth_request = null


func _show_auth_info(client_id: String) -> void:
	var auth_link: String = _create_auth_link(client_id)
	_auth_info_label.text = (
		"Click this [color=lightblue][b][url=%s]link[/url][/b][/color]\nor copy the link below into your browser."
		% auth_link
	)
	_auth_info_text_edit.text = auth_link
	_auth_info_vbox.visible = true


func _hide_auth_setup() -> void:
	_new_auth_vbox.visible = false
	_auth_info_vbox.visible = false
	_auth_info_label.text = ""
	_auth_info_text_edit.text = ""

	_update_auth_status_text()
	_auth_status_vbox.visible = true


func _create_auth_link(client_id: String) -> String:
	return (
		"https://accounts.spotify.com/authorize?client_id=%s&response_type=code&scope=%s&redirect_uri=%s"
		% [client_id, " ".join(SpotifyController.REQUIRED_SCOPES).uri_encode(), REDIRECT_URI]
	)


func _on_meta_clicked(meta: Variant) -> void:
	OS.shell_open(str(meta))
