@tool
extends EditorPlugin


const GodotFiles := preload("godot_files.gd")
const _Settings := preload("settings.gd")

var plugin_path : String = get_script().resource_path.get_base_dir()
var translation_domain := TranslationServer.get_or_add_domain("addons/gdmaim")
var settings : _Settings
var script_processor : EditorExportPlugin
var dock : Control
var source_map_viewer : Window

var _cfg_hash : String = ""

func get_settings() -> _Settings:
	return settings

func _is_current_language(editor_lang : String, file_lang : String) -> bool:
	# Compare with editor aviable settings.
	if file_lang.begins_with("zh_"):
		if file_lang == "zh_cn" or file_lang == "zh_sg":
			return editor_lang == "zh_hans" or editor_lang == file_lang
		elif editor_lang == "zh_hant":
			return true
				
	return editor_lang == file_lang

func _init() -> void:
	var editor_lang : String = EditorInterface.get_editor_language().to_lower()
	
	# Add translations
	var l10n_dir_path : String = plugin_path.path_join("ui/l10n/")
	for language_file in ResourceLoader.list_directory(l10n_dir_path):
		if !language_file.ends_with(".translation"):
			continue
			
		var file_lang : String = language_file.get_slice(".", 1).to_lower()
		if !_is_current_language(editor_lang, file_lang):
			continue
			
		var translation := load(l10n_dir_path + language_file) as Translation
		
		if translation == null:
			continue
			
		translation_domain.add_translation(translation)


# Called when entering scene tree
func _enter_tree() -> void:
	name = "GDMaim"
	
	GodotFiles.check_backups()
	
	settings = _Settings.new(true)
	
	var res : Resource = preload("export_plugin.gd")
	script_processor = res.new()
	script_processor.settings = settings
	add_export_plugin(script_processor)
	
	var _DOCK_SLOT_LEFT_BR : int = 3 #DOCK_SLOT_LEFT_BR
	if has_method(&"add_dock"):
		dock = load(res.resource_path.get_base_dir().path_join("ui/dock/dock.tscn")).instantiate()
		dock.settings = settings
		dock.source_map_viewer_requested.connect(_open_source_map_viewer)
		dock.set(&"default_slot", _DOCK_SLOT_LEFT_BR)
		call(&"add_dock", dock)
	else:
		dock = load(res.resource_path.get_base_dir().path_join("ui/dock/backward/dock.tscn")).instantiate()
		dock.settings = settings
		dock.source_map_viewer_requested.connect(_open_source_map_viewer)
		call(&"add_control_to_dock", _DOCK_SLOT_LEFT_BR, dock)

	_setup()
	
	# GDShedor
	if Engine.has_singleton(&"GDShedor"):
		for _settings in Engine.get_main_loop().get_nodes_in_group(&"GDShedor"):
			_settings.call(&"disable_export_check", true)

# Called when exiting scene tree
func _exit_tree() -> void:
	remove_export_plugin(script_processor)
	
	if is_instance_valid(dock):
		dock._write_cfg(true)
		
		for x : StringName in [&"remove_dock", &"remove_control_from_docks"]:
			if has_method(x):
				call(x, dock)
				break
				
		dock.queue_free()
	
	if is_instance_valid(source_map_viewer) and !source_map_viewer.is_queued_for_deletion():
		source_map_viewer.queue_free()
		
	_check_settings()
	
	# GDShedor
	if Engine.has_singleton(&"GDShedor"):
		for _settings in Engine.get_main_loop().get_nodes_in_group(&"GDShedor"):
			_settings.call(&"disable_export_check", false)

	if is_instance_valid(translation_domain):
		translation_domain.clear()
		TranslationServer.remove_domain("addons/gdmaim")

# Opens the source map viewer
func _open_source_map_viewer() -> void:
	if !is_instance_valid(source_map_viewer):
		source_map_viewer = preload("ui/source_map_viewer/source_map_viewer.tscn").instantiate()
		source_map_viewer._as_plugin = true
		source_map_viewer.hide()
		source_map_viewer.set_tool(self)
		
		get_editor_interface().get_base_control().add_child(source_map_viewer)
	
	if source_map_viewer.visible:
		source_map_viewer.hide()
	else:
		source_map_viewer.popup_centered_clamped(source_map_viewer.size, 0.95)


# Pre-validations
func _setup() -> void:
	var file : String = settings.custom_token_ignore_file_path
		
	if !file.is_empty():
		var base : String = file.get_base_dir()
		
		if !DirAccess.dir_exists_absolute(base):
			DirAccess.make_dir_recursive_absolute(base)
			
		if !FileAccess.file_exists(file):
			var fs : FileAccess = FileAccess.open(file, FileAccess.WRITE)
			if is_instance_valid(fs):
				fs.store_string("# Here place you custom tokens, must be a list of tokens.\n# For example check the readme in 'https://github.com/cherriesandmochi/gdmaim' <3")
				fs.close()
				
	_check_settings()
	
	
func _check_settings() -> void:
	var expath : String = "res://export_presets.cfg"
	
	if !FileAccess.file_exists(expath):
		return
	
	var md5 : String = FileAccess.get_md5(expath)
	if md5 != _cfg_hash:
		if _export_init():
			var res : EditorFileSystem = get_editor_interface().get_resource_filesystem()
			res.update_file(expath)
			res.scan.call_deferred()
			md5 = FileAccess.get_md5(expath)
		_cfg_hash = md5


func _export_init() -> bool:
	var path : String = "res://export_presets.cfg"
	if !FileAccess.file_exists(path):
		return false
		
	var excl : String= "exclude_filter"
	var plug : String = get_script().resource_path
	
	if !plug.begins_with("res://"):
		false
		
	plug = plug.get_base_dir().path_join("*")
	
	var config : ConfigFile = ConfigFile.new()
	var err : int = config.load(path)
	var dirty : bool = false
	
	if err == OK:
		for sector : String in config.get_sections():
			if not sector.begins_with("preset.") or sector.ends_with(".options"):
				if config.has_section_key(sector, excl):
					config.erase_section_key(sector, excl)
					dirty = true
				continue
			var filters : String = config.get_value(sector, excl, "")
			if plug in filters:
				continue
			if !filters.is_empty():
				filters += ","
			filters += plug
			config.set_value(sector, excl, filters)
			dirty = true
			
		if dirty:
			config.save(path)
	config = null
	return dirty
