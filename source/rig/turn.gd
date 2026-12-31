extends RefCounted
## 桌宠专用的半圈转身。+Z 朝向观察者。身体随转身轨迹移动，足尖落点留在地面。
## 一共九个关键姿势，依次是起势、看、提脚、跨、接重、换脚、落脚、回摆、蹬离。
## 只在构建时插值。两脚落点由下面的动作表指定，IK 只负责保持骨长。

const Rig = preload("raptor/raptor.gd")
const Geometry = Rig.Geometry
const Leg = Rig.LegIK
const ENTRY_SPEEDS := [1.14, 2.8, 4.5, 6.1, 7.68]
const FPS := 30
const STANDING_FRAMES := 48
const MOVING_FRAMES := 37
const TRAVEL_SPAN := 0.90  # 保留原动作的惯性距离与落脚范围
const PIVOT := 0.40


# 沿任务栏的水平位移。前四成用入弯速度减速，支撑点换边后反向蹬出。
# 转体放慢后把多出的时间留在换重心附近。入弯和蹬离的速度不变，
# 两段在最远点的水平速度都为零，头、腿和躯干仍在转动。
static func travel(t: float, speed: float) -> float:
	var duration := float(MOVING_FRAMES - 1) / FPS
	var exponent := 2.0 * duration / TRAVEL_SPAN
	var u := minf(t / PIVOT, 1.0)
	var v := maxf((t - PIVOT) / (1.0 - PIVOT), 0.0)
	var exit_speed := minf(1.56, 0.6 * speed)
	var approach := speed * PIVOT * (1.0 - pow(1.0 - u, exponent))
	var departure := exit_speed * (1.0 - PIVOT) * pow(v, exponent)
	return 0.5 * TRAVEL_SPAN * (approach - departure)

# 朝向（度）依次为骨盆、颈部、头部。视线先越过正面，躯干再跟上。
const YAW := [
	Vector3(0, 0, 0), Vector3(3, 16, 43), Vector3(20, 55, 97),
	Vector3(56, 100, 142), Vector3(103, 145, 173), Vector3(147, 172, 183),
	Vector3(173, 183, 182), Vector3(181, 181, 180), Vector3(180, 180, 180),
]
# 俯仰（度）依次为背线、颈部、头部。
const PITCH := [
	Vector3(-2, 23, -6), Vector3(-3, 27, -5), Vector3(-6, 28, -8),
	Vector3(-4, 24, -10), Vector3(-6, 23, -12), Vector3(-4, 24, -8),
	Vector3(-2, 26, -6), Vector3(-3, 23, -8), Vector3(-2, 22, -8),
]
# 髋点位置（米）。脚尖锁在地面上，重心在两个支撑点之间交接。
const HIP := [
	Vector3(0, .877, 0), Vector3(.021, .842, -.038), Vector3(.045, .793, -.064),
	Vector3(.037, .838, -.028), Vector3(-.019, .774, .012), Vector3(-.052, .830, .010),
	Vector3(-.027, .853, .042), Vector3(.038, .806, .054), Vector3(0, .844, .026),
]
# 尾根和尾尖各自的方向，第三列是整条尾巴的抬起角。末端有一次小幅回摆。
const TAIL := [
	Vector3(0, 0, 0), Vector3(1, -3, 1), Vector3(14, 2, 4),
	Vector3(45, 18, 3), Vector3(88, 47, 6), Vector3(133, 93, 4),
	Vector3(166, 150, 1), Vector3(183, 189, -2), Vector3(180, 180, 0),
]


static func _key(track: Array, t: float) -> Vector3:
	var last := track.size() - 1
	var f := t * last
	var i := mini(floori(f), last - 1)
	var p: Vector3 = track[i]
	return p.cubic_interpolate(track[i + 1], track[maxi(i - 1, 0)], track[mini(i + 2, last)], f - i)


static func _rotation(yaw: float, pitch: float, roll := 0.0) -> Basis:
	return Basis(Vector3.UP, -deg_to_rad(yaw)) * Basis(Vector3.BACK, deg_to_rad(pitch)) * Basis(Vector3.RIGHT, deg_to_rad(roll))


static func _leg(pose: Dictionary, t: float, side: int, yaw: float, pelvis: Transform3D, speed: float) -> void:
	var foot := Rig.Gait.Foot.new(side)
	var shift := travel(t, speed)
	var running := smoothstep(1.3, 3.2, speed)
	var tip: Vector3
	var angle: float
	var roll: float
	if side == 1:
		# 近脚向镜头侧画弧，先落在身体下方。第二只脚落地后才放开趾尖。
		var step := smoothstep(.09, .43, t)
		var arc := sin(PI * step)
		var push := smoothstep(.79, 1.0, t)
		tip = Vector3(.422, 0, .114).lerp(Vector3(-.145, 0, .055), step)
		tip += Vector3(.035, .108, .242) * arc
		# 先从支撑脚上方经过，再把脚提向下一落点。仅摆动期间改变脚印。
		var lift_x := -travel(minf(.09, t), speed)
		tip.x += lerpf(lift_x, travel(.43, speed) - shift, step)
		tip.x += .15 * running * arc
		tip = tip.lerp(Vector3(.092, .012, -.114), push)
		tip.y += .041 * sin(PI * push)
		angle = 114 * step + 49 * smoothstep(.43, .81, t) + 17 * push
		roll = 34 * arc + 48 * smoothstep(.68, .92, t) - 12 * push
		roll += running * 42 * smoothstep(.01, .10, t) * (1.0 - smoothstep(.10, .24, t))
	else:
		# 远脚先以趾尖为支点，等近脚承重后从外侧跨向新方向。
		var step := smoothstep(.44, .78, t)
		var arc := sin(PI * step)
		tip = Vector3(.062, 0, -.114).lerp(Vector3(-.457, 0, .114), step)
		tip += Vector3(.270, .124, .085) * arc
		# 快跑时远脚还在空中。它向前跨出接住惯性，落下后锁住趾尖。
		var plant := smoothstep(0.0, .17, t)
		var anchor := travel(PIVOT, speed) * running
		var brace := anchor - shift
		if t < .17:
			brace = lerpf(brace, lerpf(-.32, anchor - travel(.17, speed), plant), running)
			tip.y += .14 * running * (1.0 - plant)
		tip.x += lerpf(brace, travel(.85, speed) - shift, step)
		angle = 53 * smoothstep(.12, .44, t) + 127 * step
		roll = 38 * smoothstep(.18, .46, t) * (1.0 - smoothstep(.53, .78, t))

	foot.facing = _rotation(angle, 0).x
	foot.toe_roll = deg_to_rad(roll)
	foot.tip_roll = foot.toe_roll * .19
	foot.hip_yaw = clampf(deg_to_rad(yaw - angle) * .52, -.39, .39)
	var hip := pelvis * Vector3(0, 0, side * Rig.HIP_HALF_WIDTH)
	var flat := tip + Vector3.UP * Rig.Gait.SOLE - foot.facing * (Leg.TOES + Leg.TIP)
	var j := Leg.solve(hip, flat, foot.facing, foot, pelvis.basis.z)
	var s := str(side)
	pose["Thigh" + s] = Geometry.frame(hip, j.knee - hip, j.thigh_side)
	pose["Shin" + s] = Geometry.frame(j.knee, j.ankle - j.knee, j.lower_side)
	pose["Ankle" + s] = Geometry.frame(j.ankle, j.toe - j.ankle, j.lower_side)
	pose["Toes" + s] = Geometry.frame(j.toe, j.hinge - j.toe, foot.facing.cross(Vector3.UP))
	pose["Tip" + s] = Geometry.frame(j.hinge, j.tip - j.hinge, foot.facing.cross(Vector3.UP))


static func sample(t: float, speed: float) -> Dictionary:
	var pose := {}
	var yaw := _key(YAW, t)
	var pitch := _key(PITCH, t)
	var hip := _key(HIP, t)
	var load := sin(PI * smoothstep(.09, .83, t))
	if speed > 0:
		# 水平惯性已计入 travel，局部骨架只保留压髋和转体。
		var running := smoothstep(1.3, 6.1, speed)
		hip.x = 0.0
		hip.y -= (.041 + .020 * running) * (1 - smoothstep(.16, .55, t))
		pitch.x -= (5.0 + 3.0 * running) * (1 - smoothstep(0, .40, t))

	var pelvis := Transform3D(_rotation(yaw.x, 0), hip)
	var body := Transform3D(_rotation(yaw.x, pitch.x, load * 6), hip)
	var neck := Transform3D(_rotation(yaw.y, pitch.y, load * 2), body * Rig.NECK_BASE)
	pose["Body"] = body
	pose["Neck"] = neck
	pose["Head"] = Transform3D(_rotation(yaw.z, pitch.z), neck * (Vector3.RIGHT * Rig.NECK_LENGTH))
	for side: int in [-1, 1]:
		var spread := 9.0 + load * (19.0 if side == -1 else 8.0)
		var shoulder := body * Vector3(.47, .045, side * .152)
		pose["Wing" + str(side)] = Transform3D(body.basis * Basis(Vector3.RIGHT, -side * deg_to_rad(spread)), shoulder)
		_leg(pose, t, side, yaw.x, pelvis, speed)

	var tail := _key(TAIL, t)
	var joint := body.origin - body.basis.x * .16
	for i in Rig.Plumage.TAIL_COUNT:
		var u := float(i) / (Rig.Plumage.TAIL_COUNT - 1)
		var heading := lerpf(tail.x, tail.y, smoothstep(0.0, 1.0, u))
		var elevation := .085 * sin(4.7 * u - .65) - .20 * u**3 + deg_to_rad(tail.z)
		var axis := Vector3(-cos(elevation), sin(elevation), 0).rotated(Vector3.UP, -deg_to_rad(heading))
		pose["Tail%d" % i] = Geometry.frame(joint, axis, axis.cross(Vector3.UP))
		joint += axis * Rig.Plumage.LINK
	return pose
