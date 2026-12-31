extends CharacterBody3D
## 角色坐标系以 +X 为前方、+Y 为上方、+Z 为右侧。长度用米，角度用弧度。

const Gait = preload("gait.gd")
const LegIK = preload("leg_ik.gd")
const Plumage = preload("plumage.gd")
const Geometry = preload("geometry.gd")

const STANDING_HEIGHT := 0.875
const WALK_HEIGHT := 0.868
const RUN_HEIGHT := 0.846
const HIP_HALF_WIDTH := 0.102
const NECK_BASE := Vector3(0.55, 0.015, 0)
const NECK_LENGTH := 0.50

@export var walk_speed := 1.14
@export var cruise_speed := 4.5
@export var run_speed := 7.68
@export var acceleration := 6.5
@export var turn_rate := 4.8

var gait := Gait.new()
var rig := Skeleton3D.new()
var poses: Dictionary[String, Transform3D] = {}
var eyes: MeshInstance3D

var elapsed := 0.0
var yaw_rate := 0.0
var bank := 0.0
var _desired_velocity := Vector3.ZERO
var _guide_rate := 0.0
var look_yaw := 0.0
var slope := 0.0

var tail_angle := 0.0
var tail_rate := 0.0


#region 运动控制

func _ready() -> void:
	_build_skeleton()


func advance(dt: float, desired_velocity: Vector3) -> void:
	elapsed += dt
	if poses.is_empty():
		gait.place_feet(global_transform, ground)
	# 连续引导时估计指令方向的转速。切换按键造成的大角度跳变只更新目标。
	var change := _desired_velocity.signed_angle_to(desired_velocity, Vector3.UP)
	var guide := change / dt if absf(change) <= turn_rate * dt else 0.0
	_guide_rate = lerpf(_guide_rate, guide, 1.0 - exp(-16.0 * dt)) if guide != 0 else 0.0
	_desired_velocity = desired_velocity
	var previous := global_transform
	_prepare_turn(dt)
	_move_body(dt)
	_measure_support(previous)

	# 碰撞后的实测速度决定步态，避免身体停住了脚还在走。
	var ground_velocity := get_real_velocity().slide(Vector3.UP)
	gait.sprint = smoothstep(cruise_speed, maxf(run_speed, cruise_speed + 0.1), ground_velocity.length())
	gait.update(dt, global_transform, ground_velocity, yaw_rate, _heading_error(basis.x),
			ground, _predict_body, desired_velocity.is_zero_approx())
	_animate(dt)


func _prepare_turn(dt: float) -> void:
	var speed := _desired_velocity.length()
	if gait.pivot != null:
		# 中途松键、改向或起跑时，将当前摆动交回常规步态。
		var goal := gait.pivot.finish.basis.x
		if speed < 0.06 or speed > 1.65 or absf(_heading_error(goal)) > 0.25:
			gait.cancel_turn(dt)
		return

	var horizontal := velocity.slide(Vector3.UP)
	var angle := _heading_error(basis.x)
	if speed < 0.06 or speed > 1.65 or horizontal.length() > 1.65:
		return
	if absf(angle) < Gait.TURN_STEP or absf(yaw_rate) > 0.25 or turn_rate <= 0:
		return
	if absf(_guide_rate) > 0.01:
		return
	if gait.feet[0].progress < 1.0 or gait.feet[1].progress < 1.0:
		# 先接稳已经迈出的脚，避免在半空反打膝盖。
		_desired_velocity = Vector3.ZERO
		return
	gait.begin_turn(global_transform, horizontal, _desired_velocity, angle,
			turn_rate, LegIK.TOES + LegIK.TIP, dt, ground)


func _measure_support(previous: Transform3D) -> void:
	if poses.is_empty():
		return

	# 支撑趾根留在原地，髋已随身体前移。用这段新距离决定本帧是否离地。
	for foot in gait.feet:
		if foot.progress < 1.0:
			continue
		var suffix := str(foot.side)
		var hip := to_global(poses["Thigh" + suffix].origin)
		var toe := previous * poses["Toes" + suffix].origin
		foot.extension = hip.distance_to(toe) / LegIK.LEG_REACH


func _heading_error(forward: Vector3, desired := _desired_velocity) -> float:
	if desired.is_zero_approx():
		return 0.0
	return forward.signed_angle_to(desired.normalized(), Vector3.UP)


func _steer(
		dt: float, forward: Vector3, horizontal: Vector3, rate: float,
		desired := _desired_velocity, ahead := 0.0
) -> float:
	# 提前减速，给当前角速度留出刹停距离。反打方向时先卸掉原来的转速。
	var error := _heading_error(forward, desired)
	var brake := Gait.YAW_ACCEL * dt * 0.5
	var stop_rate := sqrt(brake * brake + 2.0 * Gait.YAW_ACCEL * absf(error)) - brake
	var speed := horizontal.length()
	var limit := minf(turn_rate, acceleration / maxf(speed, 0.01))
	var target := signf(error) * minf(limit, stop_rate)
	if speed > walk_speed:
		var drift := horizontal.signed_angle_to(forward, Vector3.UP)
		var room := maxf(0, 0.32 - signf(target) * drift)
		target = clampf(target, -room * 10.0, room * 10.0)
	# 先用支撑余量约束目标转速，再限制实际角加速度。换脚也不能瞬间刹停。
	target = gait.limit_turn(forward, target, ahead)
	return move_toward(rate, target, Gait.YAW_ACCEL * dt)


func _drive(dt: float, forward: Vector3, horizontal: Vector3, desired := _desired_velocity) -> Vector3:
	var speed := maxf(0, forward.dot(desired))
	return horizontal.move_toward(forward * speed, acceleration * dt)


func _move_body(dt: float) -> void:
	var horizontal := velocity.slide(Vector3.UP)
	var vertical_speed := minf(0, velocity.y - 9.81 * dt)
	var look_target := clampf(_heading_error(basis.x), -0.69, 0.69)
	look_yaw = lerpf(look_yaw, look_target, 1 - exp(-9 * dt))

	var step := gait.pivot
	if step != null:
		var previous := step.center()
		var angle := step.heading()
		step.elapsed = minf(step.duration, step.elapsed + dt)
		if step.duration - step.elapsed < 0.00001:
			step.elapsed = step.duration
		yaw_rate = (step.heading() - angle) / dt
		velocity = (step.center() - previous) / dt
	else:
		yaw_rate = _steer(dt, basis.x, horizontal, yaw_rate)
		velocity = _drive(dt, basis.x.rotated(Vector3.UP, yaw_rate * dt), horizontal)

	rotate_y(yaw_rate * dt)
	velocity.y = vertical_speed
	move_and_slide()


# 推演时沿用实际转速和转向加速度。只在当前支撑脚换下前使用它的约束。
func _predict_body(seconds: float) -> Transform3D:
	var pose := global_transform
	if seconds <= 0:
		return pose
	var horizontal := get_real_velocity().slide(Vector3.UP)
	var rate := yaw_rate
	var steps := ceili(seconds * 30.0)
	var dt := seconds / steps
	for i in steps:
		var desired := _desired_velocity.rotated(Vector3.UP, _guide_rate * (i + 1) * dt)
		rate = _steer(dt, pose.basis.x, horizontal, rate, desired, i * dt)
		pose.basis = pose.basis.rotated(Vector3.UP, rate * dt)
		var next := _drive(dt, pose.basis.x, horizontal, desired)
		pose.origin += (horizontal + next) * (0.5 * dt)
		horizontal = next
	return pose


func ground(point: Vector3) -> Vector3:
	var offset := Vector3.UP * 2
	var ray := PhysicsRayQueryParameters3D.create(point + offset, point - offset, 1)
	var hit := get_world_3d().direct_space_state.intersect_ray(ray)
	return (hit.position if hit else point) + Vector3.UP * Gait.SOLE


#endregion


#region 躯干与骨盆

# 每帧先求躯干位姿，再从躯干向各条骨链展开。
func _animate(dt: float) -> void:
	var cycle := TAU * gait.phase
	var breath := sin(3.1 * elapsed)
	# 左脚离地为零相位。步行时对侧已承重，跑步时需先经过腾空期。
	var run_duty := lerpf(Gait.RUN_DUTY, Gait.SPRINT_DUTY, gait.sprint)
	var support_center := lerpf(0.5 * (1.0 - Gait.WALK_DUTY), 0.5 * (1.0 - run_duty), gait.run)
	var support_phase := cycle - TAU * support_center
	var rise := _hip_rise(support_phase)
	var body := _body_pose(dt, cycle, support_phase, breath, rise)

	_pose("Body", body)
	_animate_head(body, breath, rise)
	_animate_tail(body, cycle, dt)

	for foot in gait.feet:
		_animate_wing(body, foot.side, cycle)
		_animate_leg(body, foot)


func _hip_rise(support_phase: float) -> float:
	# 走路时越过支撑脚达到最高点。跑步时承重下沉，蹬离后到达最高点。
	var swing := minf(gait.feet[0].progress, gait.feet[1].progress)
	var walk_rise := -0.026 * cos(TAU * swing)
	var load := 0.5 + 0.5 * cos(2.0 * support_phase)
	var run_rise := lerpf(0.034, -0.044 - 0.009 * gait.sprint, load)
	return lerpf(walk_rise, run_rise, gait.run) * gait.activity


func _body_pose(dt: float, cycle: float, support_phase: float, breath: float, rise: float) -> Transform3D:
	var normal := get_floor_normal() if is_on_floor() else Vector3.UP
	var ground_pitch := asin(clampf(-normal.dot(basis.x), -0.4, 0.4))
	slope = lerpf(slope, ground_pitch, 1 - exp(-9 * dt))

	var moving_height := lerpf(WALK_HEIGHT, RUN_HEIGHT, gait.run)
	var height := lerpf(STANDING_HEIGHT, moving_height, gait.activity) + rise + 0.004 * breath
	var sway := lerpf(0.043, 0.024, gait.run) * gait.activity * cos(support_phase)

	# 按向心加速度向弯内倾斜，同时把骨盆移向弯内。原地转身只保留轻微侧倾。
	var speed := get_real_velocity().slide(Vector3.UP).length()
	var lean := -atan2(speed * yaw_rate, 9.81) * 0.55 - 0.018 * yaw_rate
	bank = lerpf(bank, clampf(lean, -0.32, 0.32), 1.0 - exp(-8.0 * dt))
	var pelvis := Vector3(0, height, sway + 0.15 * sin(bank))

	# 保持旋转次序，分别控制转弯侧倾、左右扭动和躯干前俯。
	var roll := Basis(Vector3.RIGHT, bank)
	var yaw := Basis(Vector3.UP, 0.055 * gait.activity * sin(cycle))
	var pitch_angle := -0.03 + 0.64 * slope - 0.10 * gait.run - 0.045 * gait.sprint + 0.012 * breath
	var pitch := Basis(Vector3.BACK, pitch_angle)

	return Transform3D(roll * yaw * pitch, pelvis)


#endregion


#region 头颈与双翼

func _animate_head(body: Transform3D, breath: float, rise: float) -> void:
	var idle_scan := sin(elapsed * 1.4) * 0.24 * (1 - gait.activity)
	var gaze := Basis(Vector3.UP, idle_scan + look_yaw)

	# 由颈部俯仰吸收一小部分起伏，头始终接在颈端。
	var nod := breath * 0.026 - 0.22 * rise / NECK_LENGTH
	var neck_pitch := 0.39 - 0.17 * gait.run + slope * 0.42 + nod
	var neck_basis := gaze * Basis(Vector3.BACK, neck_pitch) * Basis(Vector3.RIGHT, bank * 0.5)
	var neck := Transform3D(neck_basis, body * NECK_BASE)
	_pose("Neck", neck)

	var head_position := neck * (Vector3.RIGHT * NECK_LENGTH)
	var head_pitch := 0.032 * sin(elapsed * 2.3) - 0.14 + 0.08 * gait.run + 0.23 * slope
	var head_basis := gaze * Basis(Vector3.BACK, head_pitch + nod * 0.55) * Basis(Vector3.RIGHT, bank * 0.3)
	_pose("Head", Transform3D(head_basis, head_position))

	const BLINK_PERIOD := 3.75
	var blink_time := fmod(elapsed + 1.8, BLINK_PERIOD) - BLINK_PERIOD / 2
	eyes.scale.y = clampf(absf(blink_time) * 18, 0.045, 1.0)


func _animate_wing(body: Transform3D, side: int, cycle: float) -> void:
	var spread := 0.16 + gait.run * 0.58
	var flap := 0.075 * sin(cycle * 2) * gait.activity
	var rotation_offset := Basis(Vector3.RIGHT, -side * (spread + flap))

	var shoulder := body * Vector3(0.47, 0.045, 0.152 * side)
	_pose("Wing" + str(side), Transform3D(body.basis * rotation_offset, shoulder))


#endregion


#region 后肢与足部

func _animate_leg(body: Transform3D, foot: Gait.Foot) -> void:
	var hip := body * Vector3(0, 0, HIP_HALF_WIDTH * foot.side)
	# 锁定落点后若突然刹车，着地瞬间把跨得过远的目标收回可达圆内。
	if foot.just_landed:
		var center := to_global(hip)
		var gap := foot.position - center
		if gap.length() > LegIK.LEG_REACH:
			var radius := sqrt(maxf(0, LegIK.LEG_REACH**2 - gap.y**2))
			foot.position = ground(center + gap.slide(Vector3.UP).limit_length(radius))

	var base := ground(foot.position)
	var tip := ground(foot.position + foot.facing * (LegIK.TOES + LegIK.TIP))
	var facing := basis.inverse() * (tip - base).normalized()
	var leg := LegIK.solve(hip, to_local(foot.position), facing, foot, body.basis.z)

	var suffix := str(foot.side)
	_pose("Thigh" + suffix, Geometry.frame(leg.hip, leg.knee - leg.hip, leg.thigh_side))
	_pose("Shin" + suffix, Geometry.frame(leg.knee, leg.ankle - leg.knee, leg.lower_side))
	_pose("Ankle" + suffix, Geometry.frame(leg.ankle, leg.toe - leg.ankle, leg.lower_side))
	var side := facing.cross(Vector3.UP).normalized()
	_pose("Toes" + suffix, Geometry.frame(leg.toe, leg.hinge - leg.toe, side))
	_pose("Tip" + suffix, Geometry.frame(leg.hinge, leg.tip - leg.hinge, side))


#endregion


#region 尾部动力学

func _animate_tail(body: Transform3D, cycle: float, dt: float) -> void:
	# 弹簧只处理转向滞后和回摆，避免高速迈步时把步频摆动滤掉。
	const STIFFNESS := 90.0
	const DAMPING := 11.0
	const TURN_LAG := -0.23
	var target_angle := clampf(TURN_LAG * yaw_rate, -0.58, 0.58)
	var stride := lerpf(0.23, 0.16, gait.run) * gait.activity
	var idle := 1.0 - gait.activity

	var angular_acceleration := STIFFNESS * (target_angle - tail_angle) - DAMPING * tail_rate
	tail_rate += dt * angular_acceleration
	tail_angle += dt * tail_rate

	# 沿尾根到尾尖逐段累加，每段末端是下一段的起点。
	var joint := body.origin - body.basis.x * 0.16
	for index in Plumage.TAIL_COUNT:
		var fraction := float(index) / (Plumage.TAIL_COUNT - 1)
		var wave := stride * sin(cycle - 1.55 * fraction)
		wave += idle * (0.085 * sin(elapsed * 1.7) + 0.08 * sin(elapsed * 2.5 - 3 * fraction))
		var yaw := (tail_angle + wave) * (0.26 + fraction)
		var pitch := 0.085 * sin(4.7 * fraction - 0.65) - 0.20 * fraction**3 - slope * 0.42 + 0.07 * gait.run

		var axis := Vector3(-cos(pitch), sin(pitch), 0).rotated(Vector3.UP, yaw)
		_pose("Tail%d" % index, Geometry.frame(joint, axis, Vector3.FORWARD))
		joint += axis * Plumage.LINK


#endregion


#region 骨骼绑定与位姿写入

func _build_skeleton() -> void:
	rig.name = "Skeleton3D"
	add_child(rig)

	_bind("Body", "", Plumage.torso())
	_bind("Neck", "Body", Plumage.neck())

	var skull := _bind("Head", "Neck", Plumage.head())
	eyes = Plumage.eyes().build(skull)
	eyes.position.y = 0.039

	for i in Plumage.TAIL_COUNT:
		var parent := "Body" if i == 0 else "Tail%d" % (i - 1)
		_bind("Tail%d" % i, parent, Plumage.tail(i))

	for foot in gait.feet:
		var suffix := str(foot.side)
		_bind("Wing" + suffix, "Body", Plumage.wing(foot.side))
		_bind("Thigh" + suffix, "Body", Plumage.thigh())
		_bind("Shin" + suffix, "Thigh" + suffix, Plumage.shin())
		_bind("Ankle" + suffix, "Shin" + suffix, Plumage.shank())
		_bind("Toes" + suffix, "Ankle" + suffix, Plumage.toes(foot.side))
		_bind("Tip" + suffix, "Toes" + suffix, Plumage.toe_tips())


func _bind(label: String, parent: String, geometry: Geometry) -> BoneAttachment3D:
	var bone := rig.add_bone(label)
	if parent != "":
		rig.set_bone_parent(bone, rig.find_bone(parent))

	var mount := BoneAttachment3D.new()
	mount.name = label
	rig.add_child(mount)
	mount.bone_idx = bone
	geometry.build(mount)
	return mount


# 先在角色坐标系中解出所有关节，再转成父骨骼坐标。
func _pose(label: String, pose: Transform3D) -> void:
	var index := rig.find_bone(label)
	var parent := rig.get_bone_parent(index)

	var local := pose
	if parent >= 0:
		local = poses[rig.get_bone_name(parent)].inverse() * pose

	if not poses.has(label):
		rig.set_bone_rest(index, local)
	poses[label] = pose
	rig.set_bone_pose(index, local)

#endregion
