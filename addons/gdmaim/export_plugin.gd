extends EditorExportPlugin


const _Settings := preload("settings.gd")
const _Logger := preload("logger.gd")
const GodotFiles := preload("godot_files.gd")
const ScriptObfuscator := preload("obfuscator/script/script_obfuscator.gd")
const ResourceObfuscator := preload("obfuscator/resource/resource_obfuscator.gd")
const SymbolTable := preload("obfuscator/symbol_table.gd")
const Tokenizer := preload("obfuscator/script/tokenizer/tokenizer.gd")
const Token := preload("obfuscator/script/tokenizer/token.gd")
const Binash = preload("util/binash.gd")

const SOURCE_MAP_EXT : String = ".gd.map"
const GODOT_CLASS_CACHE_PATH : String = "res://.godot/global_script_class_cache.cfg"
const GODOT_EXTENSION_LIST_PATH : String = "res://.godot/extension_list.cfg"

var settings : _Settings

var _enabled : bool
var _features : PackedStringArray
var _convert_text_resources_to_binary : bool
var _export_path : String
var _source_map_filename : String
var _scripts_last_modification : Dictionary
var _autoloads : Dictionary
var _class_symbols : Dictionary
var _symbols : SymbolTable
var _src_obfuscators : Dictionary
var _res_obfuscators : Dictionary
var _inject_autoload : String
var _exported_script_count : int
var _rgx : RegEx
var _godot_files : GodotFiles
var _compiler : RefCounted
var _compress_mode : bool = false
var _binash : Binash
var _aot : RefCounted = null
var _is_aot : bool = false
var _is_debug : bool = false
var _export : Callable

#region addon_path
static var _addon_path : String = "res://addons/gdmaim/"

func _get_addon_path() -> String:
	var script : Script = get_script()
	if !script:
		return _addon_path
		
	var new_path : String = script.resource_path
	if new_path.is_empty():
		return _addon_path
		
	return new_path.get_base_dir().path_join("")
#endregion

func _get_name() -> String:
	return "gdmaim"

func _initialize_third_party() -> void:
	#GDShedor
	if Engine.has_singleton(&"GDShedor"):
		for _settings in Engine.get_main_loop().get_nodes_in_group(&"GDShedor"):
			_settings.call(&"disable_export_check", true)
			
func initialize_compiler() -> void:
	_is_aot = false
	
	# TODO: Future deprecation check this again.
	if (settings.export_mode == settings.ExportMode.AOT or settings.export_mode == settings.ExportMode.AOT_COMPRESSED):
		_is_aot = ClassDB.class_exists(&"GritPiper")
		
		if !_is_aot:
			printerr("GDMaim - Editor not have AOT Compiler! Cannot compile scripts to AOT!")
	
	if (_is_aot or settings.export_mode == settings.ExportMode.BINARY or settings.export_mode == settings.ExportMode.COMPRESSED):
		if  ClassDB.class_exists(&"BytecodeCompiler"):
			_compiler = ClassDB.instantiate(&"BytecodeCompiler")
		else:
			printerr("GDMaim - Failed to locate GDBC! Cannot compile scripts to bytecode!")
		
	if settings.export_mode == settings.ExportMode.COMPRESSED or settings.export_mode == settings.ExportMode.AOT_COMPRESSED:
		print("GDMaim - Exporting scripts as compressed binary tokens.")
		_compress_mode = _compiler.COMPRESSED
	else:
		print("GDMaim - Exporting scripts as binary tokens.")
		_compress_mode = _compiler.UNCOMPRESSED
		
			
func _export_begin(features : PackedStringArray, is_debug : bool, path : String, flags : int) -> void:
	_features = features
	_export_path = path
	_source_map_filename = _export_path.get_file().get_basename() + Time.get_datetime_string_from_system().replace(":", ".") + ".gd.map"
	_exported_script_count = 0
	_is_debug = is_debug
	
	if !is_instance_valid(settings):
		push_error("Not settings defined!\nObfuscation not executed for [{0}]".format([_export_path]))
		return
		
	settings.initialize_settings(true)
	_enabled = !features.has("no_gdmaim") and settings.obfuscation_enabled # Discrepancy with the objective of this variable in the setting.
	
	_initialize_third_party()
	
	if !_enabled:
		return
		
	# Get current addon folder
	_addon_path = _get_addon_path()
	
	_convert_text_resources_to_binary = ProjectSettings.get_setting("editor/export/convert_text_resources_to_binary", false)
	if _convert_text_resources_to_binary:
		#push_warning("GDMaim: The project setting 'editor/export/convert_text_resources_to_binary' being enabled might significantly affect the time it takes to export")
		#_build_data_path(get_script().resource_path.get_base_dir() + "/cache")
		push_warning("GDMaim: The project setting 'editor/export/convert_text_resources_to_binary' is enabled, but will be ignored during export.")
	
	if settings.symbol_seed == 0 and !settings.symbol_dynamic_seed:
		push_warning("GDMaim - The ID generation seed is still set to the default value of 0. Please choose another one.")
	
	var scripts : PackedStringArray = _get_files("res://", ".gd")
	
	_godot_files = GodotFiles.new()
	_autoloads.clear()
	_src_obfuscators.clear()
	_res_obfuscators.clear()
	
	_symbols = SymbolTable.new(settings)

	_binash = Binash.new(path)
	_export = _do_file
	
	_inject_autoload = ""
	if settings.source_map_inject_name:
		var cfg : ConfigFile = ConfigFile.new()
		cfg.load("res://project.godot")
		
		for autoload : String in (cfg.get_section_keys("autoload") if cfg.has_section("autoload") else []):
			var full_autoload_name: Variant = cfg.get_value("autoload", autoload, "")
			
			if full_autoload_name is String:
				full_autoload_name = full_autoload_name.replace("*", "")
				
				if full_autoload_name.begins_with("uid://"):
					full_autoload_name = ResourceUID.uid_to_path(full_autoload_name)
				
				if !_inject_autoload and full_autoload_name.ends_with(".gd"):				
					_inject_autoload = full_autoload_name
				
				_autoloads[full_autoload_name] = autoload	
				
			## Legacy: This part should be handle by another way, can be change in future version.
			_symbols.lock_symbol_name(autoload)
			
		if !_inject_autoload:
			push_warning("GDMaim - No valid autoload found! GDMaim will not be able to print the source map filename to the console on the exported build.")
	
	# Gather built-in variant and global symbols
	var builtins : Script = preload("builtins.gd")
	for global in builtins.GLOBALS:
		_symbols.lock_symbol_name(global)
	for variant in builtins.VARIANTS:
		if variant.has("class"):
			_symbols.lock_symbol_name(variant["class"])
		for signal_ in variant.get("signals", []):
			_symbols.lock_symbol_name(signal_)
		for constant_ in variant.get("constants", []):
			_symbols.lock_symbol_name(constant_)
		for var_ in variant.get("properties", []):
			_symbols.lock_symbol_name(var_)
		for func_ in variant.get("methods", []):
			_symbols.lock_symbol_name(func_)
			
	settings.custom_token_regex_buffer.clear()
	if settings.use_custom_token_ignore_file:
		var file : String = settings.custom_token_ignore_file_path
		if FileAccess.file_exists(file):
			var packed : PackedStringArray = FileAccess.get_file_as_string(file).split("\n") 
			
			if settings.use_custom_token_as_regex:				
				for smb in packed:
					smb = smb.strip_edges()
					if smb.is_empty() or smb.begins_with("#"):
						continue
						
					var rgx : RegEx = RegEx.create_from_string(smb, false)
					
					if rgx.is_valid():
						settings.custom_token_regex_buffer.append(rgx)
					else:
						printerr("An invalid regex sentence of {0} in custom token file".format([smb]))
			else:			
				for smb in packed:
					smb = smb.strip_edges()
					if smb.is_empty() or smb.begins_with("#"):
						continue
					_symbols.lock_symbol_name(smb)
	
	# Gather built-in class symbols
	for class_ in ClassDB.get_class_list():
		for symbol in _get_class_symbols(class_):
			_symbols.lock_symbol_name(symbol)
	
	# Parse scripts and gather their symbols, skipping those the preset never exports
	var excluded : PackedStringArray = get_export_preset().get_exclude_filter().split(",", false)
	for paths in [scripts, _get_files("res://", ".tscn"), _get_files("res://", ".scn")]:
		for script_path in paths:
			if !_is_excluded(script_path, excluded):
				_parse_script(script_path)
	
	# GDShedor
	if Engine.has_singleton(&"GDShedor"):
		for _settings in Engine.get_main_loop().get_nodes_in_group(&"GDShedor"):
			var packed : PackedStringArray = _settings.call(&"get_custom_locked")
			var data : Dictionary = _settings.call(&"get_custom_names")
			
			for smb in packed:
				smb = smb.strip_edges()
				if smb.is_empty() or smb.begins_with("#"):
					continue
					
				_symbols.lock_symbol_name(smb)
				
			for k : StringName in data.keys():
				var symb : SymbolTable.Symbol = _symbols.create_global_symbol(k)
				var key : StringName = data[k]
				_symbols.lock_symbol_name(key)
				
				_symbols.rename_symbol(symb, key)
				
				
	_symbols.resolve_symbol_paths()
	
	#if settings.obfuscation_enabled: #settings.obfuscation_enabled # Discrepancy with the objective of this variable in the setting.
		# JUMP 127
	_symbols.obfuscate_symbols()
	
	# Initialize gdbc/aot if necessary
	initialize_compiler()
	
	if !_compiler and !_is_aot:
		print("GDMaim - Exporting scripts as plain text.")
	
	# Remove gdbc from extension list
	var extension_list_src := FileAccess.get_file_as_string(GODOT_EXTENSION_LIST_PATH)
	var extension_list : String
	for line in extension_list_src.split("\n", false):
		if not line.ends_with("gdbc.gdextension"):
			extension_list += line + "\n"
	_godot_files.edit(GODOT_EXTENSION_LIST_PATH, extension_list_src.to_utf8_buffer(), extension_list.to_utf8_buffer())
	
	# Modify class cache
	var class_cache := ConfigFile.new()
	var class_cache_src : PackedByteArray = FileAccess.get_file_as_bytes(GODOT_CLASS_CACHE_PATH)
	class_cache.parse(class_cache_src.get_string_from_utf8())
	var classes : Array[Dictionary] = []
	classes.assign(class_cache.get_value("", "list"))
	for class_data : Dictionary in classes:
		if _class_symbols.has(class_data.class):
			class_data.class = StringName(_class_symbols[class_data.class].get_name())
		if _class_symbols.has(class_data.base):
			class_data.base = StringName(_class_symbols[class_data.base].get_name())
	class_cache.set_value("", "list", classes)
	_godot_files.edit(GODOT_CLASS_CACHE_PATH, class_cache_src, class_cache.encode_to_text().to_utf8_buffer())
	
	# Apply changes made to Godot's internal export files
	_godot_files.flush()
	
		
func _export_aot() -> void:
	if !ClassDB.class_exists(&"GritPiper"):
		printerr("[ERROR] This editor not have AOT, use custom Editor with AOT compiled for use AOT compilation!\nThis project can not be compile with AOT.")
		return
	
	## USERS
	const TMP : String = "res://addons/gdmaim/tmp/"
	var DEBUG : bool = false
	var files_selecteds : PackedStringArray = []
	
	if FileAccess.file_exists("res://addons/gdmaim/user/aot_files.txt"):
		for f : String in FileAccess.get_file_as_string("res://addons/gdmaim/user/aot_files.txt").split("\n", true):
			var _f : String = f.strip_edges()
			if _f.is_empty():
				continue
			files_selecteds.append(TMP.path_join(_f.replace("res://", "")))
	
	_aot = load(get_script().resource_path.path_join("../util/aot.gd")).new()
	
	var args : Dictionary = {}
	var build : String = ""
	
	var data : Array = []
	for x : String in _src_obfuscators.keys():
		var source : String = _obfuscate_script(x)
		if source.is_empty():
			continue
			
		data.append([x, source])
		
	const GD_4_5 : bool = true
	
	if GD_4_5:
		if DirAccess.make_dir_recursive_absolute(TMP) != OK:
			printerr("[AOT] Error on trying create temp file!")
			return
			
		var rc : RegEx = RegEx.create_from_string(r"^[\s\n\t]*class_name[\s\n\t]+([a-zA-Z_][a-zA-Z0-9_]*)")
		var re : RegEx = RegEx.create_from_string(r"^[\s\n\t]*extends[\s\n\t]+([a-zA-Z_][a-zA-Z0-9_./\"]+)")
		
		var tree : Dictionary = {}
		var files : Dictionary = {}
		
		for arr : Array in data:
			var p : String = arr[0]	
			var s : String = arr[1]
			
			var crm : RegExMatch = rc.search(s)
			if !crm:
				continue
				
			var erm : RegExMatch = re.search(s)
			
			var c : String = crm.get_string(1)
			var e : String = ""
			var t : String = TMP.path_join(p.trim_prefix("res://"))
			
			if erm:
				e = erm.get_string(1)
			
			if !c.is_empty():
				if DirAccess.make_dir_recursive_absolute(t.get_base_dir()) == OK:
					var fs : FileAccess = FileAccess.open(t,FileAccess.WRITE)
					
					if !fs:
						printerr("[AOT] Error on compile whe trying handle {0} from {1}".format([c, t]))
						return
					
					if !e.is_empty():
						fs.store_string("class_name {0} extends {1}\npass".format([t, e]))
					else:
						fs.store_string("class_name {0}\npass".format([t]))
						
					fs.close()
					files[c] = t
					tree[c] = e
				else:
					printerr("[AOT] Error on create folder ", t.get_base_dir())
					return
					
		var sort : PackedStringArray = _aot.call(&"sort", tree)
		var rs : EditorFileSystem = EditorInterface.get_resource_filesystem()
		
		while rs.is_scanning():
			continue
			
		if !rs.is_scanning():
			rs.scan()
		
		for f : String in sort:
			if files.has(f):
				rs.update_file(files[f])
			
		for arr : Array in data:
			var p : String = arr[0]	
			var s : String = arr[1]
			
			var t : String = TMP.path_join(p.trim_prefix("res://"))
			if DirAccess.make_dir_recursive_absolute(t.get_base_dir()) == OK:
				var fs : FileAccess = FileAccess.open(t,FileAccess.WRITE)
				fs.store_string(s)
				fs.close()
				
				arr[0] = t
				rs.update_file(t)
						
			else:
				printerr("[AOT] Error on create folder ", t.get_base_dir())
				return
				
				
		while rs.is_scanning():
			continue
			
		
	var piper : RefCounted = ClassDB.instantiate(&"GritPiper")
	
	var ed : EditorExportPreset = get_export_preset()
	var strip : Variant = get_option("grit/strip_scripts")
	var compression : int = EditorExportPreset.ScriptExportMode.MODE_SCRIPT_BINARY_TOKENS
	
	if !(strip is bool):
		strip = false
		
	if false == strip:
		strip = settings.strip_aot_references
	
	if _compress_mode == true:
		compression = EditorExportPreset.ScriptExportMode.MODE_SCRIPT_BINARY_TOKENS_COMPRESSED
	
	DirAccess.make_dir_recursive_absolute(_aot.get(&"_GEN"))
		
	piper.set_exporter(add_file)
	
	if files_selecteds.size() > 0:
		var fltr : Array = []
		
		for d : Array in data:
			if files_selecteds.has(d[0]):
				fltr.append(d)
	
		piper.compile(_aot.get(&"_GEN"), fltr, compression, strip, _is_debug)
	else:
		piper.compile(_aot.get(&"_GEN"), data, compression, strip, _is_debug)
	
	for x : String in _src_obfuscators.keys():
		var src : String = piper.get_source(x)
		if src.is_empty():
			continue
		_src_obfuscators[x].generated_code = src
	
	_aot.call(&"wizard", {"debug" : DEBUG, "build_template" : true})
	build = _aot.call(&"get_build")
	
	if build.is_empty() or !FileAccess.file_exists(build):
		printerr("An error ocurred when trying compile with AOT, check errors!")
		return
		
	var origin : String = ProjectSettings.globalize_path(_export_path)
	
	if _aot.call(&"is_equal", origin, build):
		DirAccess.remove_absolute(origin)
	
	if DirAccess.copy_absolute(build, origin) != OK:
		printerr("Error on trying move builded export!")
		
	var ext : String = "." + build.get_extension()
	build = str(build.trim_suffix(ext), ".console", ext)
	
	if FileAccess.file_exists(ext):
		origin = str(origin.trim_suffix(ext), ".console", ext)
		if FileAccess.file_exists(origin):
			DirAccess.remove_absolute(origin)
		DirAccess.copy_absolute(build, origin)
		
	#_aot.call(&"clear_folder", TMP)
	
	var fs : EditorFileSystem = EditorInterface.get_resource_filesystem()
	if is_instance_valid(fs):
		while fs.is_scanning():
			continue
			
		if !fs.is_scanning():
			fs.scan()
	
	
			
func _do_file(path : String, type : String, features : PackedStringArray) -> void:
	if !_enabled:
		return
	
	if _is_aot:
		_export_aot()
		
	_export = export_file
	_export.call(path, type, features)
	
	
func _export_end() -> void:
	if !_enabled:
		return
	
	if _exported_script_count == 0:
		push_error('GDMaim - No scripts have been exported! Please set the export mode of scripts to "Text" in the current export template.')
		return
	
	_write_file_str(get_script().resource_path.get_base_dir() + "/.gitignore", "cache/\nsource_maps/\nbackup/")
	
	_build_data_path(settings.source_map_path)
	var files : PackedStringArray
	for filepath in DirAccess.get_files_at(settings.source_map_path):
		if filepath.begins_with(_export_path.get_file().get_basename()) and filepath.length() == _source_map_filename.length():
			files.append(filepath)
	files.sort()
	files.reverse()
	for i in range(files.size() - 1, maxi(-1, settings.source_map_max_files - 2), -1):
		DirAccess.remove_absolute(settings.source_map_path + "/" + files[i])
	
	var source_map : Dictionary = {
		"version": "2.0",
		"symbols": { "source": {}, "export": {}, },
		"scripts": {},
		"resources": {},
	}
	for symbol : SymbolTable.Symbol in _symbols._global_symbols.values() + _symbols._local_symbols:
		source_map["symbols"]["source"][symbol.get_source_name()] = symbol.get_name()
		source_map["symbols"]["export"][symbol.get_name()] = symbol.get_source_name()
	for path in _src_obfuscators:
		var obfuscator : ScriptObfuscator = _src_obfuscators[path]
		var mappings : Array[Dictionary] = obfuscator.generate_line_mappings()
		var data : Dictionary = {
			"source_code": obfuscator.source_code,
			"export_code": obfuscator.generated_code,
			"source_mappings": mappings[0],
			"export_mappings": mappings[1],
			"log": _Logger.get_log(obfuscator),
		}
		source_map["scripts"][obfuscator.path] = data
	for path in _res_obfuscators:
		var obfuscator : ResourceObfuscator = _res_obfuscators[path]
		var data : Dictionary = {
			"source_code": obfuscator.get_source_data(),
			"export_code": obfuscator.get_data(),
			"log": _Logger.get_log(obfuscator),
		}
		source_map["resources"][obfuscator.path] = data
	var full_source_map_path : String = settings.source_map_path + "/" + _source_map_filename
	var file := FileAccess.open(full_source_map_path, FileAccess.WRITE)
	if file:
		var data : PackedByteArray = JSON.stringify(source_map, "\t").to_utf8_buffer()
		if settings.source_map_compress:
			file.store_8(FileAccess.COMPRESSION_GZIP)
			file.store_64(data.size())
			file.store_buffer(data.compress(FileAccess.COMPRESSION_GZIP))
		else:
			file.store_8(255)
			file.store_buffer(data)
		file.close()
		print("GDMaim - A source map has been saved to '" + full_source_map_path + "'")
	else:
		push_warning("GDMaim - Failed to write source map to '" + full_source_map_path + "'!")
	
	# Revert temporary changes made to Godot files
	_godot_files.restore()
	
	_autoloads.clear()
	_symbols = null
	_src_obfuscators.clear()
	_res_obfuscators.clear()
	_Logger.clear_all()
	_binash = null
	_compiler = null
	
	if is_instance_valid(settings):
		settings.custom_token_regex_buffer.clear()

	if !_export_path.is_empty():
		Engine.get_main_loop().create_timer(3.0).timeout.connect(_clean_libs.bind(_export_path))

	if is_instance_valid(_aot):
		_aot.call(&"clear_folder", "res://addons/gdmaim/tmp/")
		_aot = null
		
		var fs : EditorFileSystem = EditorInterface.get_resource_filesystem()
		if is_instance_valid(fs) and !fs.is_scanning():
			fs.scan()


func _clean_libs(target_path : String) -> void:
	if target_path.is_empty():
		return
		
	const LIBS_NAME : PackedStringArray = ["libgdbc", "gdbc", "gdshedor"]
	const EXTENSION : PackedStringArray = ["dll", "a", "wasm", "dylib", "so"]
		
	var sweet_msg : bool = true
	var dir : String = target_path.get_base_dir()
	
	if DirAccess.dir_exists_absolute(dir):
		var da : DirAccess = DirAccess.open(dir)
		if da:
			da.list_dir_begin()
			var file_name : String = da.get_next()
			var queue : PackedStringArray = []
			
			while file_name != "":
				if !da.current_is_dir():
					var _file_name : String = file_name.to_lower()
					var vstart : String = _file_name.get_slice(".", 0)
					var vend : String = _file_name.get_extension()
					
					if vstart in LIBS_NAME and vend in EXTENSION:
						queue.append(file_name)
						
				file_name = da.get_next()
			
			var msg : String = ""
			for q : String in queue:
				var target : String = dir.path_join(q)
				DirAccess.remove_absolute(target)
				
				if sweet_msg:
					msg += "\n\t{0}".format([target])
			
			if sweet_msg and !msg.is_empty():
				print("[GDMaim] internal lib file/s cleaned",msg)


func _export_file(path : String, type : String, features : PackedStringArray) -> void:
	_export.call(path, type, features)

func export_file(path : String, type : String, features : PackedStringArray) -> void:
	if !_enabled:
		return
		
	if path.begins_with(_addon_path):
		skip()
		return
	
	var ext : String = path.get_extension()
	if ext == "csv":
		skip() #HACK
	elif ext == "ico":
		skip() #HACK
		add_file(path, FileAccess.get_file_as_bytes(path), true) #HACK
	elif ext == "tres" or ext == "tscn":
		if settings.obfuscate_export_vars or ext == "tscn" or _src_obfuscators.has(str(path,":",0)):
			var data : String = _obfuscate_resource(path, FileAccess.get_file_as_string(path))
			
			skip()
			
			if settings.export_mode != settings.ExportMode.TEXT:
				var bytes : PackedByteArray = _binash.get_bytes_from_text(data, ext, settings.export_mode == settings.ExportMode.COMPRESSED, path)
				
				if bytes.size() > 0:
					add_file(path.trim_suffix(ext) + ext.trim_prefix("t"), bytes, true)
					return
					
				printerr("[GDMaim] convertion error for: ", path)
			
			add_file(path, data.to_utf8_buffer(), false)
			
	elif ext == "res" or ext == "scn":
		if settings.obfuscate_export_vars or ext == "scn" or _src_obfuscators.has(str(path,":",0)):
			var data : String = _binash.get_text(path)
			
			if !data.is_empty():
				data = _obfuscate_resource(path, data)
				skip()
				
				if settings.export_mode != settings.ExportMode.TEXT:
					
					var bytes : PackedByteArray = _binash.get_bytes_from_text(data, "t" + ext, settings.export_mode == settings.ExportMode.COMPRESSED, path)
					
					if bytes.size() > 0:
						add_file(path, bytes, false)
						return
						
					printerr("[GDMaim] convertion error file: ", path)
					
				add_file(path.trim_suffix(ext) + "t" + ext, data.to_utf8_buffer(), true)
				return
				
			printerr("[GDMaim] error on read file: ", path)
				
	elif ext == "gd":
		var code : String = _obfuscate_script(path)
		var bytes : PackedByteArray
		if _compiler:
			path += "c" # convert .gd to .gdc
			if _compress_mode:
				bytes = _compiler.compile_from_string(code, _compiler.COMPRESSED)
			else:
				bytes = _compiler.compile_from_string(code, _compiler.UNCOMPRESSED)
		else:
			bytes = code.to_utf8_buffer()
		skip()
		add_file(path, bytes, _compiler != null)
		_exported_script_count += 1

	else:
		var data : String = strip(path)
		if data.is_empty():
			return
		skip()
		add_file(path, data.to_utf8_buffer(), false)


# Files the preset's exclude filter keeps out of the export, matched as Godot matches them.
static func _is_excluded(path : String, filters : PackedStringArray) -> bool:
	var relative : String = path.trim_prefix("res://")
	for filter in filters:
		filter = filter.strip_edges()
		if path.matchn(filter) or relative.matchn(filter):
			return true
	return false


func _get_class_symbols(class_ : String) -> PackedStringArray:
	const setget : PackedStringArray = ["set_", "get_"]
	var symbols : PackedStringArray
	
	symbols.append(class_)
	
	for signal_ in ClassDB.class_get_signal_list(class_, true):
		symbols.append(signal_.name)
	
	for const_ in ClassDB.class_get_integer_constant_list(class_, true):
		symbols.append(const_)
	
	for enum_ in ClassDB.class_get_enum_list(class_, true):
		symbols.append(enum_)
		for key_ in ClassDB.class_get_enum_constants(class_, enum_, true):
			symbols.append(key_)
	
	for var_ in ClassDB.class_get_property_list(class_, true):
		const EXCLUDE_USAGES : PackedInt32Array = [64]
		if !EXCLUDE_USAGES.has(var_.usage):
			symbols.append(var_.name)
	
	for func_ in ClassDB.class_get_method_list(class_, true):
		symbols.append(func_.name)
		
		for x : String in setget:
			var ns : String = func_.name.trim_prefix(x)
			if ns != func_.name:
				symbols.append(ns)
				break
	
	return symbols


func _parse_script(path : String) -> void:
	var source_code : String
	var as_embedded : bool = false
	if path.ends_with(".gd"):
		source_code = str(FileAccess.get_file_as_string(path).strip_edges(), "\n")
		
	elif path.ends_with(".tscn") or path.ends_with(".scn"):		
		#SOURCE
		var source_codes : Array[String] = []
		var data : String = ""
		
		if null == _rgx:
			_rgx = RegEx.create_from_string('(?m)script\\/source\\s*=\\s*"((?:\\\\.|[^"\\\\])*)\n"')
			
		if path.ends_with(".scn"):
			data = _binash.get_text(path)
		else:
			var file : FileAccess = FileAccess.open(path, FileAccess.READ)
			data = file.get_as_text()
			file.close()
			
		var r_matchs : Array[RegExMatch] = _rgx.search_all(data)
		if r_matchs.size() > 0:
			for r_match : RegExMatch in r_matchs:
				if null != r_match and r_match.strings.size() > 1:
					source_codes.append(r_match.strings[1].replace("\\\"", "\""))
		
		as_embedded = source_codes.size() > 0
		for x : int in range(source_codes.size()):
			var _source_code : String = source_codes[x]
			var embedded_path : String = str(path,":",x)
			var obfuscator := ScriptObfuscator.new(embedded_path)
			_src_obfuscators[embedded_path] = obfuscator
			_source_code = str(_source_code.strip_edges(), "\n")


			_Logger.swap(obfuscator)
			_Logger.clear()
			_Logger.write("Export log for '" + embedded_path + "'\n")
			_Logger.write("---------- " + " Parsing script embedded " + embedded_path + " ----------")

			var symbol : SymbolTable.Symbol = null
			for sc_path : String in [embedded_path, path]:
				if _autoloads.has(sc_path):
					symbol = _symbols.create_global_symbol(_autoloads[sc_path])
					break
			
			obfuscator.parse(_source_code, _symbols, symbol)
			obfuscator.check_exclusion_source(path, _source_code)

			_Logger.write("\nAbstract Syntax Tree\n" + obfuscator._ast.print_tree(-1))

			_Logger.write("\n---------- " + " Resolving symbols " + embedded_path + " ----------\n")
		return
			
	if source_code.is_empty():return
	var obfuscator := ScriptObfuscator.new(path)
	_src_obfuscators[path] = obfuscator
	
	_Logger.swap(obfuscator)
	_Logger.clear()
	_Logger.write("Export log for '" + path + "'\n")
	_Logger.write("---------- " + " Parsing script " + path + " ----------")
	
	obfuscator.parse(source_code, _symbols, _symbols.create_global_symbol(_autoloads[path]) if _autoloads.has(path) else null)
	obfuscator.check_exclusion_source(path, source_code)
	
	if obfuscator.get_class_symbol():
		_class_symbols[obfuscator.get_class_symbol().to_string()] = obfuscator.get_class_symbol()
	
	_Logger.write("\nAbstract Syntax Tree\n" + obfuscator._ast.print_tree(-1))
	
	_Logger.write("\n---------- " + " Resolving symbols " + path + " ----------\n")


func _obfuscate_script(path : String) -> String:
	var obfuscator : ScriptObfuscator = _src_obfuscators[path]
	
	if !obfuscator.generated_code.is_empty():
		return obfuscator.generated_code
	
	_Logger.swap(obfuscator)
	_Logger.write("\n---------- " + " Obfuscating script " + path + " ----------")
	
	obfuscator.run(_features)
	
	# Inject startup code into the first autoload
	if path == _inject_autoload:
		var injection_code : String = 'print("GDMaim - Source map \'' + _source_map_filename + '\'\\n");'
		var did_inject : bool = false
		
		var found_func : bool = false
		for line in obfuscator.tokenizer.get_output_lines():
			for i in line.tokens.size():
				var token : Token = line.tokens[i]
				if token.get_value() == "_enter_tree":
					found_func = true
					break
				if found_func and token.type == Token.Type.INDENTATION:
					line.insert_token(i + 1, Token.new(Token.Type.LITERAL, injection_code, -1, -1))
					did_inject = true
					break
			if did_inject:
				break
		
		if !did_inject:
			obfuscator.tokenizer.insert_output_line(obfuscator.tokenizer.get_output_lines().size(), Tokenizer.Line.new([Token.new(Token.Type.LITERAL, 'func _enter_tree() -> void:\n\t' + injection_code, -1, -1)]))
	
	return obfuscator.generate_source_code()


func _obfuscate_resource(path : String, source_data : String) -> String:
	var obfuscator := ResourceObfuscator.new(path)
	_res_obfuscators[path] = obfuscator
	
	var codes : Array[String] = []
	var index : int = 0
	var embedded_path : String = str(path, ":", index)
	while _src_obfuscators.has(embedded_path):
		codes.append(_obfuscate_script(embedded_path))
		_src_obfuscators.erase(embedded_path) #Resource map consumed
		index += 1
		embedded_path = str(path, ":", index)
	
	_Logger.swap(obfuscator)
	_Logger.write("---------- " + " Obfuscating resource " + path + " ----------\n")
	
	obfuscator.run(source_data, _symbols)
	
	var data : String = obfuscator.get_data()
	if codes.size() > 0:
		for code : String in codes:
			data = _rgx.sub(data, str("[__SRC__] = \"",code.replace("\"", "\\\"").replace("$", "[__CNT__]").strip_edges(),"\n\""))

	obfuscator.set_data(data.replace("[__SRC__]", "script/source").replace("[__CNT__]", "$"))
	return obfuscator.get_data()


static func _multi_split(source : String, delimeters : String) -> PackedStringArray:
	var splits := PackedStringArray()
	
	var i : int = 0
	var last : int = 0
	while i < source.length():
		for d in delimeters:
			if source[i] == d:
				var split : String = source.substr(last, i - last)
				if split:
					splits.append(split)
				last = i + 1
				break
		i += 1
	
	if last < i:
		splits.append(source.substr(last, i - last))
	
	return splits


static func _get_files(path : String, ext : String) -> PackedStringArray:
	var files : PackedStringArray
	var dirs : Array[String] = [path]
	var addon_path : String = _addon_path.trim_suffix("/")
	while dirs:
		var dir : String = dirs.pop_front()
		for sub_dir in DirAccess.get_directories_at(dir):
			if !sub_dir.begins_with("."):
				var new_dir : String = dir.path_join(sub_dir)
				if FileAccess.file_exists(new_dir.path_join(".gdignore")):
					continue
				elif new_dir.begins_with(addon_path):
					if new_dir.trim_suffix("/") == addon_path:
						continue
				dirs.append(new_dir)
		for file in DirAccess.get_files_at(dir):
			if file.replace(".remap", "").ends_with(ext):
				files.append(dir.path_join(file))
	files.sort()
	
	return files


static func _write_file_str(path : String, text : String) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file:
		file.store_string(text)
		file.close()
		return true
	return false


static func _build_data_path(path : String) -> void:
	if !DirAccess.dir_exists_absolute(path):
		DirAccess.make_dir_recursive_absolute(path)
	_write_file_str(path + "/.gdignore", "")


func strip(path : String) -> String:
	var out : String = ""
	
	var resources : PackedStringArray = ResourceObfuscator.Resources
	if FileAccess.file_exists(path) and path.get_extension().begins_with(resources[resources.size() - 1]):
		if Engine.has_singleton(&"GDShedor"):
			for _settings in Engine.get_main_loop().get_nodes_in_group(&"GDShedor"):
				if _settings.has_method(&"set_buffer"):
					var instance : Object = Engine.get_singleton(&"GDShedor")
					var data : String = FileAccess.get_file_as_string(path)
					instance.notification(3164312)
					_settings.call(&"set_buffer", data)
					instance.notification(2162314)
					out = instance.get_data()
					
					var err : Variant = instance.call(&"get_error")
					if err is int:
						if err == OK:
							print("[GDShedor] Export OK {0}".format([path]))
						else:
							out = ""
							printerr("[GDShedor] Export Error Code {0} : {1} ".format([err, path]))
					break
	
		elif _Settings.current.strip_comments:
			var data : String = FileAccess.get_file_as_string(path)
			var idx : int = 0
			for x : RegExMatch in ResourceObfuscator.c_strip.search_all(data):
				out += data.substr(idx, x.get_start() - idx)

				if not x.get_string(1).is_empty():
					out += x.get_string(1)
				
				idx = x.get_end()

			if idx < data.length():
				out += data.substr(idx, -1)
				
	return out

static func _generate_uuid(path : String) -> String:
	var bytes : PackedByteArray
	var idx : int = 0
	for i in 16: # I have no idea how well this actually works
		var byte : int = hash(idx) % 256
		for j in int(ceil(path.length() / 4)):
			byte = (byte + path.unicode_at(idx)) % 256
			idx = posmod(idx + 1, path.length())
		bytes.append(byte)
	bytes[6] = (bytes[6] & 0x0f) | 0x40
	bytes[8] = (bytes[8] & 0x3f) | 0x80
	return "%02x%02x%02x%02x-%02x%02x-%02x%02x-%02x%02x-%02x%02x%02x%02x%02x%02x" % (bytes as Array)
	
