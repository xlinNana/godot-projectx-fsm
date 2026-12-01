@tool
extends VBoxContainer
## Read-only owners distinguish State identifiers from action identifiers.
var clip: Resource
var definition_provider: Callable
var _label: Label


func _ready() -> void:
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_label = Label.new()
	_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_label)
	_process(0)


func _process(_delta: float) -> void:
	if _label == null or clip == null: return
	var definition: Resource = definition_provider.call() if definition_provider.is_valid() else null
	var owners := PackedStringArray()
	if definition != null:
		for state in definition.states:
			if state != null and state.action == clip:
				owners.append(state.display_name if not state.display_name.is_empty() else "未命名状态")
	_label.text = "所属 State：%s\n下方编辑关联动作配置。" % ("、".join(owners) if not owners.is_empty() else "尚未关联")
