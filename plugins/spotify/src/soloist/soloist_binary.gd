class_name SoloistBinary
extends RefCounted
## Finds the Soloist executable and imports it from a downloaded release archive. Soloist is never
## bundled with DreamDeck, the user downloads it from [constant DOWNLOAD_PAGE_URL].

const DOWNLOAD_PAGE_URL: String = (
	"https://developer.spotify.com/personal/documentation/soloist/reference/"
	+ "downloads-and-updates"
)
## Soloist builds stop working this many days after their build date.
const BUILD_LIFETIME_DAYS: int = 90
const SECONDS_PER_DAY: int = 24 * 60 * 60
const ARCHIVE_FILTERS: PackedStringArray = ["*.tar.gz, *.tgz, *.zip ; Soloist release archive"]
## Shipped next to the executable, kept with it.
const EXTRA_FILES: PackedStringArray = ["CHANGELOG.md", "THIRD_PARTY_LICENSES.txt"]
const EXIT_CODE_EXPIRED: int = 10

const STAGING_PREFIX: String = "new_"
const TAR_BLOCK_SIZE: int = 512
const MAX_UNPACKED_SIZE: int = 1 << 30
const EXECUTABLE_PERMISSIONS: int = (
	FileAccess.UNIX_READ_OWNER
	| FileAccess.UNIX_WRITE_OWNER
	| FileAccess.UNIX_EXECUTE_OWNER
	| FileAccess.UNIX_READ_GROUP
	| FileAccess.UNIX_EXECUTE_GROUP
	| FileAccess.UNIX_READ_OTHER
	| FileAccess.UNIX_EXECUTE_OTHER
)


static func executable_name() -> String:
	return "soloist.exe" if OS.get_name() == "Windows" else "soloist"


## Returns the imported executable in [param install_dir] if there is one, otherwise the one found
## in PATH, otherwise an empty string.
static func find(install_dir: String) -> String:
	var imported: String = install_dir.path_join(executable_name())
	if FileAccess.file_exists(imported):
		return imported
	return find_in_path()


## Returns the path of [param file_name] in the first PATH dir that has it, or an empty string.
static func find_in_path(file_name: String = executable_name()) -> String:
	var separator: String = ";" if OS.get_name() == "Windows" else ":"
	for dir in OS.get_environment("PATH").split(separator, false):
		var candidate: String = dir.path_join(file_name)
		if FileAccess.file_exists(candidate):
			return candidate
	return ""


## Runs [code]--version[/code]. Returns [code]{"version": String, "exit_code": int}[/code], the
## version is empty if the file isn't a working Soloist executable.
static func probe(path: String) -> Dictionary:
	var output: Array = []
	var exit_code: int = OS.execute(path, ["--version"], output, true)
	var version: String = ""
	if exit_code == 0 and not output.is_empty():
		var first_line: String = str(output[0]).strip_edges().get_slice("\n", 0)
		if first_line.begins_with("soloist "):
			version = first_line
	return {"version": version, "exit_code": exit_code}


## Returns the Unix time the build expires at, read from its [code]--version[/code] output.
## 0 if unknown.
static func expiry_time(version: String) -> int:
	var regex: RegEx = RegEx.create_from_string("\\((\\d{4})(\\d{2})(\\d{2})\\)")
	var result: RegExMatch = regex.search(version)
	if not result:
		return 0
	var build_time: int = (
		Time
		. get_unix_time_from_datetime_dict(
			{
				"year": int(result.get_string(1)),
				"month": int(result.get_string(2)),
				"day": int(result.get_string(3)),
				"hour": 0,
				"minute": 0,
				"second": 0,
			}
		)
	)
	return build_time + BUILD_LIFETIME_DAYS * SECONDS_PER_DAY


## Whole days left until [param expiry] (see [method expiry_time]), negative once it passed.
static func days_left(expiry: int) -> int:
	return floori((expiry - Time.get_unix_time_from_system()) / SECONDS_PER_DAY)


## Unpacks the executable from a release archive (.tar.gz or .zip) into a staging file in
## [param install_dir] and checks that it runs here. Returns an error message, empty on success.
## [method install_staged] then puts it in place.
static func stage_archive(archive_path: String, install_dir: String) -> String:
	var files: Dictionary = {}
	var error: String = _read_archive(archive_path, files)
	if error:
		return error
	var name: String = executable_name()
	if not files.has(name):
		return (
			"The archive contains no %s. Make sure it's the download for %s."
			% [name, OS.get_name()]
		)

	ConfLib.ensure_dir_exists(install_dir)
	var staged_path: String = _staged_path(install_dir)
	if not _write_file(staged_path, files[name]):
		return "Couldn't write %s." % staged_path
	if OS.get_name() != "Windows":
		FileAccess.set_unix_permissions(staged_path, EXECUTABLE_PERMISSIONS)

	var result: Dictionary = probe(staged_path)
	if result["version"].is_empty():
		DirAccess.remove_absolute(staged_path)
		if result["exit_code"] == EXIT_CODE_EXPIRED:
			return "This Soloist build has already expired. Download the latest one."
		return (
			"The Soloist in this archive doesn't run here (exit code %d). Make sure it's the download for %s on %s."
			% [result["exit_code"], OS.get_name(), Engine.get_architecture_name()]
		)

	for extra_file in EXTRA_FILES:
		if files.has(extra_file):
			_write_file(install_dir.path_join(extra_file), files[extra_file])
	return ""


## Replaces the imported executable with the one staged by [method stage_archive]. Soloist must
## not be running, Windows can't replace a running executable. Returns an error message, empty on
## success.
static func install_staged(install_dir: String) -> String:
	var staged_path: String = _staged_path(install_dir)
	var final_path: String = install_dir.path_join(executable_name())
	if not FileAccess.file_exists(staged_path):
		return "Nothing to install."
	if FileAccess.file_exists(final_path):
		var remove_error: Error = DirAccess.remove_absolute(final_path)
		if remove_error != OK:
			return "Couldn't replace the old Soloist: %s" % error_string(remove_error)
	var rename_error: Error = DirAccess.rename_absolute(staged_path, final_path)
	if rename_error != OK:
		return "Couldn't install Soloist: %s" % error_string(rename_error)
	return ""


static func _staged_path(install_dir: String) -> String:
	return install_dir.path_join(STAGING_PREFIX + executable_name())


# Fills [param files] (file name -> PackedByteArray) with the wanted files, matched by file name
# wherever they are in the archive. Returns an error message, empty on success.
static func _read_archive(path: String, files: Dictionary) -> String:
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if not file:
		return "Couldn't open %s: %s" % [path.get_file(), error_string(FileAccess.get_open_error())]
	var magic: PackedByteArray = file.get_buffer(2)
	file.close()

	var wanted: PackedStringArray = EXTRA_FILES.duplicate()
	wanted.append(executable_name())

	# "PK", zip
	if magic.size() == 2 and magic[0] == 0x50 and magic[1] == 0x4B:
		var zip: ZIPReader = ZIPReader.new()
		if zip.open(path) != OK:
			return "Couldn't open the zip archive, it may be damaged."
		for entry in zip.get_files():
			if entry.get_file() in wanted:
				files[entry.get_file()] = zip.read_file(entry)
		zip.close()
		return ""

	var data: PackedByteArray = FileAccess.get_file_as_bytes(path)
	# gzip
	if data.size() >= 2 and data[0] == 0x1F and data[1] == 0x8B:
		data = data.decompress_dynamic(MAX_UNPACKED_SIZE, FileAccess.COMPRESSION_GZIP)
		if data.is_empty():
			return "Couldn't unpack the archive, it may be damaged."
	return _read_tar(data, wanted, files)


# A minimal tar reader: only regular files with short names, which is all Soloist's archives hold.
static func _read_tar(
	data: PackedByteArray, wanted: PackedStringArray, files: Dictionary
) -> String:
	var offset: int = 0
	while offset + TAR_BLOCK_SIZE <= data.size():
		var header: PackedByteArray = data.slice(offset, offset + TAR_BLOCK_SIZE)
		# Two zero blocks end the archive
		if header.count(0) == TAR_BLOCK_SIZE:
			break
		var size: int = _parse_octal(header.slice(124, 136))
		var content_start: int = offset + TAR_BLOCK_SIZE
		if content_start + size > data.size():
			return "The archive is incomplete, try downloading it again."

		var name: String = _parse_string(header.slice(0, 100)).get_file()
		# '0', or NUL from pre-POSIX tars
		var regular_file: bool = header[156] == 0x30 or header[156] == 0
		if regular_file and name in wanted:
			files[name] = data.slice(content_start, content_start + size)
		offset = content_start + size + posmod(-size, TAR_BLOCK_SIZE)

	if files.is_empty():
		return "This isn't a Soloist release archive."
	return ""


static func _parse_octal(field: PackedByteArray) -> int:
	var value: int = 0
	var seen_digit: bool = false
	for byte in field:
		if byte >= 0x30 and byte <= 0x37:
			value = value * 8 + byte - 0x30
			seen_digit = true
		elif seen_digit:
			break
	return value


static func _parse_string(field: PackedByteArray) -> String:
	var end: int = field.find(0)
	if end != -1:
		field = field.slice(0, end)
	return field.get_string_from_utf8()


static func _write_file(path: String, content: PackedByteArray) -> bool:
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if not file:
		return false
	file.store_buffer(content)
	file.close()
	return true
