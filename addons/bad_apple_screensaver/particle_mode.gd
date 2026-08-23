@tool
## ============================================================================
## particle_mode.gd —— BadApple 粒子屏保模式 v2（网格追迹 + 点亮/湮灭火花 + 能量联动）
## ============================================================================
## 为什么从 v1 换到 v2：
##   v1 只从"变化像素"发射爆散火花，但形状本体没有任何粒子驻留承担画面 →
##   变化一多，整屏只剩乱飞的火花，Bad Apple 的形状感直接消失；
##   而冷暖两层的景深把"形状崩坏"放大了。这是纯帧差火花方案的天然天花板。
##
## v2 改为经典"粒子剪影"做法（YouTube 上粒子 Bad Apple 的原理），分三层：
##   ① 主体（形状保真）：把画面固定切成 grid_cols×grid_rows 个网格，每格一颗
##      "追迹粒子"。当前帧剪影盖到的网格 → 粒子目标 = 网格中心（点亮驻留）；
##      没盖到的网格 → 粒子目标 = 屏幕外隐藏点（飞出消失）。
##      粒子每帧向目标 lerp 收敛。静止帧粒子停驻 → 形状清晰呈形；
##      变形帧粒子从旧目标流向新目标 → 粒子感流动，且必然跟得上帧切换。
##   ② 点缀（点亮/湮灭分色）：对"这一帧翻转的像素"生成短命火花——
##      暗→亮（点亮）：淡黄，向外爆；亮→暗（湮灭）：淡蓝，微弱外散。
##      火花刻意做得小、淡、短命，只作点缀，绝不抢形状。
##   ③ 驱动（能量联动）：本帧翻转像素总数 = 运动能量，直接决定火花数量/速度。
##      Bad Apple 高潮段变化最猛 → 火花最多最猛；静帧 → 火花熄灭。
##
## 为什么自绘（Node2D._draw）而不是CPUParticles2D/GPUParticles2D：
##   本方案要求粒子"精确驻留到网格位置再跟随帧变化"，这是引擎粒子发射器
##   做不自然的事（发射器粒子位置由速度积分决定，无法轻易钉在目标点）。
##   自绘让粒子数量恒定、行为完全可控 → 这是"形状优先"最稳的实现。
##
## 接口与 v1 完全一致（configure / on_frame / screensaver_start / screensaver_stop / set_invert），
## 已按 v1 接入主屏保的话只需替换本文件。
## ============================================================================
extends Node2D

## ---------------------------------------------------------- 可调参数
@export var grid_cols: int = 48                       # 主体网格列（越大越细，48×36=1728粒）
@export var grid_rows: int = 36                       # 主体网格行
@export_range(0.05, 1.0) var convergence: float = 0.3 # 每帧向目标收敛比例；越小越"流动"，越大越跟手
@export var main_color := Color(0.96, 0.96, 1.0)      # 主体形状粒子（近白）
@export var light_color := Color(1.0, 0.90, 0.62)     # 点亮火花（淡黄）
@export var dark_color := Color(0.62, 0.78, 1.0)      # 湮灭火花（淡蓝）
@export var max_sparks_per_frame: int = 240           # 单帧火花上限（能量满时）
@export var max_active_sparks: int = 1500             # 场上火花总上限（防积压拖垮绘制）
@export var spark_lifetime: float = 0.5               # 火花寿命（秒）

## ---------------------------------------------------------- 独立预览
@export var auto_play: bool = false
@export_file("*.bin") var data_path: String = ""

## ---------------------------------------------------------- 数据（由 configure 喂入）
var _data := PackedByteArray()
var _cols := 0
var _rows := 0
var _fps := 30
var _bytes_per_frame := 0
var _total_frames := 0

## ---------------------------------------------------------- 运行时状态
var _prev_bits := PackedByteArray()        # 上一帧位图（bit 打包，布局与 bin 一致）
var _grid_light := PackedInt32Array()      # 每格是否被剪影覆盖（0/1），槽位=网格索引
var _p_pos: Array[Vector2] = []            # 追迹粒子当前位置，槽位恒定（=网格数）
var _targets: Array[Vector2] = []          # 每格目标：亮=网格中心 / 暗=屏幕外隐藏点
var _sparks: Array[Dictionary] = []        # 短命火花 {pos, vel, life, max_life, color, size}
var _spark_light: Color = Color(1.0, 0.90, 0.62)   # 供 set_invert 交换
var _spark_dark: Color = Color(0.62, 0.78, 1.0)
var _rect := Rect2()                       # 位图应占的屏幕区（保持 cols:rows，居中）
var _cell := Vector2.ONE                   # 位图像素的屏幕间距
var _dot_radius := 2.0                     # 主体粒子半径（随布局自动算出）
var _hide_pos := Vector2(0, 99999)         # 暗网格的隐藏目标（屏幕外）
var _rng := RandomNumberGenerator.new()
var _active := false
var _invert := false
var _acc := 0.0                            # 独立预览计时
var _auto_frame := -1
var _initialized = false


# ============================================================================
# 生命周期
# ============================================================================
func _ready() -> void:
	# 编辑器模式下不使用ready初始化
	if Engine.is_editor_hint(): return
	# 防止自己犯傻多次初始化
	if _initialized: return
	
	init_particle_mode()



func _process(delta: float) -> void:
	if not _active:
		return
	# —— 追迹粒子向目标收敛（用真实 delta，视觉更平滑；按 60fps 折算速率）——
	var t := clampf(convergence * delta * 60.0, 0.0, 1.0)
	for i in _p_pos.size():
		_p_pos[i] = _p_pos[i].lerp(_targets[i], t)
	# —— 火花：位移 + 减速 + 寿命衰减 ——
	for i in range(_sparks.size() - 1, -1, -1):
		var s: Dictionary = _sparks[i]
		s["life"] -= delta
		if s["life"] <= 0.0:
			_sparks.remove_at(i)
			continue
		s["pos"] += s["vel"] * delta
		s["vel"] = s["vel"].lerp(Vector2.ZERO, clampf(6.0 * delta, 0.0, 1.0))
	# —— 独立预览自推进帧号 ——
	if auto_play and not _data.is_empty():
		_acc += delta
		var nf := int(_acc * float(_fps))
		if nf != _auto_frame:
			_auto_frame = nf
			on_frame(nf)
	queue_redraw()


func _draw() -> void:
	if not _active or _p_pos.is_empty():
		return
	# —— 主体形状：只有被剪影盖到的网格才画，静止帧粒子停驻 = 形状定格 ——
	for i in _p_pos.size():
		if _grid_light[i] != 0:
			draw_circle(_p_pos[i], _dot_radius, main_color)
	# —— 火花：颜色乘以剩余寿命比例作淡出 ——
	for s in _sparks:
		var c: Color = s["color"]
		var k: float = s["life"] / s["max_life"]
		draw_circle(s["pos"], s["size"], Color(c.r, c.g, c.b, k))


func init_particle_mode():
	_rng.randomize()
	get_viewport().size_changed.connect(_recalc_rect)
	_recalc_rect()
	_spark_light = light_color
	_spark_dark = dark_color
	if auto_play and data_path != "":
		if load_data_from_path(data_path):
			screensaver_start()


# ============================================================================
# 数据接口（与 v1 / 主屏保完全一致）
# ============================================================================
func configure(data: PackedByteArray, cols: int, rows: int, fps: int) -> void:
	_data = data
	_cols = cols
	_rows = rows
	_fps = fps
	_bytes_per_frame = (_cols * _rows + 7) >> 3
	_total_frames = (_data.size() / _bytes_per_frame) if _bytes_per_frame > 0 else 0
	_prev_bits = PackedByteArray()
	_prev_bits.resize(_bytes_per_frame)
	_recalc_rect()


func load_data_from_path(path: String) -> bool:
	if not FileAccess.file_exists(path):
		push_error("PARTICLE: 找不到数据文件 ", path)
		return false
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	if f.get_buffer(8).get_string_from_ascii() != "BATXT010":
		f.close()
		push_error("PARTICLE: 数据格式不匹配（头部应为 BATXT010）")
		return false
	var total_frames := f.get_32()
	var cols := f.get_32()
	var rows := f.get_32()
	var fps := f.get_32()
	var data := f.get_buffer(f.get_length() - f.get_position())
	f.close()
	configure(data, cols, rows, fps)
	_total_frames = total_frames
	return true


# ============================================================================
# 播放控制
# ============================================================================
func screensaver_start() -> void:
	_active = true
	# 上一帧重置为"全黑"，第一帧的画面整体算作点亮
	_prev_bits = PackedByteArray()
	_prev_bits.resize(_bytes_per_frame)
	_sparks.clear()
	_grid_light.fill(0)
	# 开场：粒子随机撒满画面，随后向目标收敛 → "从全屏聚拢成形"
	for i in _p_pos.size():
		_p_pos[i] = _rect.position + Vector2(
			_rng.randf_range(0.0, _rect.size.x),
			_rng.randf_range(0.0, _rect.size.y))


func screensaver_stop() -> void:
	_active = false
	_sparks.clear()


func set_invert(enabled: bool) -> void:
	_invert = enabled
	# 粒子主体是发光点，没有黑白语义可反；
	# 反色实现为"点亮/湮灭的冷暖色对调"。
	_spark_light = dark_color if enabled else light_color
	_spark_dark = light_color if enabled else dark_color


# ============================================================================
# 核心：逐帧驱动（主脚本按音频位置换算帧号后调用）
# ============================================================================
func on_frame(frame: int) -> void:
	if _data.is_empty() or not _active or _bytes_per_frame == 0:
		return
	var f := posmod(frame, (_total_frames if _total_frames > 0 else 1))
	var start := f * _bytes_per_frame
	var cur := _data.slice(start, start + _bytes_per_frame)

	# —— 一次遍历：重建网格亮度 + 收集点亮/湮灭火花点 + 累计能量 ——
	var lit: Array[Vector2] = []     # 暗→亮 的像素（形状扩张处）
	var ext: Array[Vector2] = []     # 亮→暗 的像素（形状收缩处）
	var energy := 0
	_grid_light.fill(0)
	var total := _cols * _rows
	for idx in total:
		var by := idx >> 3
		var m := 1 << (7 - (idx & 7))
		var pc := (cur[by] & m) != 0        # 当前帧此像素亮？
		var pp := (_prev_bits[by] & m) != 0 # 上一帧此像素亮？
		if pc:
			var gx := (idx % _cols) * grid_cols / _cols
			var gy := (idx / _cols) * grid_rows / _rows
			_grid_light[gy * grid_cols + gx] = 1
			if not pp:
				lit.append(_pixel_cell(idx))
				energy += 1
		elif pp:
			ext.append(_pixel_cell(idx))
			energy += 1

	# —— 网格目标：亮=网格中心驻留，暗=飞出屏幕 ——
	var gcw := _rect.size.x / grid_cols
	var gch := _rect.size.y / grid_rows
	for i in _targets.size():
		if _grid_light[i] != 0:
			var gx := i % grid_cols
			var gy := i / grid_cols
			_targets[i] = _rect.position + Vector2(gx + 0.5, gy + 0.5) * Vector2(gcw, gch)
		else:
			_targets[i] = _hide_pos

	# —— 能量联动：翻了多少像素 = 运动多猛 = 火花多快多密 ——
	var er := clampf(float(energy) * 1.2 / float(max(total, 1)), 0.0, 1.0)
	var n_light := int(lerpf(24.0, float(max_sparks_per_frame), er))       # 点亮火花数
	var n_dark := int(lerpf(8.0, float(max_sparks_per_frame) * 0.32, er))  # 湮灭火花数
	_emit_sparks(_pick(lit, n_light), _spark_light, true, er)
	_emit_sparks(_pick(ext, n_dark), _spark_dark, false, er * 0.8)

	_prev_bits = cur


# ============================================================================
# 工具
# ============================================================================
## 均匀抽样 n 个点（保持空间分布，不会因为随机而聚成一团）
func _pick(points: Array[Vector2], n: int) -> Array[Vector2]:
	var out: Array[Vector2] = []
	if points.is_empty() or n <= 0:
		return out
	if points.size() <= n:
		return points
	var step := float(points.size()) / float(n)
	for i in n:
		out.append(points[int(float(i) * step)])
	return out


## 生成一批短命火花：向外爆（点亮）或微弱外散（湮灭），初速随能量 boost 放大
func _emit_sparks(points: Array[Vector2], color: Color, outward: bool, boost: float) -> void:
	for i in points.size():
		if _sparks.size() >= max_active_sparks:
			return
		var p: Vector2 = points[i]
		var ang := _rng.randf_range(0.0, TAU)
		var spd := _rng.randf_range(30.0, 90.0) * (1.0 + boost) * (1.0 if outward else 0.5)
		var life := _rng.randf_range(spark_lifetime * 0.4, spark_lifetime)
		_sparks.append({
			"pos": p,
			"vel": Vector2.from_angle(ang) * spd,
			"life": life,
			"max_life": life,
			"color": color,
			"size": _rng.randf_range(1.5, 3.5),
		})


## 位图像素中心 → 屏幕坐标
func _pixel_cell(idx: int) -> Vector2:
	var c := idx % _cols
	var r := idx / _cols
	return _rect.position + Vector2(c + 0.5, r + 0.5) * _cell


# ============================================================================
# 布局
# ============================================================================
func _recalc_rect() -> void:
	var vp := get_viewport().get_visible_rect()
	if _cols == 0 or _rows == 0:
		_rect = vp
		_cell = Vector2.ONE
		return
	# 保持位图 cols:rows 比例、居中、上下留 4% 边
	var s := minf(vp.size.x / float(_cols), vp.size.y / float(_rows)) * 0.96
	_rect = Rect2(
		vp.position + (vp.size - Vector2(_cols * s, _rows * s)) * 0.5,
		Vector2(_cols * s, _rows * s))
	_cell = Vector2(_rect.size.x / float(_cols), _rect.size.y / float(_rows))
	# 主体粒子半径：取网格角距的一半再略加大，让相邻粒子交叠成连续剪影
	_dot_radius = minf(_rect.size.x / grid_cols, _rect.size.y / grid_rows) * 0.55
	# 隐藏目标：画面正下方屏幕外（粒子"从形状底部流出消失"）
	_hide_pos = Vector2(_rect.position.x + _rect.size.x * 0.5, _rect.position.y + _rect.size.y + 120.0)
	_build_grid()


func _build_grid() -> void:
	var n := grid_cols * grid_rows
	_grid_light.resize(n)
	_grid_light.fill(0)
	_p_pos.resize(n)
	_targets.resize(n)
