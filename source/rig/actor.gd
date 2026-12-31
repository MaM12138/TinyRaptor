extends "res://raptor/raptor.gd"
## 只在构建时实例化。行走、跑步与停步使用原角色的 advance()，转身由 turn.gd 单独编排。
## 伏地时从实际停步姿态收腿、折翼，眼睛由像素层接管。

var parts: Dictionary[String, Array] = {}


func _bind(label: String, parent: String, geometry: Geometry) -> BoneAttachment3D:
	# 在提交给渲染器之前取得顶点，方便在无显卡的构建环境中使用。
	parts[label] = geometry.surface.commit_to_arrays()
	return super._bind(label, parent, geometry)


func _init() -> void:
	collision_layer = 2
	floor_constant_speed = true
	floor_snap_length = 0.18
	turn_rate = 3.0
	var collider := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.18
	capsule.height = 0.84
	collider.shape = capsule
	collider.position = Vector3(-0.04852283, 0.42, -0.03328705)
	add_child(collider)


# 先让跖骨逐渐平放，再按股骨、胫骨长度反解膝盖。保留停步时两脚的前后差。
func _fold_leg(out: Dictionary, body: Transform3D, side: int, weight: float) -> void:
	var s := str(side)
	var hip := body * Vector3(0, 0, side * HIP_HALF_WIDTH)
	var toe0 := poses["Toes" + s].origin
	var delay := 0.12 if side == 1 else 0.0
	var fold := smoothstep(delay, 0.88 + delay, weight)
	var toe := toe0.lerp(Vector3(0.183 + side * 0.028, Gait.SOLE, side * 0.155), fold)
	toe.y += 0.022 * sin(PI * fold)
	var axis := (toe0 - poses["Ankle" + s].origin).normalized()
	axis = axis.slerp(Vector3(cos(0.2), -sin(0.2), 0), weight)
	var ankle := toe - axis * LegIK.METATARSUS
	var span := hip.distance_to(ankle)
	var line := (ankle - hip) / span
	var along := (LegIK.FEMUR**2 - LegIK.SHIN**2 + span**2) / (2.0 * span)
	var across := sqrt(maxf(0.0, LegIK.FEMUR**2 - along**2))
	var bend := (poses["Shin" + s].origin - poses["Thigh" + s].origin).normalized()
	bend = bend.lerp(Vector3.RIGHT, weight).slide(line).normalized()
	var knee := hip + line * along + bend * across
	var facing := poses["Toes" + s].basis.x.slerp(Vector3.RIGHT, weight)
	out["Thigh" + s] = Geometry.frame(hip, knee - hip)
	out["Shin" + s] = Geometry.frame(knee, ankle - knee)
	out["Ankle" + s] = Geometry.frame(ankle, toe - ankle)
	out["Toes" + s] = Geometry.frame(toe, facing)
	out["Tip" + s] = Geometry.frame(toe + facing * LegIK.TOES, facing)



# 翼网格原本整片跟随肩关节。折翼时肘留在背线以下，腕和初级飞羽另向后收。
# 在构建阶段算出第二套局部顶点，在像素编译器里按收翼程度混合。
static func tucked_wing(vertices: PackedVector3Array) -> PackedVector3Array:
	var tucked := vertices.duplicate()
	for i in tucked.size():
		var v := vertices[i]
		var reach := maxf(0.0, -v.y - 0.19)
		var finger := smoothstep(-0.26, 0.04, v.x)
		var sweep := smoothstep(0.0, 0.29, reach)
		v.x -= 0.035 + 0.06 * sweep + 0.88 * reach * finger
		v.y = v.y * 0.61 + 0.43 * reach + 0.030 * sweep
		v.z *= 0.82
		tucked[i] = v
	return tucked


func _fold_tail(out: Dictionary, body: Transform3D, phase: float, curl: float, weight: float) -> void:
	var joint := body.origin - body.basis.x * 0.16
	var start := joint.y
	for i in Plumage.TAIL_COUNT:
		var u := float(i + 1) / Plumage.TAIL_COUNT
		var name_id := "Tail%d" % i
		# 向观察者一侧收拢，弯曲集中在尾根和中段，羽扇沿末段切线伸出。
		var wave := sin(2.0 * phase - 3.3 * u) + 0.34 * sin(3.0 * phase - u)
		var yaw := (0.55 + 1.17 * curl) * (1.0 - (1.0 - u)**2)
		yaw += (0.13 - 0.095 * curl) * wave * u
		var y := lerpf(start, 0.104, smoothstep(0, 0.68, u))
		y += u**3 * (0.025 + (1.0 - curl) * (0.043 + 0.032 * wave))
		var pitch := asin(clampf((y - joint.y) / Plumage.LINK, -0.9, 0.9))
		var axis := Vector3(-cos(pitch), sin(pitch), 0).rotated(Vector3.UP, yaw)
		axis = poses[name_id].basis.x.slerp(axis, weight)
		out[name_id] = Geometry.frame(joint, axis, axis.cross(Vector3.UP))
		joint += axis * Plumage.LINK


# 下蹲、头颈回收、卷尾、胸腹承重分别控制。骨架保持刚性，受压的是羽毛外轮廓。
func resting(weight: float, tuck: float, phase: float, curl := 0.0,
		press := 0.0, lift := 0.0, tail_weight := -1.0, stroke := 0.0,
		turn_back := 0.0) -> Dictionary:
	if weight <= 0.0 and tail_weight <= 0.0 and lift == 0.0:
		return poses
	var out := {}
	var breath := lerpf(sin(phase * 3.0), sin(phase), tuck)
	var nuzzle := sin(phase * (2.0 if tuck > 0.5 else 4.0))
	press += stroke * (0.046 + 0.023 * nuzzle)
	var squash := weight * (0.166 + 0.060 * tuck + press - 0.025 * breath)
	var rest := Transform3D(Basis(Vector3.BACK, -0.030 + 0.011 * breath),
			Vector3(0, 0.30 + 0.003 * breath, 0))
	var body := poses["Body"].interpolate_with(rest, weight)
	body.origin.y -= 0.295 * squash
	# 转头由胸椎分担。髋、腿和尾根留在原来的支点上。
	var pelvis := body
	if turn_back > 0.0:
		body.basis = Basis(Vector3.UP, -0.30 * turn_back) * Basis(
				Vector3.BACK, 0.15 * turn_back) * body.basis
	out["Body"] = body.scaled_local(Vector3(1 + 0.12 * squash, 1 - squash, 1 + 0.36 * squash))

	var scan := -0.28 + 0.17 * sin(phase) + 0.085 * sin(phase * 3.0)
	var pitch := 0.32 + 0.080 * sin(phase * 2.0) + 0.036 * breath
	var neck_root := body * NECK_BASE
	# 颈椎转过弧线后，颈根至头骨的直线距离缩短。头再独立向肩侧转回。
	var arc := smoothstep(0.0, 1.0, tuck)
	var reach := 1.0 - 0.16 * arc
	var chin := 0.184 + 0.008 * breath
	var pillow := asin(clampf((chin - neck_root.y) / (NECK_LENGTH * reach), -1, 1))
	var neck := Basis(Vector3.UP, lerpf(scan, -1.48, tuck))
	neck *= Basis(Vector3.BACK, lerpf(pitch, pillow, tuck) + lift)
	neck = poses["Neck"].basis.slerp(neck, weight)
	neck.x *= reach
	var nod := -0.163 + 0.069 * sin(phase * 2.0) + 0.033 * sin(phase * 5.0)
	var skull := Basis(Vector3.UP, lerpf(scan, -2.46, smoothstep(0.04, 0.96, tuck)))
	skull *= Basis(Vector3.BACK, lerpf(nod, -0.209, tuck) + lift * 0.74)
	if stroke > 0.0 and tuck > 0.5:
		# 睡着时保持蜷颈、闭眼和原呼吸相位，只用脸颊向上轻蹭。
		var snuggle := Basis(Vector3.UP, -1.38 + 0.073 * nuzzle)
		snuggle *= Basis(Vector3.BACK, pillow + 0.108 + 0.067 * nuzzle)
		neck = neck.orthonormalized().slerp(snuggle, stroke)
		neck.x *= reach
		skull *= Basis(Vector3.RIGHT, stroke * (0.26 + 0.14 * nuzzle))
		skull *= Basis(Vector3.BACK, stroke * (0.17 + 0.10 * nuzzle))
	out["Neck"] = Transform3D(neck, neck_root)
	out["Head"] = Transform3D(poses["Head"].basis.slerp(skull, weight), neck_root + neck.x * NECK_LENGTH)
	for side: int in [-1, 1]:
		var wing := "Wing" + str(side)
		# 靠近观察者的前臂往后收，远侧前臂支撑微抬的胸口。
		var retract := turn_back * (1.0 if side == 1 else 0.32)
		var folded := body.basis * Basis(Vector3.BACK, -0.07 - 0.07 * retract)
		folded *= Basis(Vector3.RIGHT, -side * 0.035)
		var fold := smoothstep(0.04, 0.83, weight)
		var shoulder := body * Vector3(0.47 - 0.055 * retract,
				lerpf(0.045, -0.012, fold) - 0.048 * retract, 0.152 * side)
		out[wing] = Transform3D(poses[wing].basis.slerp(folded, fold), shoulder)
		_fold_leg(out, pelvis, side, weight)
	_fold_tail(out, pelvis, phase, curl, weight if tail_weight < 0.0 else tail_weight)
	return out


# 站立时只转动上身，髋点、后腿和尾巴沿用原姿势。
func standing_torso(base: Dictionary, bend: float) -> Dictionary:
	if bend == 0.0:
		return base
	var out := base.duplicate()
	var pivot: Vector3 = base["Body"].origin
	var twist := Basis(Vector3.UP, -0.26 * bend) * Basis(Vector3.BACK, 0.082 * bend)
	var swivel := Transform3D(twist, pivot - twist * pivot)
	for part: String in ["Body", "Neck", "Wing1", "Wing-1"]:
		out[part] = swivel * base[part]
	var wing: Transform3D = out["Wing1"]
	wing.origin += twist * Vector3(-0.04, -0.032, 0) * bend
	out["Wing1"] = wing
	return out


# 水平角从正前方经过观察者一侧转向背后。颈根只承担一部分转角，
# 其余由头骨完成。运行时这层像素跟随每帧的颈根，保留胸腹呼吸。
func gaze(base: Dictionary, yaw: float, pitch: float) -> Dictionary:
	var out := base.duplicate()
	var root: Vector3 = base["Neck"].origin
	var turn := smoothstep(0.0, 2.9, yaw)
	# 颌尖转过肩线前先抬颈。回望低处时限制低头角，避免下颌切进翼羽。
	var over_shoulder := smoothstep(1.38, 2.36, yaw)
	pitch = maxf(pitch, -0.70 + 0.46 * over_shoulder)
	var elevation := maxf(0.385 + 0.46 * pitch + 0.19 * turn, 0.04 + 0.78 * over_shoulder)
	var neck := Basis(Vector3.UP, -0.21 - 1.25 * turn)
	neck *= Basis(Vector3.BACK, elevation)
	var tilt := -0.36 * sin(yaw) + 0.09 * sin(2.0 * pitch)
	var skull := Basis(Vector3.UP, -yaw) * Basis(Vector3.BACK, pitch)
	skull *= Basis(Vector3.RIGHT, tilt)
	out["Neck"] = Transform3D(neck, root)
	out["Head"] = Transform3D(skull, root + neck.x * NECK_LENGTH)
	return out
