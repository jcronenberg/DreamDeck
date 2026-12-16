class_name Config
extends Resource
## A helper class for configs.
##
## Includes several helper functions and also the ability to automatically generate
## a default editor for the config.[br]
## The editor that can be generated via [method generate_editor] allows editing of
## all objects within the config.
## [br]
## Example usage:
##
## [codeblock]
## config: Config = Config.new()
## config.add_bool("Example bool", "example_bool", false, "[code]Example code[/code]\n[b]Another line[/b]")
## config.add_string("Example string", "example string", "Example default value")
## [/codeblock]

## Emitted when the config changed
signal config_changed

const RESTORE_DEFAULT_ICON = preload("res://resources/icons/restore_default.png")
const SHOW_SECRET_ICON = preload("res://resources/icons/eye.svg")
const HIDE_SECRET_ICON = preload("res://resources/icons/eye_crossed.svg")

var _path: String:
	set = set_config_path
var _config: Array[ConfigObject]:
	get = get_objects


## Loads the config from disk.
## If no path was set, it doesn't do anything.
func load_config():
	if not _path:
		return

	ConfLib.ensure_dir_exists(_path.get_base_dir())
	var loaded_config: Variant = ConfLib.load_config(_path)
	if not loaded_config:
		loaded_config = {}
	apply_dict(loaded_config)


## Applies a simple key value [Dictionary] to the config.[br]
## [param dict] should be for example:
## [code]{"example_int": -1, "example_string": "Foo"}[/code].
func apply_dict(dict: Dictionary):
	for item in dict:
		var object = get_object(item)

		# FIXME temporary migration for config label
		if not object:
			for config_object in _config:
				if config_object.get_label() == item:
					object = config_object
					break

		if object:
			object.set_value(dict[item])

	config_changed.emit()


## Saves the config to disk. Returns false if saving failed.
## If no path was set before this it simply returns false.
func save() -> bool:
	if not _path:
		return false

	ConfLib.ensure_dir_exists(_path.get_base_dir())
	return ConfLib.save_config(_path, get_as_dict())


## Returns the config as a [Dictionary].
## Note that this is not the definition dictionary but a simple dict
## containing just the key and value.[br]
## Example return value: [code]{"example_int": -1, "example_string": "Foo"}[/code].
func get_as_dict() -> Dictionary:
	var ret_dict: Dictionary = {}
	for object in _config:
		ret_dict.merge(object.serialize())

	return ret_dict


## Generates and returns a [Config.ConfigEditor] for this config.
func generate_editor() -> ConfigEditor:
	return ConfigEditor.new(self)


## Add a object.
func add_object(object: ConfigObject) -> void:
	_config.append(object)


## Adds a bool object.[br]
## [param label]: User facing name of this object when editing[br]
## [param key]: Key string for the object (Will be what it is saved as on disk and also what you
## get when running [method get_as_dict])[br]
## [param default_value]: Default value[br]
## [param description](Optional): Description for what this config object does
func add_bool(label: String, key: String, default_value: bool, description: String = "") -> void:
	_config.append(BoolObject.new(label, key, default_value, description))


## Adds a int object.[br]
## [param label]: User facing name of this object when editing[br]
## [param key]: Key string for the object (Will be what it is saved as on disk and also what you
## get when running [method get_as_dict])[br]
## [param default_value]: Default value[br]
## [param description](Optional): Description for what this config object does
func add_int(label: String, key: String, default_value: int, description: String = "") -> void:
	_config.append(IntObject.new(label, key, default_value, description))


## Adds a float object.[br]
## [param label]: User facing name of this object when editing[br]
## [param key]: Key string for the object (Will be what it is saved as on disk and also what you
## get when running [method get_as_dict])[br]
## [param default_value]: Default value[br]
## [param description](Optional): Description for what this config object does[br]
## [param serialize_when_default](Optional): Whether serializing/saving the object
## should still store the value when it is the same as the default
func add_float(
	label: String,
	key: String,
	default_value: float,
	description: String = "",
	serialize_when_default: bool = true
) -> void:
	_config.append(FloatObject.new(label, key, default_value, description, serialize_when_default))


## Adds an int object that is edited with a slider.[br]
## [param label]: User facing name of this object when editing[br]
## [param key]: Key string for the object (Will be what it is saved as on disk and also what you
## get when running [method get_as_dict])[br]
## [param default_value]: Default value[br]
## [param min_value], [param max_value]: Range of the slider. Loaded values aren't clamped to it
## until the user edits them, so clamp where the value is used if that matters.[br]
## [param description](Optional): Description for what this config object does
func add_int_slider(
	label: String,
	key: String,
	default_value: int,
	min_value: int,
	max_value: int,
	description: String = ""
) -> void:
	_config.append(
		IntSliderObject.new(label, key, default_value, min_value, max_value, description)
	)


## Adds a float object that is edited with a slider.[br]
## [param label]: User facing name of this object when editing[br]
## [param key]: Key string for the object (Will be what it is saved as on disk and also what you
## get when running [method get_as_dict])[br]
## [param default_value]: Default value[br]
## [param min_value], [param max_value]: Range of the slider. Loaded values aren't clamped to it
## until the user edits them, so clamp where the value is used if that matters.[br]
## [param step]: Step size of the slider, also sets how many decimals are shown[br]
## [param description](Optional): Description for what this config object does
func add_float_slider(
	label: String,
	key: String,
	default_value: float,
	min_value: float,
	max_value: float,
	step: float,
	description: String = ""
) -> void:
	_config.append(
		FloatSliderObject.new(label, key, default_value, min_value, max_value, step, description)
	)


## Adds a string object.[br]
## [param label]: User facing name of this object when editing[br]
## [param key]: Key string for the object (Will be what it is saved as on disk and also what you
## get when running [method get_as_dict])[br]
## [param default_value]: Default value[br]
## [param description](Optional): Description for what this config object does[br]
## [param secret](Optional): Hides the value in the editor until the user chooses to show it,
## e.g. for passwords
func add_string(
	label: String,
	key: String,
	default_value: String,
	description: String = "",
	secret: bool = false
) -> void:
	_config.append(StringObject.new(label, key, default_value, description, secret))


## Adds a dictionary object.[br]
## [param label]: User facing name of this object when editing[br]
## [param key]: Key string for the object (Will be what it is saved as on disk and also what you
## get when running [method get_as_dict])[br]
## [param default_value]: Default value[br]
## [param dict]: The [Dictionary] containing all the keys and values (can also be an enum).[br]
## Gdscript's [code]enum[/code] automatically generates this dict. See example below.[br]
## [param description](Optional): Description for what this config object does[br]
## Example:
## [codeblock]
## enum Example {ENUM_VALUE1, ENUM_VALUE2}
## config.add_dict("Example Enum", "example_enum", Example.ENUM_VALUE1, Example)
## [/codeblock]
## or:
## [codeblock]
## var dict: Dictionary = {"test1": "hello", "test2": "hi"}
## config.add_dict("Example Dict", "example_dict", dict.test1, dict)
## [/codeblock]
func add_dict(
	label: String, key: String, default_value: Variant, dict: Dictionary, description: String = ""
) -> void:
	_config.append(DictObject.new(label, key, default_value, dict, description))


## Adds a string array object.[br]
## This is useful if you want to store a string that can only be predetermined default_values.
## [param label]: User facing name of this object when editing[br]
## [param key]: Key string for the object (Will be what it is saved as on disk and also what you
## get when running [method get_as_dict])[br]
## [param default_value]: Default value[br]
## [param string_array]: All available values to pick from[br]
## [param description](Optional): Description for what this config object does[br]
func add_string_array(
	label: String,
	key: String,
	default_value: String,
	string_array: Array[String],
	description: String = ""
) -> void:
	_config.append(StringArrayObject.new(label, key, default_value, string_array, description))


## Adds a list of strings, edited one per line.[br]
## [param label]: User facing name of this object when editing[br]
## [param key]: Key string for the object (Will be what it is saved as on disk and also what you
## get when running [method get_as_dict])[br]
## [param default_value]: Default value[br]
## [param description](Optional): Description for what this config object does
func add_string_list(
	label: String, key: String, default_value: Array[String], description: String = ""
) -> void:
	_config.append(StringListObject.new(label, key, default_value, description))


## Adds a color object.[br]
## Note that color is stored and gets loaded with the rgba32 format.
## Use [method Color.hex] to convert back to a [Color].[br]
## [param label]: User facing name of this object when editing[br]
## [param key]: Key string for the object (Will be what it is saved as on disk and also what you
## get when running [method get_as_dict])[br]
## [param default_value]: Default value[br]
## [param description](Optional): Description for what this config object does[br]
## [param serialize_when_default](Optional): Whether serializing/saving the object
## should still store the value when it is the same as the default
func add_color(
	label: String,
	key: String,
	default_value: Color,
	description: String = "",
	serialize_when_default: bool = true
) -> void:
	_config.append(ColorObject.new(label, key, default_value, description, serialize_when_default))


## Adds a file path object.
## This is just a string object, but the editor has a button that opens a file dialog.[br]
## [param label]: User facing name of this object when editing[br]
## [param key]: Key string for the object (Will be what it is saved as on disk and also what you
## get when running [method get_as_dict])[br]
## [param default_value]: Default value[br]
## [param description](Optional): Description for what this config object does[br]
## [param file_filters](Optional): Specify which file types are supported. See [member FileDialog.filters]
func add_file_path(
	label: String,
	key: String,
	default_value: String,
	description: String = "",
	file_filters: Array[String] = []
) -> void:
	_config.append(FilePathObject.new(label, key, default_value, description, file_filters))


## Clears the config of all objects.
func clear_objects() -> void:
	_config = []


## Get a [Config.ConfigObject] by [param key].
func get_object(key: String) -> ConfigObject:
	for object in _config:
		if object.get_key() == key:
			return object

	return null


## Get all objects of the config.
func get_objects() -> Array[ConfigObject]:
	return _config


## Set the path of the config.
func set_config_path(path: String) -> void:
	_path = path


class ConfigObject:
	var _label: String:
		get = get_label,
		set = set_label
	var _key: String:
		get = get_key,
		set = set_key
	var _description: String:
		get = get_description,
		set = set_description

	func _init(label: String, key: String, description: String = ""):
		_label = label
		_key = key
		if description != "":
			_description = description

	func get_label() -> String:
		return _label

	func set_label(value: String) -> void:
		_label = value

	func get_key() -> String:
		return _key

	func set_key(value: String) -> void:
		_key = value

	func get_description() -> String:
		return _description

	func set_description(value: String) -> void:
		_description = value

	func get_value() -> Variant:
		return null

	func set_value(_value) -> void:
		pass

	func serialize() -> Dictionary:
		return {}


class BoolObject:
	extends ConfigObject
	var _value: bool:
		set = set_value,
		get = get_value

	func _init(label: String, key: String, value: bool, description: String = ""):
		super(label, key, description)
		_value = value

	func get_value() -> bool:
		return _value

	func set_value(value: bool):
		_value = value

	func serialize() -> Dictionary:
		return {_key: _value}


class IntObject:
	extends ConfigObject
	var _value: int:
		set = set_value,
		get = get_value

	func _init(label: String, key: String, value: int, description: String = ""):
		super(label, key, description)
		_value = value

	func get_value() -> int:
		return _value

	func set_value(value: int) -> void:
		_value = value

	func serialize() -> Dictionary:
		return {_key: _value}


class FloatObject:
	extends ConfigObject
	var _value: float:
		set = set_value,
		get = get_value
	var _default_value: float
	var _serialize_when_default: bool

	func _init(
		label: String,
		key: String,
		value: float,
		description: String = "",
		serialize_when_default: bool = true
	):
		super(label, key, description)
		_value = value
		_default_value = value
		_serialize_when_default = serialize_when_default

	func get_value() -> float:
		return _value

	func set_value(value: float):
		_value = value

	func get_default_value() -> float:
		return _default_value

	## A value that matched the old default follows it to the new one.
	func set_default_value(value: float) -> void:
		if is_equal_approx(_value, _default_value):
			_value = value
		_default_value = value

	func get_serialize_when_default() -> bool:
		return _serialize_when_default

	func serialize() -> Dictionary:
		if _serialize_when_default or not is_equal_approx(_value, _default_value):
			return {_key: _value}

		return {}


class IntSliderObject:
	extends IntObject
	var min_value: int
	var max_value: int

	func _init(
		label: String,
		key: String,
		value: int,
		init_min_value: int,
		init_max_value: int,
		description: String = ""
	):
		super(label, key, value, description)
		min_value = init_min_value
		max_value = init_max_value


class FloatSliderObject:
	extends FloatObject
	var min_value: float
	var max_value: float
	var step: float

	func _init(
		label: String,
		key: String,
		value: float,
		init_min_value: float,
		init_max_value: float,
		init_step: float,
		description: String = ""
	):
		super(label, key, value, description)
		min_value = init_min_value
		max_value = init_max_value
		step = init_step


class StringObject:
	extends ConfigObject
	var secret: bool
	var _value: String:
		set = set_value,
		get = get_value

	func _init(
		label: String,
		key: String,
		value: String,
		description: String = "",
		init_secret: bool = false
	):
		super(label, key, description)
		_value = value
		secret = init_secret

	func get_value() -> String:
		return _value

	func set_value(value: String):
		_value = value

	func serialize() -> Dictionary:
		return {_key: _value}


class DictObject:
	extends ConfigObject
	var _value: Variant:
		set = set_value,
		get = get_value
	var _default_value: Variant = null:
		get = get_default_value,
		set = set_default_value
	var _dict: Dictionary:
		get = get_dict,
		set = set_dict

	func _init(
		label: String, key: String, value: Variant, dict: Dictionary, description: String = ""
	):
		super(label, key, description)
		_dict = dict
		_value = value
		_default_value = _value

	func get_value() -> Variant:
		return _value

	# Returns the matching entry in _dict.values(), or null if there is none.
	# Not using Dictionary/Array.has() here since it hash-compares, which
	# treats int and float as different even though `==` doesn't. Values
	# loaded from JSON can come back as float, so that would wrongly
	# reject a valid, previously saved value (e.g. an enum int).
	func _find_value(value: Variant) -> Variant:
		for dict_value in _dict.values():
			if dict_value == value:
				return dict_value
		return null

	func set_value(value: Variant):
		var matched: Variant = _find_value(value)
		if matched != null:
			_value = matched
		elif value != null:
			push_error("Value not in enum")

	func get_default_value() -> Variant:
		return _default_value

	func set_default_value(value: Variant) -> void:
		var matched: Variant = _find_value(value)
		if matched != null:
			_default_value = matched
		elif value != null:
			push_error("Default value not in dictionary")

	func get_dict() -> Dictionary:
		return _dict

	func set_dict(dict: Dictionary) -> void:
		_dict = dict

	func serialize() -> Dictionary:
		return {_key: _value}


class StringArrayObject:
	extends ConfigObject
	var _value: String:
		set = set_value,
		get = get_value
	var _default_value: String:
		get = get_default_value,
		set = set_default_value
	var _string_array: Array[String]:
		set = set_string_array,
		get = get_string_array

	func _init(
		label: String,
		key: String,
		value: String,
		string_array: Array[String],
		description: String = ""
	):
		super(label, key, description)
		_string_array = string_array
		_value = value
		_default_value = value

	func get_value() -> String:
		return _value

	func set_value(value: String):
		if value in _string_array:
			_value = value

	func get_default_value() -> String:
		return _default_value

	func set_default_value(value: String) -> void:
		_default_value = value

	func get_string_array() -> Array[String]:
		return _string_array

	func set_string_array(array: Array[String]) -> void:
		_string_array = array

	func serialize() -> Dictionary:
		return {_key: _value}


class StringListObject:
	extends ConfigObject
	var _value: Array[String] = []

	func _init(label: String, key: String, value: Array[String], description: String = ""):
		super(label, key, description)
		_value = value.duplicate()

	func get_value() -> Array[String]:
		return _value.duplicate()

	# Loaded from JSON as an untyped Array.
	func set_value(value: Variant) -> void:
		if typeof(value) != TYPE_ARRAY:
			return
		_value.clear()
		for item in value:
			_value.append(str(item))

	func serialize() -> Dictionary:
		return {_key: _value.duplicate()}


class ColorObject:
	extends ConfigObject
	var _value: Color
	var _default_value: Color
	var _serialize_when_default: bool

	func _init(
		label: String,
		key: String,
		value: Color,
		description: String = "",
		serialize_when_default: bool = true
	):
		super(label, key, description)
		_value = value.to_rgba32()
		_default_value = _value
		_serialize_when_default = serialize_when_default

	## Get value as rgba32
	func get_value() -> int:
		return _value.to_rgba32()

	## Set value from rgba32
	func set_value(value: int):
		_value = Color.hex(value)

	func get_value_color() -> Color:
		return _value

	func set_value_color(value: Color):
		_value = value

	func get_default_value() -> Color:
		return _default_value

	func set_default_value(value: Color) -> void:
		if get_value() == _default_value.to_rgba32():
			set_value_color(value)
		_default_value = value

	## Serialization happens with value in rgba32 format
	func serialize() -> Dictionary:
		if _serialize_when_default or get_value() != _default_value.to_rgba32():
			return {_key: get_value()}

		return {}


class FilePathObject:
	extends StringObject
	var file_filters: Array[String]

	func _init(
		label: String,
		key: String,
		default_value: String,
		description: String = "",
		init_file_filters: Array[String] = []
	):
		super(label, key, default_value, description)
		file_filters = init_file_filters


## An editor for a [Config]
##
## The editor is a [VBoxContainer] that contains a row for each object
## inside a [Config]. Each row allows a user to edit the values for the objects.[br]
## A editor is always linked to a [Config] and allows directly applying and saving to
## the config. If you need to react to changes connect to the configs
## [signal Config.config_changed] signal.
class ConfigEditor:
	extends VBoxContainer

	var _config_ref: Config
	var _object_editors: Array[VariantEditor] = []

	func _init(config: Config) -> void:
		_config_ref = config

		set_anchors_preset(PRESET_FULL_RECT)
		add_theme_constant_override("separation", 10)

		for object in _config_ref._config:
			if object is BoolObject:
				_object_editors.append(BoolEditor.new(object))
			elif object is IntSliderObject or object is FloatSliderObject:
				_object_editors.append(SliderEditor.new(object))
			elif object is FilePathObject:
				_object_editors.append(FilePathEditor.new(object))
			elif object is IntObject:
				_object_editors.append(IntEditor.new(object))
			elif object is FloatObject:
				_object_editors.append(FloatEditor.new(object))
			elif object is StringObject:
				_object_editors.append(StringEditor.new(object))
			elif object is DictObject:
				_object_editors.append(DictEditor.new(object))
			elif object is StringArrayObject:
				_object_editors.append(StringArrayEditor.new(object))
			elif object is StringListObject:
				_object_editors.append(StringListEditor.new(object))
			elif object is ColorObject:
				_object_editors.append(ColorEditor.new(object))

		for editor in _object_editors:
			add_child(editor)

	## Applies the current values to the config via [method Config.apply_dict].
	## Note that this doesn't save to disk, use [method save] for this.
	func apply() -> void:
		_config_ref.apply_dict(serialize())

	## Returns a key value [Dictionary] with the current values.
	func serialize() -> Dictionary:
		var save_dict: Dictionary = {}
		for child in get_children():
			save_dict[child.get_key()] = child.get_value()

		return save_dict

	## Saves the config via [method Config.save].
	## Note that this doesn't apply the current editor values, use [method apply] for this.
	func save() -> void:
		_config_ref.save()

	## Get a specific editor by [param key].
	## Useful if you e.g. need to change some values for an object editor after
	## the the editor was already initialized.
	func get_editor(key: String) -> VariantEditor:
		for editor in _object_editors:
			if key == editor.get_key():
				return editor

		return null

	## Set all values at once.
	func set_values(values: Array[Variant]) -> void:
		if values.size() > _object_editors.size():
			push_error("Trying to set too many values for Config")
			return
		for i in values.size():
			_object_editors[i].set_value(values[i])

	## Get all values at once.
	func get_values() -> Array[Variant]:
		var ret_arr: Array[Variant] = []
		for object_editor in _object_editors:
			ret_arr.append(object_editor.get_value())

		return ret_arr


class VariantEditor:
	extends HBoxContainer
	## Emitted by editors that support it whenever their live value changes,
	## ahead of [method Config.ConfigEditor.apply]. Not emitted by every editor type.
	signal value_changed(value: Variant)

	var _key: String
	var _name_label: Label = Label.new()
	var _description_label: RichTextLabel

	func _init(object: ConfigObject):
		_key = object.get_key()

		var vbox: VBoxContainer = VBoxContainer.new()
		vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL

		vbox.add_child(_name_label)
		set_label(object.get_label())

		_description_label = RichTextLabel.new()
		_description_label.fit_content = true
		_description_label.scroll_active = false
		_description_label.bbcode_enabled = true
		vbox.add_child(_description_label)
		set_description(object.get_description())

		add_child(vbox)

	func set_description(description: String):
		_description_label.visible = description != ""
		# Making everything just [indent] is a bit of a hack, but works visually
		_description_label.text = "[indent]%s[/indent]" % description

	func set_label(value: String):
		_name_label.text = value

	func get_key() -> String:
		return _key

	func set_value(_value):
		pass

	func get_value():
		pass

	## Validates the current value set in the editor against the [param value].[br]
	## It will return false if the value IS the value and also indicate that the validation
	## failed by modulating the editor red.
	## An example would be when you have a string and this string is required to be set
	## this function could be used like this:
	## [codeblock]
	## var abort: bool = false
	## abort = not editor.get_editor("example_key").validate("") or abort
	## abort = not editor.get_editor("example_key2").validate("") or abort
	## if abort:
	##     ... # handle error
	## [/codeblock]
	func validate(value: Variant) -> bool:
		if get_value() == value:
			modulate = Color.RED
			return false

		modulate = Color.WHITE
		return true


class BoolEditor:
	extends VariantEditor
	var _value_editor: CheckBox

	func _init(object: BoolObject):
		super(object)

		_value_editor = CheckBox.new()
		_value_editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_value_editor.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		add_child(_value_editor)
		set_value(object.get_value())

	func set_value(value: bool):
		_value_editor.button_pressed = value

	func get_value() -> bool:
		return _value_editor.button_pressed


class IntEditor:
	extends VariantEditor
	var _value_editor: SpinBox

	func _init(object: IntObject):
		super(object)

		_value_editor = SpinBox.new()
		_value_editor.step = 1
		_value_editor.min_value = -100000000
		_value_editor.max_value = 100000000
		_value_editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_value_editor.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		add_child(_value_editor)
		set_value(object.get_value())
		_value_editor.value_changed.connect(
			func(value: float) -> void: value_changed.emit(int(value))
		)

	func set_value(value: int):
		_value_editor.value = value

	func get_value() -> int:
		return int(_value_editor.value)


class FloatEditor:
	extends VariantEditor
	var _value_editor: SpinBox
	var _reset_to_default_button: TextureButton
	var _default_value: float

	func _init(object: FloatObject):
		super(object)

		_default_value = object.get_default_value()

		var value_hbox: HBoxContainer = HBoxContainer.new()
		value_hbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		value_hbox.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		add_child(value_hbox)

		_value_editor = SpinBox.new()
		_value_editor.step = 0.00001
		_value_editor.min_value = -100000000
		_value_editor.max_value = 100000000
		_value_editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_value_editor.value_changed.connect(_on_value_changed)
		_value_editor.value_changed.connect(func(value: float) -> void: value_changed.emit(value))
		value_hbox.add_child(_value_editor)

		# Only where not storing the default means something, e.g. following a global default.
		if not object.get_serialize_when_default():
			_reset_to_default_button = TextureButton.new()
			_reset_to_default_button.texture_normal = RESTORE_DEFAULT_ICON
			_reset_to_default_button.ignore_texture_size = true
			_reset_to_default_button.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_CENTERED
			_reset_to_default_button.custom_minimum_size = Vector2(25, 28)
			_reset_to_default_button.pressed.connect(set_value.bind(_default_value))
			value_hbox.add_child(_reset_to_default_button)

		set_value(object.get_value())

	func set_value(value: float):
		_value_editor.value = value
		_on_value_changed(value)

	func get_value() -> float:
		return _value_editor.value

	func _on_value_changed(value: float) -> void:
		if _reset_to_default_button:
			_reset_to_default_button.visible = not is_equal_approx(value, _default_value)


## Edits both [Config.IntSliderObject] and [Config.FloatSliderObject].
class SliderEditor:
	extends VariantEditor
	var _slider: HSlider = HSlider.new()
	var _value_label: Label = Label.new()
	var _is_int: bool

	func _init(object: ConfigObject):
		super(object)

		_is_int = object is IntSliderObject
		if _is_int:
			var int_object: IntSliderObject = object as IntSliderObject
			_slider.min_value = int_object.min_value
			_slider.max_value = int_object.max_value
			_slider.step = 1
		else:
			var float_object: FloatSliderObject = object as FloatSliderObject
			_slider.min_value = float_object.min_value
			_slider.max_value = float_object.max_value
			_slider.step = float_object.step

		# Own box so the value label doesn't take from the slider's half of the row.
		var value_hbox: HBoxContainer = HBoxContainer.new()
		value_hbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		value_hbox.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		add_child(value_hbox)

		_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		value_hbox.add_child(_slider)

		# Fixed width, so the slider doesn't shift while dragging.
		_value_label.custom_minimum_size = Vector2(60, 0)
		_value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		value_hbox.add_child(_value_label)

		set_value(object.get_value())
		_slider.value_changed.connect(
			func(_value: float) -> void:
				_update_label()
				value_changed.emit(get_value())
		)

	func set_value(value: float) -> void:
		_slider.value = value
		_update_label()

	func get_value() -> Variant:
		return int(_slider.value) if _is_int else _slider.value

	## The slider, e.g. to draw something behind it with [member CanvasItem.show_behind_parent].
	func get_slider() -> HSlider:
		return _slider

	func _update_label() -> void:
		_value_label.text = (
			str(int(_slider.value))
			if _is_int
			else String.num(_slider.value, step_decimals(_slider.step))
		)


class StringEditor:
	extends VariantEditor
	## Extra width left of a secret's show/hide icon that still toggles it, for touch.
	const SECRET_ICON_TOUCH_PADDING: float = 8.0
	var _value_editor: LineEdit
	var _secret_icon_pressed: bool = false

	func _init(object: StringObject):
		super(object)

		_value_editor = LineEdit.new()
		_value_editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_value_editor.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_value_editor.secret = object.secret
		if object.secret:
			_value_editor.right_icon = SHOW_SECRET_ICON
			_value_editor.gui_input.connect(_on_value_editor_gui_input)
		add_child(_value_editor)
		set_value(object.get_value())

	func set_value(value: String):
		_value_editor.text = value

	func get_value() -> String:
		return _value_editor.text

	# LineEdit's right icon isn't clickable, but this signal comes before LineEdit handles a click.
	func _on_value_editor_gui_input(event: InputEvent) -> void:
		var click: InputEventMouseButton = event as InputEventMouseButton
		if click == null or click.button_index != MOUSE_BUTTON_LEFT:
			return
		if not click.pressed:
			# Only the release of a press on the icon, so LineEdit still ends its own drags.
			if _secret_icon_pressed:
				_secret_icon_pressed = false
				_value_editor.accept_event()
			return
		var margin: float = _value_editor.get_theme_stylebox("normal").get_margin(SIDE_RIGHT)
		var icon_start: float = _value_editor.size.x - _value_editor.right_icon.get_width() - margin
		if click.position.x < icon_start - SECRET_ICON_TOUCH_PADDING:
			return
		_secret_icon_pressed = true
		_value_editor.accept_event()
		_value_editor.secret = not _value_editor.secret
		_value_editor.right_icon = SHOW_SECRET_ICON if _value_editor.secret else HIDE_SECRET_ICON


class DictEditor:
	extends VariantEditor

	signal value_selected(value_text: String)

	var _value_editor_hbox: HBoxContainer = HBoxContainer.new()
	var _value_editor: OptionButton
	var _default_button: TextureButton
	var _default_value: Variant
	var _dict: Dictionary

	func _init(object: DictObject):
		super(object)

		_value_editor_hbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_value_editor_hbox.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		add_child(_value_editor_hbox)

		_dict = object.get_dict()
		_value_editor = OptionButton.new()
		_value_editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_value_editor.theme_type_variation = "ConfigEditorOptionButton"
		_value_editor.custom_minimum_size = Vector2(0, 28)
		_value_editor.item_selected.connect(_on_value_editor_item_selected)
		_value_editor_hbox.add_child(_value_editor)

		_default_button = TextureButton.new()
		_default_button.texture_normal = RESTORE_DEFAULT_ICON
		_default_button.ignore_texture_size = true
		_default_button.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_CENTERED
		_default_button.custom_minimum_size = Vector2(25, 28)
		_default_button.pressed.connect(_on_default_button_pressed)
		_value_editor_hbox.add_child(_default_button)

		setup_value_editor()
		_default_value = object.get_default_value()
		_default_button.visible = _default_value != object.get_value()
		set_value(object.get_value())

	func setup_value_editor():
		_value_editor.clear()
		for key in _dict:
			_value_editor.add_item(key)

	func set_value(value: Variant):
		if value == null:
			return

		# find_key() hash-compares, rejecting a JSON-loaded float against an int key.
		var matched_value: Variant = null
		for dict_value in _dict.values():
			if dict_value == value:
				matched_value = dict_value
				break

		if matched_value == null:
			push_error("Value not found in enum")
			return

		var id: int = -1
		var value_string: Variant = _dict.find_key(matched_value)
		for i in _value_editor.get_item_count():
			if _value_editor.get_item_text(i) == value_string:
				id = i

		if id == -1:
			push_error("Value not found in enum value editor")
			return

		_value_editor.select(id)
		value_selected.emit(_value_editor.get_item_text(id))
		if _default_value != null:
			_default_button.visible = matched_value != _default_value

	func set_dict(dict: Dictionary):
		_dict = dict
		setup_value_editor()

	func get_value_editor() -> OptionButton:
		return _value_editor

	func get_value():
		return _dict.get(_value_editor.get_item_text(_value_editor.get_selected_id()))

	func get_value_string() -> String:
		var value: Variant = get_value()
		for item in _dict:
			if _dict[item] == value:
				return item

		return ""

	func _on_default_button_pressed() -> void:
		set_value(_default_value)

	func _on_value_editor_item_selected(index: int) -> void:
		if _default_value != null:
			_default_button.visible = _dict[_value_editor.get_item_text(index)] != _default_value
		value_selected.emit(_value_editor.get_item_text(index))


class StringArrayEditor:
	extends VariantEditor
	var _value_editor_hbox: HBoxContainer = HBoxContainer.new()
	var _value_editor: OptionButton
	var _default_button: TextureButton
	var _default_value: String
	var _default_button_disabled: bool = false:
		set = set_default_button_disabled
	var _string_array: Array[String]

	func _init(object: StringArrayObject) -> void:
		super(object)

		_value_editor_hbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_value_editor_hbox.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		add_child(_value_editor_hbox)

		_string_array = object.get_string_array()
		_value_editor = OptionButton.new()
		_value_editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_value_editor.theme_type_variation = "ConfigEditorOptionButton"
		_value_editor.custom_minimum_size = Vector2(0, 28)
		_value_editor.item_selected.connect(_on_value_editor_item_selected)
		_value_editor_hbox.add_child(_value_editor)

		_default_button = TextureButton.new()
		_default_button.texture_normal = RESTORE_DEFAULT_ICON
		_default_button.ignore_texture_size = true
		_default_button.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_CENTERED
		_default_button.custom_minimum_size = Vector2(25, 28)
		_default_button.pressed.connect(_on_default_button_pressed)
		_default_button.visible = false
		_value_editor_hbox.add_child(_default_button)

		setup_value_editor()
		_default_value = object.get_default_value()
		set_value(object.get_value())

	func setup_value_editor() -> void:
		_value_editor.clear()
		for string in _string_array:
			_value_editor.add_item(string)

	func set_value(value: String) -> void:
		if not _default_button_disabled:
			_default_button.visible = value != _default_value

		if not value in _string_array:
			_value_editor.select(-1)
			return

		for i in _value_editor.get_item_count():
			if _value_editor.get_item_text(i) == value:
				_value_editor.select(i)

	func set_string_array(array: Array[String]) -> void:
		_string_array = array
		setup_value_editor()

	func get_value_editor() -> OptionButton:
		return _value_editor

	func get_value() -> String:
		if _value_editor.get_selected_id() == -1:
			return ""

		return _value_editor.get_item_text(_value_editor.get_selected_id())

	func set_default_button_disabled(value: bool) -> void:
		_default_button_disabled = value
		if _default_button:
			_default_button.visible = false

	func _on_default_button_pressed() -> void:
		set_value(_default_value)

	func _on_value_editor_item_selected(index: int) -> void:
		if not _default_button_disabled:
			_default_button.visible = _value_editor.get_item_text(index) != _default_value


class StringListEditor:
	extends VariantEditor
	var _value_editor: TextEdit

	func _init(object: StringListObject):
		super(object)

		_value_editor = TextEdit.new()
		_value_editor.placeholder_text = "One per line"
		_value_editor.scroll_fit_content_height = true
		_value_editor.custom_minimum_size = Vector2(0, 80)
		_value_editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_value_editor.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		add_child(_value_editor)
		set_value(object.get_value())

	func set_value(value: Array):
		_value_editor.text = "\n".join(value.map(func(item: Variant) -> String: return str(item)))

	func get_value() -> Array[String]:
		var values: Array[String] = []
		for line in _value_editor.text.split("\n"):
			if not line.strip_edges().is_empty():
				values.append(line.strip_edges())
		return values


class ColorEditor:
	extends VariantEditor
	var _value_editor: ColorPickerButton
	var _reset_to_default_button: TextureButton
	var _default_value: Color

	func _init(object: ColorObject):
		super(object)

		_default_value = object.get_default_value()

		_reset_to_default_button = TextureButton.new()
		_reset_to_default_button.texture_normal = RESTORE_DEFAULT_ICON
		_reset_to_default_button.ignore_texture_size = true
		_reset_to_default_button.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_CENTERED
		_reset_to_default_button.custom_minimum_size = Vector2(25, 28)
		_reset_to_default_button.visible = false
		_reset_to_default_button.pressed.connect(set_value_color.bind(object.get_default_value()))

		var color_hbox: HBoxContainer = HBoxContainer.new()
		color_hbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		color_hbox.size_flags_vertical = Control.SIZE_SHRINK_CENTER

		_value_editor = ColorPickerButton.new()
		_value_editor.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_value_editor.custom_minimum_size = Vector2(50, 28)
		_value_editor.color_changed.connect(_on_color_changed)
		set_value(object.get_value())

		color_hbox.add_child(_value_editor)
		color_hbox.add_child(_reset_to_default_button)

		add_child(color_hbox)

	func set_value(value: int):
		_value_editor.color = Color.hex(value)
		_on_color_changed(Color.hex(value))

	func get_value() -> int:
		return _value_editor.color.to_rgba32()

	func set_value_color(value: Color):
		_value_editor.color = value
		_on_color_changed(value)

	func get_value_color() -> Color:
		return _value_editor.color

	func _on_color_changed(color: Color) -> void:
		_reset_to_default_button.visible = color.to_rgba32() != _default_value.to_rgba32()


class FilePathEditor:
	extends VariantEditor
	var _value_editor: LineEdit
	var _file_dialog: FileDialog

	func _init(object: FilePathObject):
		super(object)

		_file_dialog = FileDialog.new()
		_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		_file_dialog.title = "Select file"
		_file_dialog.use_native_dialog = true
		_file_dialog.force_native = true
		_file_dialog.filters = object.file_filters
		_file_dialog.file_selected.connect(_on_file_dialog_completed)
		_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_file_dialog.size = Vector2(1000, 600)
		_file_dialog.initial_position = Window.WINDOW_INITIAL_POSITION_CENTER_PRIMARY_SCREEN
		add_child(_file_dialog)

		var editor_hbox: HBoxContainer = HBoxContainer.new()
		editor_hbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		editor_hbox.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		editor_hbox.add_theme_constant_override("separation", 10)

		_value_editor = LineEdit.new()
		_value_editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL

		var open_file_dialog_button: Button = Button.new()
		open_file_dialog_button.text = "..."
		open_file_dialog_button.pressed.connect(_on_open_file_dialog_button_pressed)

		editor_hbox.add_child(_value_editor)
		editor_hbox.add_child(open_file_dialog_button)
		set_value(object.get_value())

		add_child(editor_hbox)

	func set_value(value: String):
		_value_editor.text = value

	func get_value() -> String:
		return _value_editor.text

	func _on_open_file_dialog_button_pressed() -> void:
		var initial_path: String = get_value().get_base_dir()
		if not initial_path.begins_with("/"):
			initial_path = ConfLib.get_absolute_path(
				ArgumentParser.get_conf_dir().path_join(get_value().get_base_dir())
			)

		_file_dialog.current_dir = initial_path
		_file_dialog.show()

	func _on_file_dialog_completed(selected_path: String) -> void:
		set_value(selected_path)
