extends RefCounted
## 两条按弧长采样的轨迹。头、肩、髋和十节尾椎在轨迹上各有自己的位置。
## 只在构建时求姿势。运行时按图标坐标放置像素帧。
const Rig = preload("raptor/raptor.gd")
const Geometry = Rig.Geometry
const Plumage = Rig.Plumage
const SPAN := 3.20
const FRAMES := 48
const FPS := 36

var outwards: bool
var arc := Curve3D.new()
var length: float
var travel: float
var fold: float


func _init(coming_out: bool) -> void:
	outwards = coming_out
	arc.bake_interval = 0.012
	var floor_hip := Rig.STANDING_HEIGHT
	if outwards:
		# 先垂直钻出，再沿较宽的弧线伸腿落地。
		arc.add_point(Vector3.ZERO, Vector3.ZERO, Vector3(0, 1.02, 0))
		arc.add_point(Vector3(1.55, 1.89, 0), Vector3(-0.87, 0, 0), Vector3(0.68, 0, 0))
		arc.add_point(Vector3(SPAN, floor_hip, 0), Vector3(-0.34, 0.46, 0))
	else:
		# 最后一段切线竖直，头先入巢，尾尖沿同一方向收进去。
		arc.add_point(Vector3(0, floor_hip, 0), Vector3.ZERO, Vector3(0.46, 0.33, 0))
		arc.add_point(Vector3(1.61, 1.94, 0), Vector3(-0.58, 0, 0), Vector3(0.96, 0, 0))
		arc.add_point(Vector3(SPAN, 0, 0), Vector3(0, 1.04, 0))
	length = arc.get_baked_length()


func _point(s: float) -> Vector3:
	if s < 0.0:
		return Vector3(0, s, 0) if outwards else Vector3(s, Rig.STANDING_HEIGHT, 0)
	if s > length:
		return Vector3(SPAN + s - length, Rig.STANDING_HEIGHT, 0) if outwards else Vector3(SPAN, length - s, 0)
	return arc.sample_baked(s, true)


func _axis(s: float, radius: float) -> Vector3:
	return (_point(s + radius) - _point(s - radius)).normalized()


func _pulse(t: float, start: float, peak: float, end: float) -> float:
	return smoothstep(start, peak, t) * (1.0 - smoothstep(peak, end, t))


func sample(actor, t: float) -> Dictionary:
	var u := minf(1.0, t / 0.70) if outwards else maxf(0.0, (t - 0.15) / 0.85)
	var s := lerpf(-1.32, length, u) if outwards else (length + 2.20) * u
	var hip := _point(s)
	travel = hip.x
	var air := 1.0 - smoothstep(0.55, 0.72, t) if outwards else smoothstep(0.10, 0.23, t)
	var load := _pulse(t, 0.68, 0.76, 0.97) if outwards else _pulse(t, 0.0, 0.09, 0.16)
	var tuck := 1.0 - smoothstep(0.49, 0.69, t) if outwards else smoothstep(0.15, 0.34, t)
	fold = 0.93 * tuck + 0.21 * load
	var balance := _pulse(t, 0.41, 0.60, 0.79) if outwards else _pulse(t, 0.12, 0.23, 0.38)
	var base: Dictionary = actor.resting(fold, 0.0, 0.0, 0.0, 0.025 * load, 0.0, 0.0)
	var root: Vector3 = base["Body"].origin
	# 屈膝只压低地面上的重心。空中收腿时，髋点仍然沿轨迹前进。
	var center := Vector3(0, lerpf(root.y, hip.y, maxf(air, tuck)), 0)
	var axis := _axis(s + 0.19, 0.34)
	var tilt := Basis(Vector3.BACK, atan2(axis.y, axis.x) * air)
	var carry := Transform3D(tilt, center - tilt * root)
	var pose := {}
	for part: String in actor.parts:
		pose[part] = carry * base[part]
	var body: Transform3D = pose["Body"]
	body.basis = body.basis.orthonormalized().slerp(tilt, air)
	body.basis.y *= 1.0 - 0.054 * load
	pose["Body"] = body

	# 吻端先转，颈根再跟随。弧顶提前瞄准下一个切线方向。
	var lead := 1.0 - smoothstep(0.46, 0.71, t) if outwards else smoothstep(0.045, 0.21, t)
	var neck_dir: Vector3 = base["Neck"].basis.x.slerp(_axis(s + 0.80, 0.24), lead)
	var face_dir: Vector3 = base["Head"].basis.x.slerp(_axis(s + 1.22, 0.16), lead)
	var neck_root: Vector3 = body * Rig.NECK_BASE
	pose["Neck"] = Geometry.frame(neck_root, neck_dir)
	pose["Head"] = Geometry.frame(neck_root + neck_dir * Rig.NECK_LENGTH, face_dir)
	for side: int in [-1, 1]:
		var label := "Wing" + str(side)
		var wing: Transform3D = pose[label]
		wing.basis *= Basis(Vector3.RIGHT, -side * 0.81 * balance)
		pose[label] = wing

	# 对每段尾椎取局部切线，保持段长；落地后回摆从尾根传向尾尖。
	var joint := center - body.basis.x * 0.16
	for i in Plumage.TAIL_COUNT:
		var name_id := "Tail%d" % i
		var q := float(i) / (Plumage.TAIL_COUNT - 1)
		var d := 0.16 + (i + 0.5) * Plumage.LINK
		var follow := 1.0 - smoothstep(0.55 + q * 0.16, 0.81 + q * 0.19, t) if outwards else smoothstep(0.13, 0.27, t)
		var tail: Vector3 = base[name_id].basis.x.slerp(-_axis(s - d, 0.15), follow)
		if outwards:
			var flick := _pulse(t, 0.69 + q * 0.10, 0.79 + q * 0.10, 1.0)
			tail = tail.rotated(Vector3.BACK, 0.13 * q * flick)
		pose[name_id] = Geometry.frame(joint, tail, Vector3.FORWARD)
		joint += tail * Plumage.LINK
	return pose
