@tool
extends EditorInspectorPlugin
## Localize presentation only, including action track metadata. Stored keys stay stable.

const ROOT = "res://addons/projectx_fsm/"
const WorkspaceTheme = preload("res://addons/projectx_fsm/editor/timeline_theme.gd")
const Transition = preload("res://addons/projectx_fsm/resources/transition.gd")
const TransitionConfiguration = preload("res://addons/projectx_fsm/editor/transition_configuration.gd")
const State = preload("res://addons/projectx_fsm/resources/state.gd")
const AliasPicker = preload("res://addons/projectx_fsm/editor/alias_state_picker.gd")
const ActionClip = preload("res://addons/projectx_fsm/resources/action_clip.gd")
const ActionTiming = preload("res://addons/projectx_fsm/editor/action_timing.gd")
const AnimationCatalog = preload("res://addons/projectx_fsm/editor/animation_catalog.gd")
const AnimationPicker = preload("res://addons/projectx_fsm/editor/animation_picker.gd")
const ActionStateContext = preload("res://addons/projectx_fsm/editor/action_state_context.gd")
const ActionInterval = preload("res://addons/projectx_fsm/resources/action_interval.gd")
const ActionTrack = preload("res://addons/projectx_fsm/resources/action_track.gd")
const IntervalBehaviorEditor = preload("res://addons/projectx_fsm/editor/interval_behavior_editor.gd")
const BlueprintBehavior = preload("res://addons/projectx_blueprint/interval_behavior.gd")
const TagBehavior = preload("res://addons/projectx_fsm/resources/behaviors/action_tag.gd")
const TransitionCondition = preload("res://addons/projectx_fsm/resources/conditions/transition_condition.gd")
const InputMapping = preload("res://addons/projectx_fsm/runtime/input_map.gd")
const TagBridge = preload("res://addons/projectx_fsm/editor/tag_bridge.gd")
var document_provider: Callable
var document_edit: Callable
var entity_profile_provider: Callable
## A workspace-owned Inspector supplies its own owner, target and edit route.
var context_provider: Callable
var inspected_object_provider: Callable
var resource_inspection: Callable
const CONTEXT_FIELDS = ["document_provider", "document_edit", "entity_profile_provider", "document_scope",
	"inspected_object_provider", "resource_inspection", "scoped_document_editing"]
## Multi-document workspaces opt in so native controls use the owning file's
## history instead of Godot's shared Inspector undo history.
var scoped_document_editing: bool = false
var document_scope: Callable
const SCHEMAS = {
	"runtime/entity_prefab.gd": {"title": "预制体配置", "fields": {
		"display_name": ["对象名称", "此预制体的对象显示名称。"],
		"model_scene": ["T-pose 模型", "预制体使用的模型场景，编辑态只显示预览。"],
		"animation_libraries": ["动画库", "挂载的动画库，键是动画名称前缀。"],
		"animation_sources": ["动画源场景", "从导入场景提取动画库；动画需兼容模型骨架。"],
		"animation_blend_config": ["动画融合配置表", "角色专属动画融合配置资源（.tres）；留空时自动使用项目全局默认融合表。"],
		"visual_offset": ["模型偏移", "模型相对预制体原点的位置修正。"],
		"visual_rotation_y": ["模型朝向", "绕Y轴的朝向修正，单位为弧度。"],
		"visual_scale": ["模型缩放", "模型的局部缩放比例。"],
		"fsm_definition": ["状态机", "预制体使用的FSM，可内嵌或引用共享文件。"],
		"object_blueprint": ["对象蓝图", "随对象生命周期运行的蓝图。"],
		"blackboard_schema": ["共享黑板", "此预制体行为共用的字段定义和初值。"],
		"capability_paths": ["能力组件", "能力名称到场景节点的映射，路径相对预制体根。"],
		"autostart": ["运行时自动启动", "编辑态不会执行FSM或蓝图。"],
		"automatic_physics": ["自动物理更新", "每物理帧推进此实例一次。"],
		"automatic_frame": ["自动帧更新", "每渲染帧发送蓝图帧入口。"],
		"playback_speed_scale": ["全局播放倍率", "实体级动作播放倍率，与动作默认倍率和受管 AnimationPlayer.speed_scale 叠乘；0 为顿帧暂停，跨状态切换保持。"],
	}},
	"resources/entity_profile.gd": {"title": "对象配置", "fields": {
		"display_name": ["对象名称", "此对象配置的显示名称。"],
		"entity_scene_path": ["对象场景", "可选的反向场景路径，不参与运行资源装配。"],
		"fsm": ["状态机", "此对象运行的状态机定义，可被不同对象配置复用。"],
		"object_blueprint": ["对象蓝图", "伴随对象会话运行的业务逻辑，独立于动作区间生命周期。"],
		"blackboard_schema": ["共享黑板", "此对象的状态机、对象蓝图和动作区间蓝图使用的唯一共享黑板定义。"],
		"visual_profile": ["表现配置", "可选的模型与动画资源；无骨架交互物可以留空。"],
	}},
	"resources/visual_profile.gd": {"title": "表现配置", "fields": {
		"display_name": ["表现名称", "模型与动画资源组合的显示名称。"],
		"visual_scene": ["模型场景", "包含目标骨架与蒙皮的模型场景，供运行与动画预览共用。"],
		"visual_offset": ["模型偏移", "模型相对对象原点的偏移。"],
		"visual_rotation_y": ["模型朝向", "模型绕 Y 轴的朝向修正，单位为弧度。"],
		"visual_scale": ["模型缩放", "模型的局部缩放比例。"],
		"animation_libraries": ["动画库", "键决定动画名称的库前缀，轨道路径须兼容模型骨架。"],
		"animation_sources": ["动画源场景", "从导入场景的 AnimationPlayer 提取动画库，须保证骨架与轨道兼容。"],
		"animation_blend_config": ["动画融合配置表", "此表现配置绑定的动画对动画融合规则表（.tres）；留空时穿透使用项目全局默认融合表。"],
	}},
	"resources/fsm_definition.gd": {"title": "状态机配置", "fields": {
		"initial_state": ["初始状态", "状态机启动时进入的状态。可通过画布右键「设为入口」调整。"],
		"states": ["状态列表", "此状态机包含的状态。"],
		"transitions": ["转换列表", "状态之间的跳转规则，每条转换独立配置条件。"],
	}},
	"resources/state.gd": {"title": "状态配置", "fields": {
		"blend_space": ["二维混合空间", "双击混合状态配置采样动画、坐标和黑板绑定。"],
		"display_name": ["显示名称", "状态的名称，用于画布、转换列表、别名选择和动作窗口显示。"],
		"action": ["关联动作", "进入状态后执行的动作时间轴。为空时持续驻留，等待转换条件满足。"],
		"alias_mode": ["别名模式", "Single 单选且允许连入；AnyState 代表所有状态；Normal 多选。后两种仅允许转出。"],
		"alias_states": ["引用状态", "选择此别名代表的已有真实状态；不引用其他别名或导管。"],
		"conduit_condition": ["导管公共条件", "所有经过此导管的转换均须满足此条件。还须满足路径上的连线条件，并找到可通行的目标状态；否则保留原状态。为空表示无额外限制。"],
		"editor_position": ["图块位置", "此状态图块在画布中的位置。"],
	}},
	"resources/transition.gd": {"title": "状态转换配置", "fields": {
		"id": ["转换标识", "转换的唯一标识，用于历史记录及同优先级转换的固定排序。"],
		"source": ["来源状态", "来源状态的标识。留空表示任意状态均可触发。"],
		"target": ["目标状态", "跳转后进入的状态标识，必须存在于状态列表中。"],
		"trigger": ["触发方式", "持续检查：每次更新检查；事件触发：收到指定事件时检查；动作完成：关联动作完成后检查。", "持续检查:0,事件触发:1,动作完成:2"],
		"event_name": ["触发事件", "触发方式为事件触发时，填写需要接收的事件名称。"],
		"condition": ["跳转条件", "触发后还需满足的条件；为空表示不增加额外限制。可使用数值判断或条件组合。"],
		"priority": ["转换优先级", "数值越大越优先；数值相同时按转换标识排序。"],
		"interrupt": ["打断规则", "决定是否允许离开当前动作。此规则与触发方式、跳转条件共同生效。", "随时允许:0,动作完成后:1,指定标签期间:2,指定系统状态期间:3"],
		"required_tag": ["所需动作标签", "打断规则为指定标签期间时，只有该标签处于激活状态才允许跳转。"],
		"required_state": ["所需系统状态", "打断规则为指定系统状态期间时，只有状态轨道中的此状态生效才允许跳转；可用前摇、释放、后摇1、后摇2规定动画切换窗口。", "前摇:0,释放:1,后摇1:2,后摇2:3,禁止移动输入:4,禁止旋转输入:5,忽略 Root Motion:6,忽略重力:7,预输入:8"],
		"force_interrupt": ["强制打断", "绕过打断规则，但仍须满足触发方式和跳转条件。"],
		"allow_self": ["允许重入自身", "允许目标状态与当前状态相同，跳转时会退出并重新进入该状态。"],
		"rules": ["条件条目", "配置后使用这些条目判断跳转。留空时沿用旧版触发和打断配置。"],
	}},
	"resources/transition_rules.gd": {"title": "跳转条件", "fields": {
		"mode": ["组合方式", "多项条件可以要求全部满足或任一满足。", "全部满足:0,任一满足:1"],
		"conditions": ["条件条目", "全部移除时，此连线不会触发。"],
	}},
	"resources/conditions/transition_condition.gd": {"title": "转换条件", "fields": {
		"negated": ["取反 (!)", "启用后反转此条件的判断结果（例如 !当前处于地面）。"],
		"kind": ["条件类型", "选择此条目需要满足的条件。", "动作完成时:0,收到事件:1,持续检查:2,系统状态生效时:3,存在TAG时:4,检测按键按下:5,当前处于地面:6,动作阶段生效时:7,距离地面高度:8,动画播放时长:9"],
		"event_name": ["事件名称", "收到这个名称的事件时满足条件。"],
		"required_state": ["所需系统状态", "此系统状态生效期间满足条件。", "前摇:0,释放:1,后摇1:2,后摇2:3,禁止移动输入:4,禁止旋转输入:5,忽略 Root Motion:6,忽略重力:7,预输入:8"],
		"required_phases": ["所需动作阶段", "当当前动作处于所选动作阶段（前摇、释放、后摇1、后摇2）中的任意一个时满足条件。"],
		"required_tag": ["目标 TAG", "当所选托管 TAG 处于生效状态时满足条件。"],
		"input_action": ["按键动作", "当此逻辑按键按下（或命中预输入区间记录的最后按键）时满足条件；具体按键映射可在“项目 → 工具 → 按键映射表”中配置。"],
		"ground_distance_operator": ["高度比较方式", "选择当前单位距离地面高度与目标高度 X 的比较方式。", "等于:0,不等于:1,小于:2,小于或等于:3,大于:4,大于或等于:5"],
		"ground_distance": ["目标高度（米）", "单位脚底到下方可站立地面/平台的垂直距离阈值 X（单位：米，须大于等于 0）。"],
		"playback_duration_mode": ["时长模式", "非循环动画按总时长百分比（0~1）判断；循环动画按实际播放秒数判断。", "百分比（非循环）:0,实际时间（循环）:1"],
		"playback_duration_operator": ["时长比较方式", "选择当前动画播放时长与目标参数的比较方式。", "等于:0,不等于:1,小于:2,小于或等于:3,大于:4,大于或等于:5"],
		"playback_duration": ["目标时长参数", "百分比模式下填写 0~1 的比例（如 0.3 表示 30%）；实际时间模式下填写已播放秒数（须 >= 0）。"],
	}},
	"resources/blend_space_2d.gd": {"title": "二维动画混合空间", "fields": {
		"blend_key": ["混合空间融合键", "用于在动画融合配置表中匹配此混合空间的确定性标识键（如 RUN）；留空时走通配或默认规则。"],
		"x_parameter": ["X 黑板参数", "选择数值类型的黑板参数。"],
		"y_parameter": ["Y 黑板参数", "选择数值类型的黑板参数。"],
		"min_position": ["坐标最小值", "空间 X、Y 轴下界。"],
		"max_position": ["坐标最大值", "空间 X、Y 轴上界。"],
		"points": ["动画采样点", "双击混合状态在坐标窗口编辑采样点和动画。"]}},
	"resources/blend_point_2d.gd": {"title": "动画采样点", "fields": {
		"position": ["采样坐标", "此动画在混合空间中的位置。"],
		"animation_name": ["绑定动画", "对象动画库中的完整动画名称。"]}},
	"resources/action_clip.gd": {"title": "动作时间轴配置", "fields": {
		"id": ["动作标识", "动作的唯一标识，用于执行记录与帧事件信息。"],
		"display_name": ["动作名称", "创建动作时默认沿用所属 State 名称；动作资源可复用，名称与 State 名称分别保存。"],
		"frames_per_second": ["编辑帧率", "时间轴每秒包含的逻辑帧数（默认读取项目设置 projectx_fsm/timing/default_frames_per_second）；独立于渲染 FPS 和 FBX 烘焙采样 FPS。"],
		"total_frames": ["动作总帧数", "整段动画映射到此帧数；修改总帧数时自动按比例同步缩放已有区间与帧事件（若缩小导致同轨区间重叠则拦截还原）。调速请使用播放倍率。"],
		"speed": ["默认播放倍率", "乘在动作时钟上的倍率（同步缩放动画、区间与帧事件），并与实体 playback_speed_scale 及 AnimationPlayer.speed_scale 叠乘。0 为暂停，不支持负数或倒播。"],
		"looping": ["循环播放", "到达结束边界后重新开始。循环动作不发送自然完成事件。"],
		"animation_name": ["绑定动画", "表现配置中动画库的完整名称，格式为 动画库名/动画名。"],
		"root_motion_track_text": ["Root Motion 骨轨迹", "默认留空时自动提取骨架无父骨 Root 骨的根位移并直接驱动角色移动；如需指定其他无父骨根骨（如 Model/Armature/Skeleton3D:Root）可在此覆盖。动画姿态会去除该根骨运动避免与物理重复位移；如需在局部帧段关闭，请在时间轴状态轨道添加「忽略 Root Motion」。"],
		"tracks": ["轨道列表", "轨道的名称配置。轨道序号由列表顺序决定；删除轨道请使用时间轴，系统会同步处理其中的事件和区间。"],
		"events": ["帧事件列表", "经过指定帧时执行一次的行为，例如发送事件。"],
		"intervals": ["动作区间列表", "在起止帧之间持续生效的系统状态、参数化行为、蓝图或Tag。"],
	}},
	"resources/action_track.gd": {"title": "动作轨道配置", "fields": {
		"enabled": ["启用轨道", "关闭后将禁用该轨道，运行时跳过此轨道上的全部区间与帧事件；保留配置数据便于调试。"],
		"kind": ["轨道类型", "状态轨道标记内置系统状态；行为轨道配置需要参数的复杂逻辑与帧事件；蓝图轨道运行蓝图；Tag轨道使用已注册的Tag。非空轨道修改类型后必须通过结构校验。", "行为轨道:0,蓝图轨道:1,Tag轨道:2,状态轨道:3"],
		"display_name": ["轨道名称", "时间轴左侧显示的名称；留空时显示轨道序号。仅用于编辑，不改变行为执行。"],
	}},
	"resources/frame_event.gd": {"title": "帧事件配置", "fields": {
		"id": ["事件标识", "轨道项的唯一标识；同一动作内不能与其他帧事件或区间重名。"],
		"frame": ["触发帧", "经过此动作帧时触发一次；掉帧跨过该帧时仍会触发。"],
		"track": ["轨道序号", "从零开始的轨道行。同一帧内按轨道序号和标识排序。"],
		"behavior": ["执行行为", "该帧执行的行为资源。"],
	}},
	"resources/action_interval.gd": {"title": "行为区间配置", "fields": {
		"display_name": ["区间名称", "时间轴中显示的名称。留空时跟随所选行为，双击区间可设置自定义名称。"],
		"start_frame": ["起始帧（含）", "到达此帧时开始生效，起始帧包含在区间内。"],
		"end_frame": ["结束帧（不含）", "到达此帧时结束。区间范围为起始帧包含、结束帧不包含；动作被打断时提前清理。"],
		"behavior": ["区间行为", "具有开始、持续、结束和取消清理接口的行为资源。"],
	}},
	"resources/conditions/condition_group.gd": {"title": "条件组合", "fields": {
		"negated": ["取反 (!)", "启用后反转整个条件组合的判断结果。"],
		"mode": ["组合方式", "全部满足为空时视为通过；任一满足至少需要一个子条件；取反必须恰好有一个子条件。", "全部满足（与）:0,任一满足（或）:1,取反（非）:2"],
		"children": ["子条件列表", "参与组合的条件，可继续嵌套条件组合。"],
	}},
	"resources/conditions/value_condition.gd": {"title": "数值与标签判断", "fields": {
		"negated": ["取反 (!)", "启用后反转此条件的判断结果（例如 !move_speed == 0）。"],
		"source": ["数据来源", "选择从实体参数、当前事件参数或当前动作标签中读取数据。", "实体参数:0,事件参数:1,动作标签:2"],
		"key": ["参数或标签名", "需要读取的参数键或动作标签名称。"],
		"operator": ["比较方式", "存在检查只判断参数或标签是否存在，不使用比较值；大小比较仅支持数字。", "等于:0,不等于:1,小于:2,小于或等于:3,大于:4,大于或等于:5,存在:6"],
		"value_type": ["比较值类型", "选择比较值的类型，仅使用下面对应的一个值。不会将文本自动转换为数字。", "布尔:0,整数:1,小数:2,文本:3"],
		"bool_value": ["布尔比较值", "比较值类型为布尔时使用，勾选表示真，未勾选表示假。"],
		"int_value": ["整数比较值", "比较值类型为整数时使用。"],
		"float_value": ["小数比较值", "比较值类型为小数时使用。"],
		"string_value": ["文本比较值", "比较值类型为文本时使用。"],
	}},
	"resources/behaviors/send_event.gd": {"title": "发送事件", "fields": {
		"event_name": ["事件名称", "执行该帧事件时发送的事件名称，可作为转换的触发事件。"],
		"payload": ["事件参数", "随事件一起传递的键值参数，可在事件参数条件中读取。"],
	}},
	"resources/behaviors/action_tag.gd": {"title": "动作标签区间", "fields": {
		"tag": ["动作标签", "区间开始时激活，结束或取消时释放；相同标签的重叠区间独立计数。"],
		"tag_id": ["游戏Tag", "从Tag管理窗口登记的标签中选择。引用使用稳定标识，重命名后仍指向同一个Tag；删除后需要重新选择。"],
	}},
	"resources/behaviors/system_state.gd": {"title": "系统状态", "fields": {
		"state": ["系统状态", "区间开始时生效，结束、打断或停止时释放。前摇/释放/后摇可限制FSM跳转；「禁止移动输入」在该区间内移动速度为0；「禁止旋转输入」在该区间内移动转向为0；「忽略 Root Motion」在该帧区间跳过动画根位移；「忽略重力」在该帧区间不施加重力；「预输入」在该区间内记录最后一个按下的按键，并在FSM满足条件时参与跳转。", "前摇:0,释放:1,后摇1:2,后摇2:3,禁止移动输入:4,禁止旋转输入:5,忽略 Root Motion:6,忽略重力:7,预输入:8"],
	}},
	"resources/behaviors/movement_policy.gd": {"title": "角色运动策略", "fields": {
		"mode": ["运动方式", "动作默认自动使用动画 Root Motion 移动；仅在需要覆盖运动方式或调整根位移参数时配置本策略。事件输入移动：速度由本事件配置，输入提供方向；停止：不产生平面位移；强制位移：按事件速度和进入时朝向移动；动画 Root Motion：按自定义倍率/开关驱动根位移。", "事件输入移动:0,停止:1,强制位移:2,动画 Root Motion:3"],
		"speed": ["事件移动速度", "事件输入移动时每动作秒的移动米数。完全由此事件配置，角色脚本不再提供基础速度。"],
		"speed_multiplier": ["事件速度倍率", "仅乘以本事件的事件移动速度，不读取角色基础速度。"],
		"forced_speed": ["强制位移速度", "每个动作秒移动的距离，单位米。动作变速会同步影响位移。"],
		"root_motion_scale": ["根位移倍率", "Root Motion 提取位移的倍率。默认一，保留动画真实步幅；动作播放倍率通过动作时钟同步影响速度。"],
		"root_motion_vertical": ["使用根垂直位移", "启用时使用动画的垂直根位移，该时段不额外施加重力；默认只提取平面位移，髋部上下起伏保留在姿态内。"],
		"root_motion_rotation": ["使用根转向", "将动画根骨的转向增量应用到角色朝向。可关闭输入转向，完全由动作控制朝向。"],
		"allow_turning": ["允许输入转向", "允许根据移动输入改变角色朝向；关闭时保持原朝向。"],
		"priority": ["运动优先级", "存在多个运动策略时数值越大越优先；同值时采用最新请求。结束或打断时释放本次请求。"],
	}},
	"resources/behaviors/character_event.gd": {"title": "角色能力事件", "fields": {
		"command": ["执行指令", "调用当前角色的运动或战斗能力。跳跃和冲刺冷却由运动组件处理，攻击冷却与伤害由战斗组件处理；编辑器预览不会执行这些指令。", "跳跃冲量:0,开始冲刺冷却:1,开始攻击冷却:2,攻击伤害判定:3"],
		"vertical_impulse": ["跳跃垂直速度", "跳跃冲量指令使用的初始垂直速度，单位米每秒。其他指令忽略；角色脚本没有默认跳跃速度。"],
	}},
	"resources/condition.gd": {"title": "条件基类", "fields": {
		"negated": ["取反 (!)", "启用后反转此条件的判断结果。"],
	}},
	"resources/action_behavior.gd": {"title": "动作行为基类", "fields": {}},
	"runtime/fsm_runner.gd": {"title": "状态机执行器", "fields": {
		"automatic_physics": ["自动物理更新", "开启后在物理更新中自动推进。使用脚本手动调用 advance 时应关闭，避免重复推进。"],
		"history_capacity": ["历史记录上限", "最多保留的转换历史条数，默认二百五十六条。"],
		"animation_adapter": ["动画适配器", "负责将动作时间轴的位置采样为骨架动画姿态的节点。"],
		"playback_speed_scale": ["全局播放倍率", "实体级动作播放倍率，与动作默认倍率和受管 AnimationPlayer.speed_scale 叠乘；0 为顿帧暂停，跨状态切换保持。"],
	}},
	"runtime/entity_controller.gd": {"title": "实体控制器", "fields": {
		"entity_profile": ["对象配置", "绑定的 PXEntityProfile 资源。"],
		"autostart": ["运行时自动启动", "节点就绪后自动初始化并启动状态机与蓝图。"],
		"automatic_physics": ["自动物理更新", "每物理帧自动推进状态机与蓝图。"],
		"automatic_frame": ["自动帧更新", "每渲染帧发送蓝图帧入口。"],
		"playback_speed_scale": ["全局播放倍率", "实体级动作播放倍率，与动作默认倍率和受管 AnimationPlayer.speed_scale 叠乘；0 为顿帧暂停，跨状态切换保持。"],
		"capability_paths": ["能力组件", "能力名称到场景节点的映射路径。"],
	}},
	"runtime/character_body.gd": {"title": "物理角色", "fields": {
		"entity": ["实体预制体", "驱动该角色的 PXEntityPrefab 子节点。"],
		"motor": ["移动组件", "执行时间轴移动策略的 PXCharacterMotor 子节点。"],
		"autostart": ["运行时自动启动", "节点就绪后自动启动角色状态机。"],
		"automatic_physics": ["自动物理更新", "每物理帧自动步进角色与状态机。"],
		"playback_speed_scale": ["全局播放倍率", "实体级动作播放倍率，与动作默认倍率和受管 AnimationPlayer.speed_scale 叠乘；0 为顿帧暂停，跨状态切换保持。"],
	}},
}

var _building_native: bool = false


class ScopedDocumentProperty extends EditorProperty:
	var native_editor: EditorProperty
	var apply_edit: Callable
	var scope_check: Callable
	var target: Object
	var edit_title: String

	func configure(editor: EditorProperty, object: Object, property: StringName, callback: Callable,
			scope: Callable, title: String, label_text: String) -> void:
		native_editor = editor
		target = object
		apply_edit = callback
		scope_check = scope
		edit_title = title
		# Only the wrapper is registered with EditorInspector. Its native child
		# keeps Godot's full field UI without emitting a second global undo action.
		# The unregistered child also draws the label/revert affordance, so a
		# revert emits through the same scoped route as typing a new value.
		draw_label = false
		draw_background = false
		native_editor.draw_label = true
		native_editor.label = label_text
		native_editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		native_editor.set_object_and_property(object, property)
		add_child(native_editor)
		add_focusable(native_editor)
		native_editor.property_changed.connect(_on_property_changed)
		native_editor.multiple_properties_changed.connect(_on_multiple_properties_changed)
		native_editor.resource_selected.connect(func(path: String, resource: Resource) -> void:
			resource_selected.emit(path, resource))
		native_editor.object_id_selected.connect(func(path: StringName, id: int) -> void:
			object_id_selected.emit(path, id))
		call_deferred("update_property")

	func _update_property() -> void:
		if not is_instance_valid(native_editor): return
		var object := get_edited_object()
		if object != null:
			target = object
			native_editor.set_object_and_property(object, get_edited_property())
		native_editor.name_split_ratio = name_split_ratio
		native_editor.update_property()

	func _set_read_only(value: bool) -> void:
		if is_instance_valid(native_editor): native_editor.set_read_only(value)

	func _on_property_changed(property: StringName, value: Variant, _field: StringName, _changing: bool) -> void:
		_apply_changes({property: value})

	func _on_multiple_properties_changed(properties: PackedStringArray, values: Array) -> void:
		var changes := {}
		for index in range(mini(properties.size(), values.size())):
			changes[properties[index]] = values[index]
		_apply_changes(changes)

	func _apply_changes(changes: Dictionary) -> void:
		if is_read_only() or not is_instance_valid(target) or not apply_edit.is_valid(): return
		if scope_check.is_valid() and not scope_check.call(target): return
		for property in changes.keys():
			if target.get(property) == changes[property]: changes.erase(property)
		if changes.is_empty(): return
		apply_edit.call(target, changes, edit_title)
		call_deferred("update_property")


class TagIdProperty extends EditorProperty:
	var options := OptionButton.new()
	var ids: Array[StringName] = []
	var _property_read_only: bool = false

	func _init() -> void:
		options.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		add_child(options)
		add_focusable(options)
		options.item_selected.connect(_on_item_selected)

	func _update_property() -> void:
		var object := get_edited_object()
		if object == null: return
		var current := StringName(object.get(get_edited_property()))
		options.clear()
		ids.clear()
		var selected := -1
		for entry in TagBridge.tags():
			var id := StringName(entry.id)
			options.add_item(String(entry.name))
			options.set_item_tooltip(options.item_count - 1, String(id))
			ids.append(id)
			if id == current: selected = options.item_count - 1
		if selected < 0:
			selected = options.item_count
			options.add_item("请选择Tag" if current.is_empty() else "Tag已删除或不可用 · %s" % current)
			ids.append(current)
			options.set_item_disabled(selected, true)
		options.select(selected)
		options.disabled = _property_read_only or not TagBridge.is_available() or TagBridge.tags().is_empty()
		options.tooltip_text = "在“项目 → 工具 → Tag管理”中管理标签。" if TagBridge.is_available() else "启用ProjectX Tags插件后可选择Tag。"

	func _set_read_only(value: bool) -> void:
		_property_read_only = value
		_update_property()

	func _on_item_selected(index: int) -> void:
		if _property_read_only or not TagBridge.is_available() or index < 0 or index >= ids.size(): return
		if ids[index] == get_edited_object().get(get_edited_property()): return
		emit_changed(get_edited_property(), ids[index])


class InputActionProperty extends EditorProperty:
	var options := OptionButton.new()
	var ids: Array[StringName] = []
	var _property_read_only: bool = false

	func _init() -> void:
		options.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		add_child(options)
		add_focusable(options)
		options.item_selected.connect(_on_item_selected)

	func _update_property() -> void:
		var object := get_edited_object()
		if object == null: return
		var current := StringName(object.get(get_edited_property()))
		options.clear()
		ids.clear()
		var selected := -1
		for action in InputMapping.get_actions():
			var id := StringName(action.get("id", &""))
			options.add_item(InputMapping.format_action_with_bindings(id))
			options.set_item_tooltip(options.item_count - 1, String(id))
			ids.append(id)
			if id == current: selected = options.item_count - 1
		if selected < 0:
			selected = options.item_count
			options.add_item("请选择按键…" if current.is_empty() else "未知按键 · %s" % current)
			ids.append(current)
			options.set_item_disabled(selected, true)
		options.select(selected)
		options.disabled = _property_read_only or ids.is_empty()
		options.tooltip_text = "在“项目 → 工具 → 按键映射表”中配置各逻辑按键对应的物理输入。"

	func _set_read_only(value: bool) -> void:
		_property_read_only = value
		_update_property()

	func _on_item_selected(index: int) -> void:
		if _property_read_only or index < 0 or index >= ids.size(): return
		if ids[index] == get_edited_object().get(get_edited_property()): return
		emit_changed(get_edited_property(), ids[index])


class TrackKindProperty extends EditorProperty:
	var options := OptionButton.new()
	var _property_read_only: bool = false

	func _init() -> void:
		options.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		add_child(options)
		add_focusable(options)
		options.item_selected.connect(_on_item_selected)

	func _update_property() -> void:
		var object := get_edited_object()
		if object == null: return
		var current: int = object.get(get_edited_property())
		var available := TagBridge.is_available()
		options.clear()
		options.add_item("行为轨道", ActionTrack.Kind.BEHAVIOR)
		options.add_item("状态轨道", ActionTrack.Kind.STATE)
		options.add_item("蓝图轨道", ActionTrack.Kind.BLUEPRINT)
		if available or current == ActionTrack.Kind.TAG:
			options.add_item("Tag轨道" if available else "Tag轨道（插件未启用）", ActionTrack.Kind.TAG)
		options.select(options.get_item_index(current))
		options.disabled = _property_read_only or (current == ActionTrack.Kind.TAG and not available)

	func _set_read_only(value: bool) -> void:
		_property_read_only = value
		_update_property()

	func _on_item_selected(index: int) -> void:
		if _property_read_only: return
		var value := options.get_item_id(index)
		if value == ActionTrack.Kind.TAG and not TagBridge.is_available(): return
		if value == get_edited_object().get(get_edited_property()): return
		emit_changed(get_edited_property(), value)


class IntervalPositionProperty extends EditorProperty:
	var apply_edit: Callable
	var input := SpinBox.new()

	func _init() -> void:
		input.step = 1
		input.allow_greater = true
		input.allow_lesser = true
		add_child(input)
		add_focusable(input.get_line_edit())
		input.value_changed.connect(_on_value_changed)

	func _update_property() -> void:
		input.set_value_no_signal(get_edited_object().get(get_edited_property()))

	func _set_read_only(value: bool) -> void:
		input.editable = not value

	func _on_value_changed(value: float) -> void:
		var object := get_edited_object()
		var property := get_edited_property()
		if object == null or roundi(value) == object.get(property): return
		apply_edit.call(object, {property: roundi(value)}, "调整动作区间")
		_update_property()


func _document_action_for_interval(object: Object) -> ActionClip:
	if not document_edit.is_valid() or not document_provider.is_valid(): return null
	var definition: Resource = document_provider.call()
	if definition == null: return null
	for state in definition.states:
		if state != null and state.action != null and state.action.intervals.has(object): return state.action
	return null


func _uses_tag_track(object: Object) -> bool:
	var interval := _inspected_object() as ActionInterval
	if interval == null or interval.behavior != object: return false
	var action := _document_action_for_interval(interval)
	if action == null: return false
	var tracks := action.materialized_tracks()
	return interval.track >= 0 and interval.track < tracks.size() and tracks[interval.track].kind == ActionTrack.Kind.TAG


func schema_for(object: Object) -> Dictionary:
	if object == null: return {}
	if object is BlueprintBehavior:
		return {"title": "蓝图行为配置", "fields": {
			"graph": ["动作蓝图", "此区间运行的蓝图。双击时间轴上的区间可进入蓝图编辑。"],
		}}
	var script: Script = object.get_script()
	while script != null:
		if script.resource_path.begins_with(ROOT):
			var relative := script.resource_path.trim_prefix(ROOT)
			if SCHEMAS.has(relative): return SCHEMAS[relative]
		script = script.get_base_script()
	return {}


func _can_handle(object: Object) -> bool:
	# The native property factory consults plugins again. Its outer parse
	# already owns the context, so avoid resolving document scope a second time.
	if _building_native: return false
	var previous := _push_context(object)
	var result := not schema_for(object).is_empty() or _uses_scoped_editing(object)
	_restore_context(previous)
	return result


func _push_context(object: Object) -> Dictionary:
	if not context_provider.is_valid(): return {}
	var overrides: Dictionary = context_provider.call(object)
	if overrides.is_empty(): return {}
	var previous := {}
	for key in CONTEXT_FIELDS:
		if overrides.has(key):
			previous[key] = get(key)
			set(key, overrides[key])
	return previous


func _restore_context(previous: Dictionary) -> void:
	for key in previous: set(key, previous[key])


func _inspected_object() -> Object:
	return inspected_object_provider.call() if inspected_object_provider.is_valid() else EditorInterface.get_inspector().get_edited_object()


func _uses_scoped_editing(object: Object) -> bool:
	return object is Resource and scoped_document_editing and document_edit.is_valid() and document_scope.is_valid() and bool(document_scope.call(object))


func _add_document_property(object: Object, name: StringName, editor: EditorProperty, label_text: String, scoped: int = -1) -> void:
	var use_scoped := bool(scoped) if scoped >= 0 else _uses_scoped_editing(object)
	if not use_scoped:
		add_property_editor(name, editor, false, label_text)
		return
	var wrapper := ScopedDocumentProperty.new()
	wrapper.tooltip_text = editor.tooltip_text
	wrapper.configure(editor, object, name, document_edit, document_scope, "修改" + label_text, label_text)
	add_property_editor(name, wrapper, false, label_text)


func _parse_begin(object: Object) -> void:
	var previous := _push_context(object)
	_parse_begin_scoped(object)
	_restore_context(previous)


func _parse_begin_scoped(object: Object) -> void:
	if _is_interval_behavior_configuration(object): return
	if _uses_transition_configuration(object):
		var configuration := TransitionConfiguration.new()
		configuration.edge = object
		configuration.definition = document_provider.call()
		configuration.entity_profile_provider = entity_profile_provider
		configuration.apply_edit = document_edit
		configuration.inspect_condition = resource_inspection
		add_custom_control(configuration)
		return
	var schema := schema_for(object)
	if schema.is_empty(): return
	var title := Label.new()
	title.text = schema.title
	if object is ActionInterval and _inspected_object() == object:
		var action := _document_action_for_interval(object)
		if action != null:
			var tracks := action.materialized_tracks()
			var kind := tracks[object.track].kind if object.track >= 0 and object.track < tracks.size() else ActionTrack.Kind.BEHAVIOR
			var behavior_editor := IntervalBehaviorEditor.new()
			behavior_editor.resource_inspection = resource_inspection
			var apply_edit := document_edit
			behavior_editor.behavior_selected.connect(func(behavior: Resource) -> void:
				if apply_edit.is_valid(): apply_edit.call(object, {"behavior": behavior}, "选择区间行为"))
			add_custom_control(behavior_editor)
			var watched: Resource = document_provider.call() if document_provider.is_valid() else null
			behavior_editor.configure(kind, object.behavior, watched)
			title.text = "区间属性"
	if object is State:
		if object.kind == State.Kind.ALIAS: title.text = "状态别名配置"
		elif object.kind == State.Kind.CONDUIT: title.text = "导管配置"
		elif object.kind == State.Kind.BLEND_2D: title.text = "2D 动画混合状态配置"
	title.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_TITLE)
	add_custom_control(title)
	if object is ActionClip:
		var context := ActionStateContext.new()
		context.name = "ActionStateContext"
		context.clip = object
		context.definition_provider = document_provider
		add_custom_control(context)
		if not _is_blend_action(object): _add_animation_picker(object, "ActionAnimationPicker")
	if object is State and object.kind == State.Kind.STATE:
		_add_animation_picker(object, "StateAnimationPicker")
	if object is State and object.kind == State.Kind.BLEND_2D:
		var hint := Label.new()
		hint.text = "双击状态图块配置二维混合空间、采样动画与预览；窗口中可打开同一动作的时间轴。"
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		add_custom_control(hint)
	if object is State and object.kind == State.Kind.ALIAS:
		var picker := AliasPicker.new()
		picker.state = object
		picker.definition_provider = document_provider
		var apply_edit := document_edit
		picker.edit_requested.connect(func(resource: Resource, changes: Dictionary, edit_title: String) -> void:
			if apply_edit.is_valid(): apply_edit.call(resource, changes, edit_title))
		add_custom_control(picker)


func _add_animation_picker(object: Resource, control_name: String) -> void:
	var picker := AnimationPicker.new()
	picker.name = control_name
	picker.profile_provider = entity_profile_provider
	picker.clip = object
	picker.selected.connect(_bind_animation.bind(object, picker, document_edit))
	add_custom_control(picker)


func _bind_animation(value: StringName, object: Resource, picker: Control, apply_edit: Callable) -> void:
	if not apply_edit.is_valid() or not picker.can_select(value): return
	var profile: Resource = entity_profile_provider.call() if entity_profile_provider.is_valid() else null
	var anim_len := AnimationCatalog.animation_length(profile, value) if not value.is_empty() else 0.0
	var action: ActionClip = object.action if object is State else object as ActionClip
	if action != null:
		if action.animation_name != value:
			var changes := {"animation_name": value}
			if action.animation_name.is_empty() and action.events.is_empty() and action.intervals.is_empty() and anim_len > 0.0:
				var fps := float(action.frames_per_second) if is_finite(action.frames_per_second) and action.frames_per_second > 0.0 else ActionClip.default_frames_per_second()
				changes["frames_per_second"] = fps
				changes["total_frames"] = ActionTiming.recommended_frames(anim_len, fps)
			apply_edit.call(action, changes, "绑定状态动画" if object is State else "绑定动作动画")
		return
	if not object is State or object.kind != State.Kind.STATE or value.is_empty(): return
	# Creating and binding the clip is one document edit, so one undo restores
	# the State's null action. Existing timelines are never replaced.
	var default_fps := ActionClip.default_frames_per_second()
	action = ActionClip.new()
	action.id = object.id
	action.display_name = object.display_name
	action.frames_per_second = default_fps
	action.total_frames = ActionTiming.recommended_frames(anim_len, default_fps) if anim_len > 0.0 else maxi(1, roundi(default_fps))
	action.animation_name = value
	apply_edit.call(object, {"action": action}, "绑定状态动画")


func _parse_property(object: Object, type: Variant.Type, name: String, hint_type: PropertyHint,
		hint_string: String, usage_flags: int, wide: bool) -> bool:
	if _building_native: return false
	var previous := _push_context(object)
	var result := _parse_property_scoped(object, type, name, hint_type, hint_string, usage_flags, wide)
	_restore_context(previous)
	return result


func _parse_property_scoped(object: Object, type: Variant.Type, name: String, hint_type: PropertyHint,
		hint_string: String, usage_flags: int, wide: bool) -> bool:
	var schema := schema_for(object)
	var scoped := _uses_scoped_editing(object)
	if _building_native or (schema.is_empty() and not scoped): return false
	if _uses_transition_configuration(object): return true
	if object is ActionInterval and name in ["id", "track"]: return true
	if name in ["script", "resource_name", "resource_path", "resource_local_to_scene"] and _is_interval_behavior_configuration(object): return true
	var fields: Dictionary = schema.get("fields", {})
	if not fields.has(name) and not scoped: return false
	if object is ActionClip and name == "animation_name": return true
	if object is ActionInterval and name == "display_name" and object.behavior is BlueprintBehavior: return true
	if object is State:
		if name == "id": return true # Internal stable identifier managed by the editor.
		if name in ["alias_mode", "alias_states"]: return true # Combined picker owns atomic mode/member edits.
		if name == "action" and not object.is_concrete(): return true
		if name == "blend_space" and object.kind != State.Kind.BLEND_2D: return true
		if name == "conduit_condition" and object.kind != State.Kind.CONDUIT: return true
	var field: Array = fields.get(name, [name, ""])
	var scoped_flag := 1 if scoped else 0
	if object is TagBehavior:
		if name == "tag" and (object.is_managed() or _uses_tag_track(object)): return true
		if name == "tag_id":
			if not object.is_managed() and not _uses_tag_track(object): return true
			var tag_editor := TagIdProperty.new()
			tag_editor.tooltip_text = field[1]
			_add_document_property(object, name, tag_editor, field[0], scoped_flag)
			return true
	if object is ActionTrack and name == "kind":
		var kind_editor := TrackKindProperty.new()
		kind_editor.tooltip_text = field[1]
		_add_document_property(object, name, kind_editor, field[0], scoped_flag)
		return true
	if object is TransitionCondition and name == "input_action":
		var action_editor := InputActionProperty.new()
		action_editor.tooltip_text = field[1]
		_add_document_property(object, name, action_editor, field[0], scoped_flag)
		return true
	if object is ActionInterval and name == "behavior" and _inspected_object() == object:
		if _document_action_for_interval(object) != null: return true
	if object is ActionInterval and name in ["start_frame", "end_frame"] and _document_action_for_interval(object) != null:
		var position_editor := IntervalPositionProperty.new()
		position_editor.apply_edit = document_edit
		position_editor.tooltip_text = field[1] + "\n同一轨道的区间可以贴边，不能重叠。"
		add_property_editor(name, position_editor, false, field[0])
		return true
	if field.size() > 2:
		hint_type = PROPERTY_HINT_ENUM
		hint_string = field[2]
	if object is ActionInterval and name == "display_name":
		hint_type = PROPERTY_HINT_PLACEHOLDER_TEXT
		hint_string = IntervalBehaviorEditor.behavior_name(object.behavior)
	# The factory consults registered plugins; skip ourselves to avoid recursion.
	_building_native = true
	var editor := EditorInspector.instantiate_property_editor(object, type, name, hint_type, hint_string, usage_flags, wide)
	_building_native = false
	if editor == null: return false
	editor.tooltip_text = "%s\n字段：%s" % [field[1], name]
	_add_document_property(object, name, editor, field[0], scoped_flag)
	return true


func _uses_transition_configuration(object: Object) -> bool:
	return object is Transition and scoped_document_editing and _inspected_object() == object


func _is_interval_behavior_configuration(object: Object) -> bool:
	var interval := _inspected_object() as ActionInterval
	return interval != null and interval.behavior == object and _document_action_for_interval(interval) != null


func _is_blend_action(action: Resource) -> bool:
	var definition: Resource = document_provider.call() if document_provider.is_valid() else null
	if definition != null:
		for state in definition.states:
			if state != null and state.kind == State.Kind.BLEND_2D and state.action == action: return true
	return false
