@tool
extends RefCounted


const _Settings := preload("settings.gd")

enum ExportMode {
	TEXT = 0,
	BINARY,
	COMPRESSED,
}

var obfuscation_enabled : bool = true
var shuffle_top_level : bool = true
var inline_constants : bool = true
var inline_enums : bool = true
var obfuscate_export_vars : bool = true
var obfuscate_signals : bool = true
var symbol_target_length : int = 30
var symbol_prefix : String = "__"
var symbol_characters : String = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_"
var symbol_seed : int = 0
var symbol_dynamic_seed : bool = false
var strip_comments : bool = true
var strip_empty_lines : bool = true
var strip_extraneous_spacing : bool = true
var strip_editor_annotations : bool = true
var strip_static_typing : bool = false
var strip_sequential_newlines : bool = true
var striped_static_typing_be_initialized : bool = true
var strip_assert_statements : bool = true
var strip_debug_statements : bool = false
var feature_filters : bool = true
var regex_filter_enabled : bool = true
var regex_filter : String = ""
var preprocessor_prefix : String = "##"
var source_map_path : String = get_script().resource_path.get_base_dir() + "/source_maps"
var source_map_max_files : int = 10
var source_map_compress : bool = true
var source_map_inject_name : bool = true
var debug_scripts : PackedStringArray
var debug_resources : PackedStringArray
var obfuscate_debug_only : bool = false
var export_mode : int = ExportMode.TEXT

var use_custom_token_ignore_file : bool = false
var custom_token_ignore_file_path : String = "res://addons/gdmaim/user/ignore_tokens.txt"
var use_custom_token_as_regex : bool = false
var custom_token_regex_buffer : Array = []

var exclude_files : PackedStringArray = []
var _exclude_files : String = "":
	set(value):
		_exclude_files = value
		exclude_files.clear()
		for _str : String in value.split(";"):
			_str = _str.strip_edges()
			if _str.is_empty():
				continue
			exclude_files.append(_str)
var exclude_resources : bool = false

var space_as_tabs : int = -1:
	get:
		if space_as_tabs < 0:
			space_as_tabs = 4
			var editor : EditorSettings = EditorInterface.get_editor_settings()
			if editor:
				var value = editor.get_setting("text_editor/behavior/indent/size")
				if value is int:
					space_as_tabs = maxi(value, 1)
					
		return space_as_tabs
		
var _cfg := ConfigFile.new()
var _entries : Dictionary
var _categories : Array[Category]
var _initialized : bool = false

static var current : _Settings
var plugin = preload("plugin.gd")


func _init(make_as_global : bool) -> void:
	initialize_settings(make_as_global)
	
func is_initialized() -> bool:
	return _initialized
	
func initialize_settings(make_as_global_settings : bool = false, force_load_config : bool = false) -> void:
	if make_as_global_settings and current != self:
		current = self
	
	if _initialized and !force_load_config:
		return
	
	set_category("obfuscator", plugin.translate("Obfuscation"))
	add_entry("obfuscation_enabled", "enabled", plugin.translate("Enable Obfuscation"), plugin.translate("If false, skip obfuscation entirely, but still allow post-processing to take place."))
	add_entry("obfuscate_export_vars", "export_vars", plugin.translate("Obfuscate Export Vars"), plugin.translate("If true, obfuscate export variables.\nNote: Requires scenes and resources which modify custom export vars to be saved as '*.tscn' and '*.tres', respectively."))
	#add_entry("obfuscate_signals", "signals", plugin.translate("Obfuscate Signals"), plugin.translate("If true, obfuscate signals."))
	add_entry("shuffle_top_level", "shuffle_top_level", plugin.translate("Shuffle Top-Level Declarations"), plugin.translate("If true, shuffles all top-level declarations of variables, functions, signals, etc."))
	add_entry("inline_constants", "inline_consts", plugin.translate("Inline Constants"), plugin.translate("If true, replace constants with hardcoded values.\nNote: Only bool, int, float, Color, Vector(2/3/4)(i) and NodePath are supported.")).disabled = true
	add_entry("inline_enums", "inline_enums", plugin.translate("Inline Enums"), plugin.translate("If true, replace enums with hardcoded values.")).disabled = true
	add_entry("preprocessor_prefix", "preprocessor_prefix", plugin.translate("Preprocessor Prefix"), plugin.translate("Sets the prefix to use for preprocessor hints."))
	
	set_category("post_process", plugin.translate("Post Processing"))
	add_entry("strip_comments", "strip_comments", plugin.translate("Strip Comments"), plugin.translate("If true, remove all comments."))
	add_entry("strip_empty_lines", "strip_empty_lines", plugin.translate("Strip Empty Lines"), plugin.translate("If true, remove all empty lines."))
	add_entry("strip_extraneous_spacing", "strip_extraneous_spacing", plugin.translate("Strip Extraneous Spacing"), plugin.translate("If true, remove all irrelevant spaces and tabs."))
	add_entry("strip_editor_annotations", "strip_editor_annotations", plugin.translate("Strip Editor Annotations"), plugin.translate("If true, remove all annotations used by the editor."))
	add_entry("strip_static_typing", "strip_static_typing", plugin.translate("Strip Static Typing"), plugin.translate("If true, remove all static typing like [int, String, Objects, CustomObjects, ...] take in mind this can remove the performance benefit with the static typing practice."))
	add_entry("strip_sequential_newlines", "strip_sequential_newlines", plugin.translate("Strip Sequential New Lines"), plugin.translate("Strip New Lines Whenever Possible On Sequential Syntax"))
	add_entry("striped_static_typing_be_initialized", "striped_static_typing_be_initialized", plugin.translate("Initialize stripped typed variables"), plugin.translate("(This action is complement of: Strip Static Typing)\nIf true, uninitalized typed variables that typed have been removed will be initialized; this will be useful for developers who frequently perform operations with these uninitialized typed variables, avoiding type definition errors."))
	add_entry("strip_assert_statements", "strip_assert_statements", plugin.translate("Strip Assert Statements"), plugin.translate("Strip all assert syntax (assert is used only for editor/debug)"))
	add_entry("strip_debug_statements", "strip_debug_statements", plugin.translate("Strip Debug Statements"), plugin.translate("Strip all debug syntax defined by\n\nif OS.is_debug_build():\n\t[STRIP_CODE]"))

	add_entry("regex_filter_enabled", "regex_filter_enabled", plugin.translate("Strip Lines Matching RegEx"), plugin.translate("If true, any lines matching the regular expression will be removed from the obfuscated code."))
	add_entry("regex_filter", "regex_filter", "", plugin.translate("Enter Regular Expression"))
	add_entry("feature_filters", "feature_filters", plugin.translate("Process Feature Filters"), plugin.translate("If true, export template feature tags may be used to filter code."))
	add_entry("export_mode", "export_mode", plugin.translate("Export Mode"), plugin.translate("Sets the exported script format.\nText: easier debugging\nBinary: faster loading\nCompressed: smaller files")).set_custom_type(Entry.CustomType.OPTIONS, [plugin.translate("Text"), plugin.translate("Binary"), plugin.translate("Compressed")])
	
	set_category("id", plugin.translate("Name Generator"))
	add_entry("symbol_prefix", "prefix", plugin.translate("Prefix"), plugin.translate("Sets the prefix to use for all generated names."))
	add_entry("symbol_characters", "character_list", plugin.translate("Character List"), plugin.translate("A list of characters which the obfuscator will pick from, when generating names."))
	add_entry("symbol_target_length", "target_length", plugin.translate("Target Name Length"), plugin.translate("Sets the name length, excluding prefix, which the obfuscator tries to target when generating names."))
	add_entry("symbol_seed", "seed", plugin.translate("Seed"), plugin.translate("Sets the seed to use to generate names. A seed will always generate the same name for a given symbol.\nNote: 'Use Dynamic Seed' overrides this setting."))
	add_entry("symbol_dynamic_seed", "dynamic_seed", plugin.translate("Use Dynamic Seed"), plugin.translate("If true, generate an unique seed on every export.\nNote: Overrides 'Seed'.\nNot recommended as it might negatively affect delta updates."))
	
	set_category("source_mapping", plugin.translate("Source Mapping"))
	add_entry("source_map_path", "filepath", plugin.translate("Output Path"), plugin.translate("Source maps will get saved to this path upon export."))
	add_entry("source_map_max_files", "max_files", plugin.translate("Max Files"), plugin.translate("Sets the maximum amount of source map files allowed."))
	add_entry("source_map_compress", "compress", plugin.translate("Compress"), plugin.translate("If true, source maps will be compressed upon export."))
	add_entry("source_map_inject_name", "inject_name", plugin.translate("Inject Name"), plugin.translate("If true, upon export, injects a print statement of the associated source map's filename into the first enabled autoload. This does not affect your source code. Makes selecting the right source map very easy, when a player/user reports an error and shares their logfile."))
	
	set_category("exclude_files_category", plugin.translate("Exclusion"))
	add_entry("_exclude_files", "multi_filepath", plugin.translate("Path"), plugin.translate("Select files or folders to be excluded from obfuscation; excluded scripts will maintain compatibility with the other obfuscated scripts.")).set_custom_type(Entry.CustomType.MULTI_FILE_PATH, "")
	add_entry("exclude_resources", "resources", plugin.translate("Exclude Resources"), plugin.translate("If true, resources like PackedScenes will be ignored during scanning.\nThis is useful if you typically have a lot of embedded resources in your resources and causing problems such as freezing.\n\n(WARNING) This could cause errors if you reference scripts within your packaged scenes, such as signals or exported variables. (Source of embedded scripts are the exception)\n\nRemember that this can be solved by following the best practices recommended in the official repository."))
	add_entry("use_custom_token_ignore_file", "custom_tokens_enabled", plugin.translate("Custom Tokens File"), plugin.translate("If true, any token defined by you in\n'{0}'\nwill be ignored").format([custom_token_ignore_file_path]))
	add_entry("use_custom_token_as_regex", "custom_tokens_as_regex_enabled", plugin.translate("Custom Tokens as regex"), plugin.translate("If true, any token defined by you in\n'{0}'\nwill be read as regex setence.\n\nRequire 'Custom Tokens File' Enabled").format([custom_token_ignore_file_path]))
	
	#set_category("debug", "Debug")
	#add_entry("debug_scripts", debug_scripts", "", "")
	#add_entry("debug_resources", debug_resources", "", "")
	#add_entry("obfuscate_debug_only", "obfuscate_debug_only", "", "")
	
	deserialize()
	
	_initialized = true


func set_category(cfg_region : String, visible_name : String) -> void:
	_categories.append(Category.new(cfg_region, visible_name))


func add_entry(var_name : String, cfg_key : String, visible_name : String, tooltip : String) -> Entry:
	_entries[var_name] = Entry.new(var_name, _categories.back().cfg_region, cfg_key, visible_name, tooltip)
	_categories.back().entries.append(_entries[var_name])
	_cfg.set_value(_categories.back().cfg_region, cfg_key, get(var_name))
	return _entries[var_name]


func serialize() -> void:
	_write_entries()
	if !DirAccess.dir_exists_absolute(_get_cfg_dir()):
		DirAccess.make_dir_recursive_absolute(_get_cfg_dir())
		
	_cfg.save(_get_cfg_dir() + "/export.cfg") # portable
	
	if !DirAccess.dir_exists_absolute("res://.gdmaim"):
		DirAccess.make_dir_absolute("res://.gdmaim")
		
	if !FileAccess.file_exists("res://.gdmaim/.gdignore"):
		var file : FileAccess = FileAccess.open("res://.gdmaim/.gdignore", FileAccess.WRITE)
		if is_instance_valid(file):
			file.store_string("# gdmaim plugin settings.")
			file.close()
		
	_cfg.save("res://.gdmaim/export.cfg")


func deserialize() -> void:
	#Safe alternative settings
	if _cfg.load("res://.gdmaim/export.cfg") != OK:
		_cfg.load(_get_cfg_dir() + "/export.cfg")
	_read_entries()


func get_categories() -> Array[Category]:
	return _categories


func _write_entries() -> void:
	for entry in _entries:
		_cfg.set_value(_entries[entry].cfg_region, _entries[entry].cfg_key, get(entry))


func _read_entries() -> void:
	for entry in _entries:
		set(entry, _cfg.get_value(_entries[entry].cfg_region, _entries[entry].cfg_key, get(entry)))


func _get_cfg_dir() -> String:
	return get_script().resource_path.get_base_dir()
	
	
func get_tokens_rgx() -> Array:
	return custom_token_regex_buffer


class Category:
	var cfg_region : String
	var visible_name : String
	var entries : Array[Entry]
	
	func _init(cfg_region : String, visible_name : String) ->void:
		self.cfg_region = cfg_region
		self.visible_name = visible_name


class Entry:
	enum CustomType {
		NONE = 0,
		OPTIONS,
		MULTI_FILE_PATH
	}
	
	var var_name : String
	var cfg_region : String
	var cfg_key : String
	var visible_name : String
	var tooltip : String
	var disabled : bool = false
	var custom_type : CustomType = CustomType.NONE
	var custom_data
	
	func _init(var_name : String, cfg_region : String, cfg_key : String, visible_name : String, tooltip : String) ->void:
		self.var_name = var_name
		self.cfg_region = cfg_region
		self.cfg_key = cfg_key
		self.visible_name = visible_name
		self.tooltip = tooltip
	
	func set_custom_type(custom_type : CustomType, custom_data) -> void:
		self.custom_type = custom_type
		self.custom_data = custom_data
