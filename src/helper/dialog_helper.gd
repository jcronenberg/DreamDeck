class_name DialogHelper
## Shows confirmation and error dialogs with a consistent look and behaviour.
##
## Dialogs open centred on DreamDeck's window, on top of the [PopupManager] popup if it's open, and
## free themselves once closed. Their button sizes come from the AcceptDialog entries of the theme.

## Widest a dialog gets. In narrower windows it leaves [constant EDGE_MARGIN] free on each side.
const MAX_WIDTH: int = 700
const EDGE_MARGIN: int = 32


## Shows [param text] with an OK and a Cancel button and returns whether it was confirmed.
## Closing the dialog counts as cancelling. Use it with [code]await[/code].
static func confirm(text: String, title: String = "Confirm", ok_text: String = "OK") -> bool:
	var dialog: ConfirmationDialog = ConfirmationDialog.new()
	dialog.ok_button_text = ok_text
	var answer: Answer = Answer.new()
	dialog.confirmed.connect(func() -> void: answer.given.emit(true))
	dialog.canceled.connect(func() -> void: answer.given.emit(false))
	_show(dialog, text, title)

	var confirmed: bool = await answer.given
	dialog.queue_free()
	return confirmed


## Shows [param text] with only an OK button, e.g. to report an error.
static func error(text: String, title: String = "Error") -> void:
	var dialog: AcceptDialog = AcceptDialog.new()
	dialog.confirmed.connect(dialog.queue_free)
	dialog.canceled.connect(dialog.queue_free)
	_show(dialog, text, title)


static func _show(dialog: AcceptDialog, text: String, title: String) -> void:
	dialog.title = title
	# Lighter and outlined, so it stands out from the popup it often opens on.
	dialog.theme_type_variation = &"HelperDialog"

	# Instead of the dialog's own label, which can't be selected, e.g. to copy an error.
	var label: RichTextLabel = RichTextLabel.new()
	label.text = text
	label.fit_content = true
	label.scroll_active = false
	label.selection_enabled = true
	label.context_menu_enabled = true
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	# Its height is only known once it has its width, so the dialog fits it afterwards.
	label.minimum_size_changed.connect(_fit.bind(dialog), CONNECT_DEFERRED)
	dialog.add_child(label)

	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	var area_width: int = int(tree.root.get_visible_rect().size.x)
	dialog.min_size = Vector2i(clampi(area_width - 2 * EDGE_MARGIN, 0, MAX_WIDTH), 0)

	# A child of the popup, so the popup can't end up covering it.
	var parent: Node = PopupManager.get_popup_window()
	if not parent:
		parent = tree.root
	# Deferred, since the parent can be busy, e.g. when a plugin's _ready reports an error.
	parent.add_child.call_deferred(dialog)
	dialog.popup_centered.call_deferred()


static func _fit(dialog: AcceptDialog) -> void:
	if is_instance_valid(dialog) and dialog.visible:
		dialog.reset_size()
		dialog.move_to_center()


# Combines a dialog's confirmed and canceled signals into one that can be awaited.
class Answer:
	extends RefCounted
	signal given(confirmed: bool)
