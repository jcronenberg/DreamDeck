class_name SpotifyPanelPluginLoader
extends PluginLoaderBase


func _init():
	plugin_name = "Spotify"
	scenes = {"Spotify Panel": "res://plugins/spotify/src/spotify_panel.tscn"}
	controllers = {"SpotifyController": "res://plugins/spotify/src/spotify_controller.gd"}
	has_settings = true
	actions = [
		PluginCoordinator.PluginActionDefinition.new(
			"Open browser",
			"open_browser",
			"Opens the song browser, or brings it to the front if it's already open",
			Config.new(),
			"Spotify",
			"SpotifyController"
		)
	]


func _on_settings_button_pressed() -> void:
	var controller: SpotifyController = get_controller("SpotifyController")
	if not controller:
		push_error("Spotify: Failed to get controller")
		return
	controller.open_settings()
