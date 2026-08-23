@tool
## ============================================================================
## BadAppleScreensaver.gd —— BadApple!!屏幕保护
## 
## 用于在一段时间没有操作之后蹦出一个BadApple吓人一跳
## 虽然资源管理器里看不见，但是在assets下是有个bin文件用于存储文本的
## ============================================================================
extends CanvasLayer


# 模式
enum Mode {
	IMAGE,
	TEXT,
	PARTICLE,
}


# 暴露在外的变量
@export var mode: Mode = Mode.TEXT
@export_range(0.0, 3600.0, 1.0) var idle_timeout: float = 60.0
@export_range(0.0, 100.0, 0.5) var mouse_deadzone: float = 5.0
@export var invert: bool = false:
	set(value):
		invert = value
		_apply_invert()
@export var fade_time: float = 0.4
@export var dismiss_on_any_input: bool = true
@export var debug_show_immediately: bool = false
@export_group("文字模式配置")
@export var font: Font
@export var font_color: Color = Color.WHITE
@export_file("*.bin") var text_data_path: String = "res://addons/bad_apple_screensaver/assets/bad_apple_text.bin"


# UI控件
@onready var _root: Control = $Root
@onready var _video: VideoStreamPlayer = $Root/AspectRatioContainer/Video
@onready var _text_display: Control = $Root/AspectRatioContainer/TextDisplay
@onready var _audio: AudioStreamPlayer = $AudioStreamPlayer
@onready var _particle: Node2D = $Root/ParticleLayer


# 内置属性
# 文字模式数据流变量
var _txt_data := PackedByteArray()
var _txt_cols := 0
var _txt_rows := 0
var _txt_bytes_per_frame := 0
var _fps := 30
var _current_lines: Array[String] = []
# 字符渲染排版缓存
var _font_size := 16.0
var _line_height := 16.0
var _text_origin := Vector2.ZERO
# 状态变量
var _initialized := false
var _is_showing := false
var _idle_time := 0.0
var _last_mouse := Vector2.INF
var _last_frame := -1
var _tween: Tween
var _prev_mouse_mode := Input.MouseMode.MOUSE_MODE_VISIBLE


# 初始化
func _ready() -> void:
	# 编辑器模式下不使用ready初始化
	if Engine.is_editor_hint(): return
	# 防止自己犯傻多次初始化
	if _initialized: return
	# 初始化
	init_screensaver()


# Update
func _process(delta: float) -> void:
	var mp := get_viewport().get_mouse_position()
	var moved := mp.distance_to(_last_mouse) > mouse_deadzone

	if not _is_showing:
		if moved:
			_last_mouse = mp
			_idle_time = 0.0
		else:
			_idle_time += delta
			if _idle_time >= idle_timeout:
				show_screensaver()
	else:
		if moved:
			_last_mouse = mp
			hide_screensaver()
		elif mode == Mode.TEXT:
			_advance_text_frame()
		elif mode == Mode.PARTICLE:
			_advance_particle_frame()


# 检测输入以关闭屏保
func _input(event: InputEvent) -> void:
	if _is_showing and dismiss_on_any_input:
		if event is InputEventMouseMotion:
			return
		hide_screensaver()


# 初始化方法，因为它能同时在编辑器中运作，所以初始化单独提取出来，并按需调用
func init_screensaver():
	# 默认隐藏
	visible = false
	_root.modulate.a = 0.0
	# 并获取鼠标上一次位置
	_last_mouse = get_viewport().get_mouse_position()
	
	# 初始化默认字体
	if font == null:
		var sys_font := SystemFont.new()
		sys_font.font_names = ["Consolas", "Cascadia Mono", "Courier New", "Ubuntu Mono", "monospace"]
		font = sys_font
	
	# 信号连接
	_video.finished.connect(_video.play) # 循环播放
	_audio.finished.connect(_audio.play) # 循环播放
	_text_display.draw.connect(_on_text_draw) # 文字绘制
	_text_display.resized.connect(_update_text_metrics) # 更新文字大小
	
	# 加载一次文本数据并应用模式与反转
	_load_text_data()
	_particle.configure(_txt_data, _txt_cols, _txt_rows, _fps)
	_apply_mode()
	_apply_invert()
	
	# 如果设定直接开始，则开始
	if debug_show_immediately: call_deferred("show_screensaver")
	
	# 标记为已完成
	_initialized = true


# 显示与隐藏
func show_screensaver() -> void:
	if _is_showing:
		return
	_is_showing = true
	visible = true
	_last_frame = -1
	
	_prev_mouse_mode = Input.mouse_mode
	Input.mouse_mode = Input.MouseMode.MOUSE_MODE_HIDDEN
	
	if mode == Mode.IMAGE:
		_video.play()
	else:
		_audio.play()
	if mode == Mode.PARTICLE:
		_particle.screensaver_start()

	_fade_to(1.0)
func hide_screensaver() -> void:
	if not _is_showing:
		return
	_is_showing = false
	_idle_time = 0.0
	_fade_to(0.0, _finish_hide)


# 隐藏后的收尾处理
func _finish_hide() -> void:
	_video.stop()
	_audio.stop()
	_particle.screensaver_stop()
	visible = false
	Input.mouse_mode = _prev_mouse_mode


# 渐变动画封装
func _fade_to(target: float, on_complete: Callable = Callable()) -> void:
	if _tween and _tween.is_valid():
		_tween.kill()
	_tween = create_tween()
	_tween.tween_property(_root, "modulate:a", target, fade_time)
	if on_complete.is_valid():
		_tween.tween_callback(on_complete)


# 模式控制
func _apply_mode() -> void:
	_video.visible = (mode == Mode.IMAGE)
	_text_display.visible = (mode == Mode.TEXT)
	_particle.visible = (mode == Mode.PARTICLE)
	_update_text_metrics()


# 反向控制
func _apply_invert() -> void:
	if is_instance_valid(_video) and _video.material is ShaderMaterial:
		_video.material.set_shader_parameter("invert", invert)
	if _is_showing and mode == Mode.TEXT and _last_frame != -1:
		_decode_text_frame(_last_frame)
		_text_display.queue_redraw()
		_particle.set_invert(invert)


# 字符画数据读取
func _load_text_data() -> void:
	if not FileAccess.file_exists(text_data_path):
		return
	var f := FileAccess.open(text_data_path, FileAccess.READ)
	if f == null or f.get_buffer(8).get_string_from_ascii() != "BATXT010":
		push_error("文字数据损坏或格式不匹配！")
		return
	var _total_frames := f.get_32()
	_txt_cols = f.get_32()
	_txt_rows = f.get_32()
	_fps = f.get_32()
	_txt_bytes_per_frame = (_txt_cols * _txt_rows + 7) >> 3
	_txt_data = f.get_buffer(f.get_length() - f.get_position())
	f.close()


# 字符画数据渲染
func _advance_text_frame() -> void:
	if _txt_data.is_empty() or not _audio.playing:
		return
	var pos := _audio.get_playback_position()
	var frame := int(pos * float(_fps)) % (_txt_data.size() / _txt_bytes_per_frame)
	if frame == _last_frame:
		return
	_last_frame = frame
	_decode_text_frame(frame)
	_text_display.queue_redraw()


# 粒子模式帧推进：与文字模式同源，由音频播放位置换算帧号
func _advance_particle_frame() -> void:
	if not is_instance_valid(_particle) or _txt_data.is_empty() or not _audio.playing:
		return
	var pos := _audio.get_playback_position()
	var frame := int(pos * float(_fps)) % (_txt_data.size() / _txt_bytes_per_frame)
	if frame == _last_frame:
		return
	_last_frame = frame
	_particle.on_frame(frame)


# 字符画数据转换
func _decode_text_frame(frame: int) -> void:
	var start := frame * _txt_bytes_per_frame
	_current_lines.clear()
	var invert_flag := int(invert)
	
	for row in _txt_rows:
		var sb := ""
		for col in _txt_cols:
			var idx := row * _txt_cols + col
			var b := _txt_data[start + (idx >> 3)]
			var bit := (b >> (7 - (idx & 7))) & 1
			sb += "##" if (bit ^ invert_flag) else "  "
		_current_lines.append(sb)


## 尺寸变动时一次性计算文字排版参数
func _update_text_metrics() -> void:
	if _txt_cols == 0 or _txt_rows == 0 or not _text_display.is_inside_tree():
		return
	var vp_size := _text_display.size
	if vp_size.x <= 0.0 or vp_size.y <= 0.0:
		return
	
	var total_cols := _txt_cols * 2
	
	var probe_size := 32.0
	var probe_w := font.get_string_size("M", HORIZONTAL_ALIGNMENT_LEFT, -1, probe_size).x
	var probe_h := font.get_height(probe_size)
	if probe_w <= 0.0 or probe_h <= 0.0:
		return
	
	var scale_factor := minf(vp_size.x / (total_cols * probe_w), vp_size.y / (_txt_rows * probe_h))
	_font_size = probe_size * scale_factor
	var cw := font.get_string_size("M", HORIZONTAL_ALIGNMENT_LEFT, -1, _font_size).x
	_line_height = font.get_height(_font_size)
	
	_text_origin = (vp_size - Vector2(total_cols * cw, _txt_rows * _line_height)) * 0.5


# 最终绘制方法
func _on_text_draw() -> void:
	if _current_lines.is_empty():
		return
	for row in _txt_rows:
		_text_display.draw_string(
			font,
			Vector2(_text_origin.x, _text_origin.y + row * _line_height),
			_current_lines[row],
			HORIZONTAL_ALIGNMENT_LEFT,
			-1,
			_font_size,
			font_color
		)
