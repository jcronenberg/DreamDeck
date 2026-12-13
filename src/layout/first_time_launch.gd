extends CenterContainer


func _on_button_pressed():
	var new_panel_editor: NewPanelEditor = NewPanelEditor.new()
	new_panel_editor.target_layout = PluginCoordinator.layout
	PopupManager.init_popup([new_panel_editor], new_panel_editor.save)
	PopupManager.set_title("New panel")
	GlobalSignals.enter_edit_mode()
