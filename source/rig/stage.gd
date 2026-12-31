extends Node3D
## 构建入口。以原项目的 60 Hz 驱动，向像素编译器提供静态三角面与每个骨段的变换。
## 中间数据仅在构建目录中存在，桌宠里不含网格、关节或 Godot 运行库。

const Actor = preload("actor.gd")
const Turn = preload("turn.gd")
const Flight = preload("flight.gd")
const DT := 1.0 / 60.0
const CENTER := 0.38

var actor: Actor
var output: FileAccess
var stand: Dictionary
var frames := 0
var header := 0


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1:
		print("Build with build.ps1 in the pet directory.")
		get_tree().quit(1)
		return
	output = FileAccess.open(args[0], FileAccess.WRITE)
	if output == null:
		get_tree().quit(2)
		return
	await _new_actor()
	_meshes()
	_rest_clips()
	_contact_clips()
	stand = actor.poses.duplicate()
	_jump_clip()
	await _standing_clip()
	_turn(0.0)
	for speed in Turn.ENTRY_SPEEDS:
		_turn(speed)
	# 同档的各条路径共用起步和匀速部分，只在刹车时刻分叉。
	for ticks in [15, 21, 30, 42, 57, 75, 96, 120, 147, 180, 219, 267]:
		await _path(1, actor.walk_speed, ticks)
	for ticks in [72, 86, 102, 124, 150, 180, 216, 258, 308, 368, 438, 510]:
		await _path(2, actor.cruise_speed, ticks)
	for ticks in [96, 112, 132, 156, 184, 218, 258, 306]:
		await _path(3, actor.run_speed, ticks)
	output.store_32(0)
	output.close()
	get_tree().quit()


func _new_actor() -> void:
	if actor != null:
		actor.free()
	actor = Actor.new()
	add_child(actor)
	for i in 15:
		await get_tree().physics_frame
		actor.advance(DT, Vector3.ZERO)


func _meshes() -> void:
	output.store_32(actor.parts.size())
	for label: String in actor.parts:
		var arrays: Array = actor.parts[label]
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
		var kind := 2 if label.begins_with("Wing") else 0
		if label == "Head":
			kind = 1
		if label == "Neck":
			kind = 3
		output.store_32(kind)
		output.store_32(vertices.size())
		output.store_buffer(vertices.to_byte_array())
		output.store_buffer(colors.to_byte_array())
		if kind == 2:
			output.store_buffer(Actor.tucked_wing(vertices).to_byte_array())


func _begin(fps: int, gait := 0, cut := 0) -> void:
	output.store_32(fps)
	output.store_32(gait)
	output.store_32(cut)
	header = output.get_position()
	output.store_32(0)
	frames = 0


func _finish() -> void:
	var end := output.get_position()
	output.seek(header)
	output.store_32(frames)
	output.seek(end)


func _frame(pose: Dictionary, lid := 0, bubble := -1.0, turn_phase := -1.0, travel := 0.0,
		flight_phase := -1.0) -> void:
	var base := Transform3D(actor.basis, actor.basis.x * CENTER)
	if flight_phase >= 0.0:
		output.store_float(travel)
		output.store_float(flight_phase)
	elif turn_phase >= 0.0:
		# 画幅偏移只给长尾留边，与沿任务栏的实际位移分别存储。
		var middle: Transform3D = pose["Tail4"]
		base = Transform3D(Basis.IDENTITY, Vector3.LEFT * CENTER * middle.basis.x.x)
		output.store_float(travel)
		output.store_float(turn_phase)
	else:
		output.store_float(actor.position.x + CENTER - base.origin.x)
		output.store_float(actor.gait.phase)
	output.store_float(base.origin.x)
	output.store_32(lid)
	output.store_float(bubble)
	var data := PackedVector3Array()
	for label: String in actor.parts:
		var p: Transform3D = base * pose[label]
		data.append(p.basis.x)
		data.append(p.basis.y)
		data.append(p.basis.z)
		data.append(p.origin)
	output.store_buffer(data.to_byte_array())
	frames += 1



func _pulse(t: float, start: float, peak: float, end: float) -> float:
	return smoothstep(start, peak, t) * (1.0 - smoothstep(peak, end, t))


func _rest_clips() -> void:
	_begin(8)
	for i in 64:
		_frame(actor.resting(1.0, 0.0, TAU * i / 64.0), 2 if i in [21, 48] else 0)
	_finish()

	# 先打个盹，短暂睁眼，再把头收回肘前。尾巴慢一拍跟进。
	_begin(16)
	for i in 48:
		var t := i / 47.0
		var tuck := smoothstep(0.23, 0.90, t)
		var nod := -0.105 * _pulse(t, 0.0, 0.19, 0.40) - 0.066 * _pulse(t, 0.39, 0.64, 0.98)
		var lid := 2 if t >= 0.52 or i in [8, 9] else (1 if t > 0.36 or i == 7 else 0)
		_frame(actor.resting(1.0, tuck, 0.0, smoothstep(0.34, 1, t),
				0.035 * _pulse(t, 0.61, 0.85, 1.0), nod), lid)
	_finish()

	_begin(6)
	for i in 24:
		var t := i / 24.0
		_frame(actor.resting(1.0, 1.0, TAU * t, 1.0), 2)
	_finish()

	# 苏醒有自己的时间线。半睁眼，头先离开翅膀，伸颈，再放松尾根。
	_begin(20)
	for i in 40:
		var t := i / 39.0
		var lift := 0.17 * _pulse(t, 0.13, 0.43, 0.74) + 0.13 * _pulse(t, 0.56, 0.80, 1.0)
		var lid := 2 if i < 4 or i == 11 else (1 if i < 8 or i == 12 else 0)
		_frame(actor.resting(1.0, 1.0 - smoothstep(0.19, 0.80, t), 0.0,
				1.0 - smoothstep(0.41, 1.0, t), -0.03 * _pulse(t, 0.3, 0.67, 1.0), lift), lid)
	_finish()

	_begin(20)
	for i in 24:
		var t := i / 23.0
		_frame(actor.resting(1.0 - smoothstep(0.14, 1.0, t), 0, 0, 0,
				0.06 * _pulse(t, 0.0, 0.16, 0.37), 0.17 * _pulse(t, 0, 0.26, 0.74),
				1.0 - smoothstep(0.0, 0.83, t)))
	_finish()
	_begin(20)
	for i in 33:
		var t := i / 32.0
		# 重心到达地面后，胸腹羽毛短暂压缩再回弹。尾尖最后落下。
		var press := 0.094 * _pulse(t, 0.59, 0.76, 0.90) - 0.023 * _pulse(t, 0.76, 0.90, 1.0)
		_frame(actor.resting(smoothstep(0.0, 0.78, t), 0, 0, 0, press,
				-0.12 * _pulse(t, 0.38, 0.76, 1.0), smoothstep(0.19, 1.0, t)))
	_finish()


# 注视和抚摸共用头颈方向图集，与躯干分层，避免为每个朝向存放整套呼吸。
func _contact_clips() -> void:
	# 用固定睡姿的鼻孔作为气泡的出发点，与抚摸引起的头部位移分开。
	var sleeping := actor.resting(1.0, 1.0, 0.0, 1.0)
	_begin(6)
	for i in 24:
		_frame(sleeping, 2, i / 24.0)
	_finish()

	for stroke in [0.0, 1.0]:
		for bend in 5:
			_begin(8)
			for i in 64:
				_frame(actor.resting(1.0, 0.0, TAU * i / 64.0,
						0.0, 0.0, 0.0, -1.0, stroke, bend / 4.0))
			_finish()

	var base := actor.resting(1.0, 0.0, 0.0)
	_begin(1)
	for row in 15:
		for col in 21:
			_frame(actor.gaze(base, 0.10 + 0.14 * col, -0.70 + 0.12 * row))
	_finish()

	for level in range(1, 6):
		_begin(6)
		var amount := smoothstep(0.0, 1.0, float(level) / 5.0)
		for i in 24:
			var t := i / 24.0
			_frame(actor.resting(1.0, 1.0, TAU * t, 1.0, 0.0, 0.0, -1.0, amount), 2)
		_finish()


# 进出巢分别求解，另烘焙单独头骨作为透明托盘图标。
func _jump_clip() -> void:
	for outwards in [false, true]:
		var flight := Flight.new(outwards)
		_begin(Flight.FPS)
		for i in Flight.FRAMES:
			var t := float(i) / (Flight.FRAMES - 1)
			var pose := flight.sample(actor, t)
			var blink := (t > 0.72 and t < 0.79) if outwards else t > 0.54
			_frame(pose, 2 if blink else 0, flight.fold, -1.0, flight.travel, t)
		_finish()
	_begin(1)
	_frame(actor.resting(1.0, 0.0, 0.0))
	_finish()


# 到点后继续驱动原角色的零速姿势，首尾与停步和下蹲共用同一姿势。
func _standing_clip() -> void:
	var upright: Array[Dictionary] = []
	_begin(12)
	for i in 300:
		if i % 5 == 0:
			var pose := _neutral(smoothstep(260.0, 295.0, float(i)))
			upright.append(pose)
			_frame(pose, 2 if actor.eyes.scale.y < 0.60 else 0)
		await get_tree().physics_frame
		actor.advance(DT, Vector3.ZERO)
	_finish()
	# 站立观察期间循环播放呼吸与摆尾，观察结束后才会进入下蹲。
	for bend in 5:
		_begin(12)
		for pose in upright:
			_frame(actor.standing_torso(pose, bend / 4.0))
		_finish()


func _neutral(t: float) -> Dictionary:
	var result := {}
	for label: String in actor.parts:
		result[label] = actor.poses[label].interpolate_with(stand[label], smoothstep(0, 1, t))
	return result


func _turn(speed: float) -> void:
	# 保持 30 帧/秒，原地 1.60 秒，行进中约 1.23 秒。最后一拍直接接新方向的步态。
	var count := Turn.MOVING_FRAMES if speed > 0 else Turn.STANDING_FRAMES
	_begin(Turn.FPS)
	for i in count:
		var t := float(i) / (count - 1)
		var pose := Turn.sample(t, speed)
		if speed == 0.0 and i == 0:
			pose = stand
		_frame(pose, 0, -1.0, fposmod(0.43 + 1.08 * t, 1.0), Turn.travel(t, speed))
	_finish()


func _path(gait: int, speed: float, ticks: int) -> void:
	await _new_actor()
	var stride := 3 if gait == 1 else 2
	_begin(60 / stride, gait, ticks / stride)
	var brake := ceili(speed / actor.acceleration * 60.0)
	var duration := ticks + ceili((brake + 42.0) / stride) * stride
	for i in duration:
		await get_tree().physics_frame
		actor.advance(DT, Vector3.RIGHT * speed if i < ticks else Vector3.ZERO)
		if i % stride == stride - 1:
			var t := (i - duration + 19.0) / 18.0
			_frame(_neutral(t) if t > 0.0 else actor.poses, 2 if actor.eyes.scale.y < 0.60 else 0)
	_finish()
