@tool
class_name SymbolsTree extends VBoxContainer


@export var label_text: String:
	set(new_val):
		label_text = new_val
		if not is_node_ready():
			await ready
		%LabelHeader.text = label_text


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	if get_tree().current_scene == self:
		var dict_test: Dictionary[String, String] = {
				'test' : 'test',
				'my_var' : 'my_var',
				'100500' : '100500',
				'CENTER' : '__asdfefasf',
				'local_var' : '_fsdferfw',
				'health' : 'health',
				'bumber_5': 'bumber_5',
				'END' : 'END',
		}
		var root: TreeItem = %TreeSymbolsBase.create_item()
		for item: String in dict_test.keys():
			root.create_child().set_text(0, item + ': ' + dict_test[item])
		node_update()

func get_tree_node() -> Tree:
	return %TreeSymbolsBase

func node_update():
	_filter()

func _filter():
	if not is_node_ready():
		await ready
	var filter_string: String = %TextEditFilter.text.strip_edges().to_lower()
	%TreeSymbolsFiltered.clear()
	var root_filtered: TreeItem = %TreeSymbolsFiltered.create_item()
	var root_base: TreeItem = %TreeSymbolsBase.get_root()
	if not root_base:
		return
	var child: TreeItem = root_base.get_first_child()
	while child:
		if filter_string.is_empty() or \
				child.get_text(0).to_lower().contains(filter_string):
			root_filtered.create_child().set_text(0, child.get_text(0))
		child = child.get_next()

func _on_timer_timeout() -> void:
	_filter()

func _on_text_edit_filter_text_changed(new_text: String) -> void:
	%TimerUpdateFilter.stop()
	%TimerUpdateFilter.start()
