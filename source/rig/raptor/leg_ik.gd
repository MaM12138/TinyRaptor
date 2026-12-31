extends RefCounted
## 股骨、胫骨、跖骨、近节趾骨、末节趾骨。所有位置均在角色坐标系下。

const Gait = preload("gait.gd")
const FEMUR := 0.375
const SHIN := 0.39
const METATARSUS := 0.19
const TOES := 0.135
const TIP := 0.065
const MAX_REACH := SHIN + METATARSUS - 0.002
const LEG_REACH := FEMUR + MAX_REACH
const FLEX_ABDUCTION := 0.14    # 屈髋带来的外展幅度，弧度


class Joints:
	var thigh_side: Vector3
	var lower_side: Vector3
	var hip: Vector3
	var knee: Vector3
	var ankle: Vector3
	var toe: Vector3
	var hinge: Vector3
	var tip: Vector3


static func _hip_limit(distance: float, span: float) -> float:
	var cosine := (distance**2 + FEMUR**2 - span**2) / (2 * FEMUR * maxf(distance, 0.001))
	return acos(clampf(cosine, -1.0, 1.0))


static func solve(
		hip: Vector3, flat_toe: Vector3, facing: Vector3, foot: Gait.Foot, pelvis_side: Vector3
) -> Joints:
	var leg := Joints.new()
	leg.hip = hip
	var thigh_angle := foot.thigh_angle
	var forward := Vector3.UP.cross(pelvis_side).normalized()
	var down := forward.cross(pelvis_side)

	# 由趾尖反推趾根，两节趾骨都能抬起，支点保持不动。
	var side := facing.cross(Vector3.UP).normalized()
	var toes := facing.rotated(side, -foot.toe_roll) * TOES
	var tip := facing.rotated(side, -foot.tip_roll) * TIP
	var target := flat_toe
	if foot.toe_roll > 0.0 or foot.tip_roll > 0.0:
		target += facing * (TOES + TIP) - toes - tip

	# 角度表描述侧视下的收腿轨迹。趾根跟着当前骨盆运动，不提前绕未来脚印旋转。
	if foot.free_swing > 0.0:
		var angles := foot.swing_angles
		var free := hip + down.rotated(pelvis_side, angles.x) * FEMUR
		free += down.rotated(pelvis_side, angles.y) * SHIN
		free += down.rotated(pelvis_side, angles.z) * METATARSUS
		free.y = maxf(target.y, free.y)
		target = target.lerp(free, foot.free_swing)
		thigh_angle = lerpf(thigh_angle, angles.x, foot.free_swing)

	# 后蹬只调节股骨前后摆幅，不让趾根的横向偏移拖着膝盖一起转。
	var gap := target - hip
	var distance := gap.length()
	var center := atan2(gap.dot(forward), gap.dot(down))
	# 从实际髋趾距离和承重踝角反求股骨方向。站稳时放松，蹬地时再伸踝。
	var push := smoothstep(0.57, 1.0, foot.stance)
	var ankle := deg_to_rad(lerpf(135.0, lerpf(130.0, 164.0, push), foot.push_weight))
	var reach := sqrt(SHIN**2 + METATARSUS**2 - 2 * SHIN * METATARSUS * cos(ankle))
	var load := maxf(foot.load, smoothstep(0.3, 0.54, foot.stance))
	var blend := lerpf(1.0, load, foot.push_weight)
	thigh_angle = lerpf(thigh_angle, center + _hip_limit(distance, reach), blend)

	# 髋关节指定股骨的三维朝向。屈髋时自然外展，开步时额外偏航。
	var abduction := foot.side * FLEX_ABDUCTION * maxf(0.0, sin(thigh_angle))
	var rotation := Basis(Vector3.UP, foot.hip_yaw) * Basis(forward, -abduction)
	var thigh := rotation * down.rotated(pelvis_side, thigh_angle)
	leg.thigh_side = rotation * pelvis_side

	# 只有膝到趾根超出骨长时，才沿最短弧把股骨转回可达范围。
	var line := gap.normalized()
	var limit := _hip_limit(distance, MAX_REACH)
	if line.angle_to(thigh) > limit:
		thigh = line * cos(limit) + thigh.slide(line).normalized() * sin(limit)
	leg.knee = hip + thigh * FEMUR
	foot.thigh_angle = atan2(thigh.dot(forward), thigh.dot(down))

	# 整条腿也够不到时才放松接触。
	var offset := target - leg.knee
	var axis := offset.normalized() if offset.length_squared() > 0.000001 else Vector3.DOWN
	var span := clampf(offset.length(), SHIN - METATARSUS + 0.002, MAX_REACH)
	leg.toe = leg.knee + axis * span
	leg.hinge = leg.toe + toes
	leg.tip = leg.hinge + tip

	# 踝点在膝与趾根两球的交圆上。收腿时沿当前前向折叠，落地时跟随脚掌。
	var along := (SHIN**2 + span**2 - METATARSUS**2) / (2 * span)
	var across := sqrt(maxf(0.0, SHIN**2 - along**2))
	leg.lower_side = axis.cross(facing.lerp(forward, foot.free_swing)).normalized()
	var bend := axis.cross(leg.lower_side)
	leg.ankle = leg.knee + axis * along + bend * across
	return leg
