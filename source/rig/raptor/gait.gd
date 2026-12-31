extends RefCounted
## 规划平放时的脚位、股骨前摆角和趾骨下压角。

const SOLE := 0.028             # 趾根离地高度，米
const STAND_OFFSET := 0.18      # 初始站姿的前后错开量
const BALANCE_TIME := 0.30      # 倒立摆时间尺度 √(髋高 / 重力加速度)
const HALF_FOOT := 0.10         # 两节趾骨总长的一半，平放时的前后支撑范围

const WALK_LIFT := 0.025        # 步行时给下垂的趾尖预留的净空，米
const RUN_LIFT := 0.065

const WALK_DUTY := 0.695        # 支撑时间占同一只脚完整周期的比例
const RUN_DUTY := 0.36
const SPRINT_DUTY := 0.304
const WALK_TRAVEL := 1.11       # 支撑期间身体前移的距离，米
const WALK_LEAD := 0.305        # 匀速步行时前跨占支撑行程的比例
const RUN_TRAVEL := 1.13
const SPRINT_TRAVEL := 1.17
const MAX_TRAIL := 0.946        # 基准脚位越过支撑脚的最大距离，米
const TURN_STEP := 0.38         # 支撑脚落后身体约 22° 时准备换脚
const MAX_TWIST := 0.78         # 支撑期间脚掌与身体最多相差约 45°
const OPEN_WIDTH := 0.115       # 内侧脚相对正常脚位额外向外迈出的距离
const MAX_HIP_YAW := 0.55       # 单腿屈伸平面相对身体的最大偏航
const LOAD_TIME := 0.065        # 步行时新脚落地后短暂双脚支撑
const LOCK_TARGET_AT := 0.86    # 摆动末段锁定落点
const YAW_ACCEL := 24.0         # 转向角加速度，rad/s²


# 每隔 20% 摆动期采一个姿态。股骨、胫骨、跖骨相对竖直向下的角度，向前为正。
const WALK_ANGLES := [
	Vector3(-17, -63, -21), Vector3(-6, -78, -20), Vector3(20, -77, -2),
	Vector3(42, -58, 30), Vector3(44, -17, 55), Vector3(37, 4, 38),
]
const RUN_ANGLES := [
	Vector3(-27, -57, -31), Vector3(-35, -66, -50), Vector3(20, -82, 17),
	Vector3(56, -66, 52), Vector3(48, -34, 58), Vector3(37, -16, 44),
]
const SPRINT_ANGLES := [
	Vector3(-35, -52, -35), Vector3(-44, -66, -48), Vector3(18, -87, 33),
	Vector3(64, -69, 68), Vector3(51, -36, 69), Vector3(37, -13, 47),
]


static func _sample(keys: Array, progress: float) -> Vector3:
	var last := keys.size() - 1
	var u := progress * last
	var i := mini(floori(u), last - 1)
	var angles: Vector3 = keys[i].cubic_interpolate(
		keys[i + 1], keys[maxi(0, i - 1)], keys[mini(last, i + 2)], u - i)
	return angles * (PI / 180.0)


class Foot:
	var side: int               # 左 -1，右 +1
	var position: Vector3
	var facing: Vector3

	var start: Vector3
	var start_facing: Vector3
	var start_side := 0.0       # 离地时脚相对身体的横向位置
	var target: Vector3
	var target_facing: Vector3
	var just_landed := false
	var extension := 0.0        # 身体移动后的髋到支撑趾根距离 / 最大腿长
	var planted_time := LOAD_TIME
	var opening := 0.0          # 当前摆动是向弯内开步的程度
	var hip_yaw := 0.0

	var progress := 1.0         # 0 为离地，1 为着地
	var stance := 0.0           # 0 为着地，1 为离地
	var push_weight := 0.0      # 原地转向时减弱后蹬
	var load := 0.0             # 摆动末段逐渐从主动摆腿过渡到屈腿承重
	var thigh_angle := 0.0
	var toe_roll := 0.0
	var lift_thigh := 0.0
	var lift_roll := 0.0
	var lift_tip := 0.0
	var tip_roll := 0.0
	var free_swing := 0.0       # 自由前摆的权重
	var swing_angles := Vector3.ZERO
	var swing_rate := 1.0       # 每秒推进多少个摆动期
	var lift: float

	func _init(sign_z: int) -> void:
		side = sign_z

	func rest(body: Transform3D) -> Vector3:
		return body * Vector3(0.042, 0, 0.114 * side)

	func standing(body: Transform3D) -> Vector3:
		return rest(body) + body.basis.x * STAND_OFFSET * side

	func time_left() -> float:
		return (1.0 - progress) / swing_rate

	func passed(body: Transform3D) -> float:
		var gap := (rest(body) - position).slide(Vector3.UP)
		var forward := gap.dot(body.basis.x)
		# 身体越过脚掌后，侧向距离同样占用后蹬行程。
		return lerpf(forward, gap.length(), smoothstep(0, 0.16, forward))


# 一次明确的低速改向只规划一个落点。身体、摆动腿和支撑趾尖共用时间轴。
class TurnStep:
	var inside: Foot
	var outside: Foot
	var start: Transform3D
	var finish: Transform3D
	var entry: Vector3
	var exit: Vector3
	var angle: float
	var ramp: float
	var duration: float
	var elapsed := 0.0
	var anchor: Vector3
	var span: float
	var support_yaw: float
	var support_roll: Vector2

	func progress() -> float:
		return elapsed / duration

	# 匀速段两端各留一段时间加减速，峰值角速度不超过场景设置。
	func heading() -> float:
		var left := duration - elapsed
		var area := elapsed - 0.5 * ramp
		if elapsed < ramp:
			area = elapsed * elapsed / (2.0 * ramp)
		elif left < ramp:
			area = duration - ramp - left * left / (2.0 * ramp)
		return angle * area / (duration - ramp)

	func center() -> Vector3:
		# 进弯制动和出弯加速各占一小段，掉头时间再长也不会把支撑腿拖直。
		var brake := minf(0.20, duration * 0.5)
		var drive := minf(0.40, duration * 0.6)
		var into := maxf(0, 1.0 - elapsed / brake)
		var out := maxf(0, 1.0 - (duration - elapsed) / drive)
		var blend := smoothstep(0, 1, progress())
		var point := start.origin.lerp(finish.origin, blend)
		point += entry * (0.5 * brake * (1.0 - into * into - blend))
		point += exit * (0.5 * drive * (out * out - blend))
		return point


var pivot: TurnStep
var feet: Array[Foot] = [Foot.new(-1), Foot.new(1)]
var phase := 0.0                # 一个周期内左右脚各迈一步
var run := 0.0                  # 行走到奔跑的插值权重
var sprint := 0.0               # 奔跑到冲刺的插值权重
var activity := 0.0             # 静止到运动的插值权重

var _stride_speed := 0.0        # 短时间内的实际移速，供低速步幅和落点预测使用
var _next_foot := 0
var _phase_until_step := 0.0
var _phase_error := 0.0
var _turn_side := 0


func place_feet(body: Transform3D, ground: Callable) -> void:
	for foot in feet:
		foot.position = ground.call(foot.standing(body))
		foot.facing = body.basis.x


func begin_turn(
		body: Transform3D, velocity: Vector3, desired: Vector3, angle: float,
		rate: float, span: float, dt: float, ground: Callable
) -> void:
	var step := TurnStep.new()
	var index := 1 if angle < 0 else 0
	step.inside = feet[index]
	step.outside = feet[1 - index]
	step.start = body
	step.angle = angle
	var peak := minf(rate, sqrt(absf(angle) * YAW_ACCEL))
	step.ramp = maxf(0.13, peak / YAW_ACCEL)
	step.duration = maxf(0.42, absf(angle) / peak + step.ramp)
	step.duration = ceilf(step.duration / dt) * dt
	step.span = span
	step.anchor = step.outside.position + step.outside.facing * span
	step.support_yaw = body.basis.x.signed_angle_to(step.outside.facing, Vector3.UP)
	step.support_roll = Vector2(step.outside.toe_roll, step.outside.tip_roll)

	# 保留进弯和出弯的速度。落地时，支撑趾尖仍在髋部可承受的范围内。
	step.entry = velocity
	step.exit = desired
	var axes := body.basis.rotated(Vector3.UP, angle)
	var center := body.origin + (velocity + desired) * minf(0.22, step.duration * 0.30)
	var gap := axes.inverse() * (center - step.anchor)
	gap.x = clampf(gap.x, -0.40, 0.30)
	gap.z = step.inside.side * clampf(gap.z * step.inside.side, 0.05, 0.36)
	step.finish = Transform3D(axes, step.anchor + axes * gap)

	_begin_step(index, true, step.duration, dt)
	var foot := step.inside
	foot.opening = 1.0
	foot.target = ground.call(step.finish * Vector3(0.24, 0, (0.114 + OPEN_WIDTH) * foot.side))
	foot.target_facing = axes.x
	pivot = step


func cancel_turn(dt: float) -> void:
	# 从此刻的空中位置和关节角收脚，不把摆动腿拉回原来那条直行轨迹。
	var foot := pivot.inside
	var remaining := clampf(pivot.duration - pivot.elapsed, 0.13, 0.26)
	_begin_step(feet.find(foot), false, remaining, dt)
	foot.lift = 0.008
	pivot = null


func _turn_pose(body: Transform3D, dt: float) -> void:
	var step := pivot
	var t := step.progress()
	var blend := smoothstep(0, 1, t)
	var arc := (4.0 * t * (1.0 - t))**2
	var foot := step.inside
	var support := step.outside

	# 外脚绕趾尖转动。趾根抬起，原来的支撑点始终留在世界坐标中。
	support.just_landed = false
	support.planted_time += dt
	support.facing = body.basis.x.rotated(Vector3.UP, step.support_yaw * (1.0 - blend))
	support.position = step.anchor - support.facing * step.span
	support.toe_roll = lerpf(step.support_roll.x, deg_to_rad(68), smoothstep(0, 0.65, t))
	support.tip_roll = lerpf(step.support_roll.y, deg_to_rad(18), smoothstep(0, 0.65, t))
	support.stance = lerpf(support.stance, 0.85, 1.0 - exp(-6.0 * dt))
	support.push_weight = lerpf(support.push_weight, 1.0, 1.0 - exp(-6.0 * dt))
	_aim_hip(support, dt)

	# 转身用一条向外鼓出的弧线，不叠加直行时的后蹬、收腿和反复落点预测。
	foot.just_landed = t >= 1.0
	foot.load = 0.0
	foot.push_weight = 1.0
	foot.progress = t
	foot.stance = 0.0
	foot.free_swing = 0.0
	foot.position = foot.start.lerp(foot.target, blend)
	foot.position += (body.basis.z * foot.side * 0.14 + Vector3.UP * 0.095) * arc
	var yaw := foot.start_facing.signed_angle_to(step.start.basis.x, Vector3.UP) + step.angle
	foot.facing = foot.start_facing.rotated(Vector3.UP, yaw * blend)
	foot.thigh_angle = lerpf(foot.lift_thigh, deg_to_rad(37), blend) + 0.17 * arc
	foot.toe_roll = deg_to_rad(foot.lift_roll * (1.0 - blend) + 20.0 * arc)
	foot.tip_roll = deg_to_rad(foot.lift_tip * (1.0 - blend) + 25.0 * arc)
	_aim_hip(foot, dt)

	activity = move_toward(activity, 0.65, dt * 3.0)
	phase = fposmod(phase + 0.5 * dt / step.duration, 1.0)
	if foot.just_landed:
		_phase_until_step = 0.0
		_phase_error = 0.0
		pivot = null


# 已落地的脚只限制继续拧紧的方向。单脚支撑时把剩余转角分摊到对侧落地。
func limit_turn(forward: Vector3, requested: float, ahead := 0.0) -> float:
	if is_zero_approx(requested):
		return requested

	var rate := absf(requested)
	for i in feet.size():
		var foot := feet[i]
		if foot.progress < 1.0:
			continue
		var twist := foot.facing.signed_angle_to(forward, Vector3.UP) * signf(requested)
		var room := maxf(0, MAX_TWIST - twist)
		var wait := feet[1 - i].time_left() - ahead
		if wait < 0:
			continue
		rate = minf(rate, room / maxf(0.1, wait))
	return signf(requested) * rate


func update(
		dt: float, body: Transform3D, velocity: Vector3,
		turn: float, heading: float, ground: Callable, predict: Callable, stopping: bool
) -> void:
	if pivot != null:
		_turn_pose(body, dt)
		return

	var speed := velocity.length()
	var effort := maxf(speed, absf(turn) * 0.145)
	# Godot 绕 +Y 的正转角指向左侧，右腿的 side 为 +1。
	var side := -int(signf(heading)) if absf(heading) > 0.18 else 0
	var opening_turn := side != 0 and side != _turn_side
	_turn_side = side
	var moving := effort > 0.06 or side != 0
	_stride_speed = lerpf(_stride_speed, speed, 1.0 - exp(-9.0 * dt))
	var stride_weight := smoothstep(0.05, 1.1, _stride_speed)

	run = smoothstep(1.65, 3.25, speed)
	var settling := not moving or (stopping and run == 0)
	activity = move_toward(activity, smoothstep(0, 0.8, effort), dt * 5)

	# 匀速时身体在支撑期前移 v * duty / frequency，给后蹬留出行程。
	var duty := lerpf(lerpf(WALK_DUTY, RUN_DUTY, run), SPRINT_DUTY, sprint)
	var travel := lerpf(lerpf(WALK_TRAVEL, RUN_TRAVEL, run), SPRINT_TRAVEL, sprint)
	var lead := WALK_LEAD - 0.095 * run
	var frequency := clampf(speed * duty / travel, 0.64, 3.15)
	var swing_time := (1.0 - duty) / frequency
	# 支撑脚限制转速时，仍按尚未转过的角度准备短步，避免越转越慢。
	var demand := maxf(smoothstep(0.35, 4.0, absf(turn)), smoothstep(0.08, 0.44, absf(heading)))
	var straight_walk := run == 0 and demand == 0
	var turn_weight := (1.0 - run) * demand
	frequency = lerpf(frequency, maxf(frequency, 2.65), turn_weight)
	swing_time = lerpf(swing_time, minf(swing_time, 0.18), turn_weight)
	var phase_step := dt * frequency
	# 换脚落在最近的物理帧，避免冲刺时左右脚一长一短。
	_phase_until_step -= phase_step
	if _phase_until_step < 0.5 * phase_step:
		_phase_until_step = 0

	var index := -1
	if settling:
		# 刹停时只考虑剩余制动距离，不把短促松键当作一整步的前移。
		if feet[0].progress >= 1.0 and feet[1].progress >= 1.0:
			var stop_pose: Transform3D = predict.call(BALANCE_TIME) if moving else body
			index = _balance_step(stop_pose, 0.0)
	else:
		index = _choose_step(body, turn, duty, travel, lead, opening_turn)
		if straight_walk and index >= 0:
			index = _balance_step(body, _balance_lead())
	if index >= 0:
		_begin_step(index, true, BALANCE_TIME if settling else swing_time, dt)

	for i in feet.size():
		var foot := feet[i]
		foot.just_landed = false
		var rest := foot.rest(body)
		if foot.progress < 1.0:
			var inside := maxf(-heading * foot.side, -turn * foot.side * 0.22)
			var open := (1.0 - run) * smoothstep(0.1, 0.5, inside)
			if foot.progress == 0:
				foot.opening = open
			elif foot.progress < 0.6:
				foot.opening = move_toward(foot.opening, open, dt * 6)
			if duty >= 0.5 and moving:
				var remaining := (1.0 - lead) * travel - feet[1 - i].passed(body)
				_adjust_swing_rate(foot, dt, swing_time, speed, remaining)
			_swing(foot, body, dt, duty / frequency, lead, predict, ground, straight_walk)
			foot.stance = 0.0
		else:
			foot.planted_time += dt
			if moving:
				var support := lead + foot.passed(body) / travel
				# 直行慢步的承重进度取决于身体越过支撑脚的距离。
				if straight_walk:
					foot.stance = clampf(support, 0.0, 1.0)
				else:
					var advance := phase_step / duty
					var goal := minf(1.0, maxf(support, foot.stance + advance))
					foot.stance = move_toward(foot.stance, goal, 2.0 * advance)

		_aim_hip(foot, dt)
		foot.load = smoothstep(0.68, 1.0, foot.progress) * (1.0 - run)
		var offset := (foot.position - rest).dot(body.basis.x)
		_leg_angles(foot, stride_weight, offset, velocity.normalized().dot(body.basis.x))

	# 提前换脚只修正躯干节奏，不能让骨盆、翼和尾巴瞬间跳到半周期处。
	var correction := clampf(_phase_error, -0.25 * phase_step, 0.25 * phase_step)
	_phase_error -= correction
	phase = fposmod(phase + phase_step + correction, 1.0)


func _adjust_swing_rate(foot: Foot, dt: float, swing_time: float, speed: float, remaining: float) -> void:
	# 对侧快到后蹬极限时提前加速。保留当前摆动进度，限制每秒的速率变化。
	var rate := 1.0 / swing_time
	if speed > 0.06:
		var available := maxf(dt, remaining / speed - 0.06)
		rate = maxf(rate, (1.0 - foot.progress) / available)
	foot.swing_rate = move_toward(foot.swing_rate, maxf(foot.swing_rate, rate), 20.0 * dt)


func _aim_hip(foot: Foot, dt: float) -> void:
	# 向外开步时由膝盖领路。脚掌朝向只控制脚踝和脚趾。
	var t := foot.progress
	var reach := smoothstep(0, 0.3, t) * (1.0 - smoothstep(0.65, 1.0, t))
	var yaw := -foot.side * MAX_HIP_YAW * foot.opening * reach
	foot.hip_yaw = lerpf(foot.hip_yaw, yaw, 1.0 - exp(-14.0 * dt))


# 平衡点是髋下基准点加上速度带来的前移量。两脚能接住它时，不用重新排脚。
func _balance_lead() -> float:
	return minf(_stride_speed * BALANCE_TIME, WALK_LEAD * WALK_TRAVEL)


func _balance_step(body: Transform3D, ahead: float) -> int:
	var left := (feet[0].rest(body) - feet[0].position).dot(body.basis.x)
	var right := (feet[1].rest(body) - feet[1].position).dot(body.basis.x)
	var rear := 0 if left > right else 1
	var front := 1 - rear
	if minf(left, right) + ahead > HALF_FOOT or maxf(left, right) > 2.0 * STAND_OFFSET:
		return rear
	if maxf(left, right) + ahead < -HALF_FOOT:
		return front
	return -1


func _choose_step(
		body: Transform3D, turn: float, duty: float, travel: float, lead: float,
		opening_turn: bool
) -> int:
	var choice := -1
	var best := 0.0
	for i in feet.size():
		var foot := feet[i]
		if foot.progress < 1.0:
			continue
		var other := feet[1 - i]
		if other.progress < 1.0 and duty >= 0.5:
			continue

		var twist := foot.facing.signed_angle_to(body.basis.x, Vector3.UP)
		var gap := foot.rest(body) - foot.position
		var behind := foot.passed(body)
		var trail := lerpf(MAX_TRAIL, 0.715, smoothstep(0, 4, absf(turn)))
		trail = minf((1.0 - lead) * travel, lerpf(0.48, trail, maxf(0, cos(twist))))
		var score := behind / trail
		if behind > 0.1:
			score = maxf(score, foot.extension / 0.98)
		if duty < 0.5:
			if i != _next_foot:
				continue
		else:
			# 内脚接实再收外脚。后腿快伸直时优先释放，避免强行拖住脚趾。
			var lag := twist * signf(turn) if turn != 0 else absf(twist)
			# 急弯中外脚已经扭到换脚角度时，只需等内脚接地。
			if other.planted_time < LOAD_TIME and score < 1.0 and lag < TURN_STEP:
				continue
			if opening_turn and foot.side == _turn_side:
				score = maxf(score, 1.05)
			if other.opening > 0.5 and i == _next_foot:
				score = maxf(score, 1.0)
			# 向内越过髋部比向外跨步更容易绊脚。预先朝弯内落地的脚可以继续支撑。
			var inward := gap.dot(body.basis.z) * foot.side
			score = maxf(score, maxf(inward / 0.11, -inward / 0.26))
			score = maxf(score, lag / TURN_STEP)

		if _phase_until_step <= 0 and i == _next_foot:
			score = maxf(1.0, score)

		if score >= 1.0 and score > best:
			best = score
			choice = i
	return choice


func _begin_step(index: int, moving: bool, swing_time: float, dt: float) -> void:
	var foot := feet[index]
	foot.start = foot.position
	foot.start_facing = foot.facing
	foot.lift_thigh = foot.thigh_angle
	foot.lift_roll = rad_to_deg(foot.toe_roll)
	foot.lift_tip = rad_to_deg(foot.tip_roll)
	foot.progress = 0
	foot.planted_time = 0.0

	if moving:
		foot.lift = lerpf(WALK_LIFT, RUN_LIFT, run)
		_phase_until_step = 0.5
	else:
		foot.lift = 0.054
		_phase_until_step = 0.20

	# 预测落点和抬脚轨迹使用相同的整帧时长。
	foot.swing_rate = 1.0 / (ceilf(swing_time / dt) * dt)
	_next_foot = 1 - index
	_phase_error = wrapf(0.5 * index - phase, -0.5, 0.5)


func _plan_landing(
		foot: Foot, landing: Transform3D, dt: float, stance_time: float, lead: float,
		predict: Callable, ground: Callable, first_frame: bool
) -> void:
	var middle: Transform3D = predict.call(foot.time_left() + 0.5 * stance_time)
	var travel := middle.origin - landing.origin
	var stride := smoothstep(0.05, 1.1, travel.length() * 2.0 / stance_time)
	var rest := foot.rest(landing)
	# 预测落地后即将停稳时，根据支撑脚的位置决定最后一步的前后错位。
	var support := feet[0] if foot.side > 0 else feet[1]
	var offset := (rest - support.position).dot(landing.basis.x)
	rest += landing.basis.x * clampf(offset, -0.16, 0.16) * (1.0 - maxf(stride, foot.opening))

	# 直行时保持原前跨比例，弯道上限制跨到另一条腿一侧的距离。
	var ahead := clampf(travel.dot(landing.basis.x) * 2 * lead, -0.15, 0.34)
	var across := clampf(travel.dot(landing.basis.z) * 2 * lead, -0.08, 0.08)
	var yaw := landing.basis.x.signed_angle_to(middle.basis.x, Vector3.UP)
	if run > 0:
		# 以支撑开始、结束时同侧髋的轨迹定步宽。转弯时外脚要给后蹬留出空间。
		var release: Transform3D = predict.call(foot.time_left() + stance_time)
		var strike := rest + landing.basis.x * ahead
		var sweep := (foot.rest(release) - strike).dot(release.basis.z)
		across = lerpf(across, foot.side * maxf(0, foot.side * sweep), run)

	# 低速开步时脚掌预转，跑步时脚掌沿着地时的前进方向展开。
	ahead = lerpf(ahead, clampf(ahead, 0.16, 0.26), foot.opening)
	across = lerpf(across, foot.side * OPEN_WIDTH, foot.opening)
	var target := rest + landing.basis.x * ahead + landing.basis.z * across
	var facing := landing.basis.x.rotated(Vector3.UP, (1.0 - run) * clampf(yaw, -TURN_STEP, TURN_STEP))

	# 途中改向时让目标连续移动，摆动末段同时锁定位置和朝向。
	if not first_frame:
		var follow := (1.0 - exp(-24.0 * dt)) * (1.0 - smoothstep(0.60, LOCK_TARGET_AT, foot.progress))
		target = foot.target.lerp(target, follow)
		facing = foot.target_facing.slerp(facing, follow)
	foot.target = ground.call(target)
	foot.target_facing = facing


# 停下时两脚分担体重，走起来后，新脚接住落地时的平衡点。
func _plan_walk(foot: Foot, body: Transform3D, ground: Callable) -> void:
	var support := feet[0] if foot.side > 0 else feet[1]
	var center := foot.rest(body) + body.basis.x * _stride_speed * foot.time_left()
	var lead := _balance_lead()
	var stagger := clampf((center - support.position).dot(body.basis.x), -STAND_OFFSET, STAND_OFFSET)
	var ahead := lerpf(stagger, lead, smoothstep(0.0, STAND_OFFSET, lead))
	foot.target = ground.call(center + body.basis.x * ahead)
	foot.target_facing = body.basis.x


func _swing(
		foot: Foot, body: Transform3D, dt: float, stance_time: float, lead: float,
		predict: Callable, ground: Callable, straight_walk: bool
) -> void:
	var first_frame := foot.progress == 0
	if first_frame:
		foot.start_side = (foot.start - body.origin).dot(body.basis.z)
	foot.progress += dt * foot.swing_rate
	if foot.time_left() < 0.5 * dt:
		foot.progress = 1.0
		foot.just_landed = true
	var t := foot.progress

	var landing := body
	if straight_walk:
		_plan_walk(foot, body, ground)
	else:
		landing = predict.call(foot.time_left())
		if first_frame or t < LOCK_TARGET_AT:
			_plan_landing(foot, landing, dt, stance_time, lead, predict, ground, first_frame)

	var turn := foot.start_facing.signed_angle_to(foot.target_facing, Vector3.UP)
	foot.facing = foot.start_facing.rotated(Vector3.UP, turn * smoothstep(0, 1, t))

	# 离地初段后脚相对髋向后上方延伸。落地前提前完成前摆，脚相对髋回扫。
	var trail := t * (1.0 - t)**4
	var walk_advance := smoothstep(0, 1, t) + 0.75 * t * trail
	var run_advance := t + t**4 * (1.0 - t) - (0.67 + 0.11 * sprint) * trail
	foot.position = foot.start.lerp(foot.target, lerpf(walk_advance, run_advance, run))
	# 跑弯时步宽随身体转动，世界坐标中连接两个脚印的直线会切进弯内。
	if run > 0 and not foot.just_landed:
		var target_side := (foot.target - landing.origin).dot(landing.basis.z)
		var width := lerpf(foot.start_side, target_side, smoothstep(0, 1, t))
		var chord := (foot.position - body.origin).dot(body.basis.z)
		foot.position += body.basis.z * (width - chord) * run
	var arc := (4 * t * (1 - t))**2
	foot.position.y += (foot.lift + 0.035 * foot.opening) * arc
	# 离地初段给后伸留出高度，随后交给骨段自身的折叠。
	foot.position.y += run * (0.46 + 0.60 * sprint) * trail * (1.0 - smoothstep(0.38, 0.52, t))


func _leg_angles(foot: Foot, weight: float, offset: float, alignment: float) -> void:
	# 股骨从竖直向下量起，向前为正。趾骨从地面量起，向下为正。
	const FRONT := 37.0
	var rear := lerpf(-12.0, -31.0, run) - 7.0 * sprint
	var push := lerpf(105.0, 118.0, run) + 6.0 * sprint
	var thigh: float
	var roll: float
	foot.free_swing = 0.0
	foot.tip_roll = 0.0
	# 后脚仍在髋后时逐步卸力，避免松键把正在后蹬的脚直接压平。
	weight = maxf(weight, smoothstep(2.0 * STAND_OFFSET, 3.0 * STAND_OFFSET, -offset))
	foot.push_weight = weight

	if foot.progress >= 1.0:
		thigh = lerpf(FRONT, rear, foot.stance)
		# 承重时膝盖稍向前留，蹬地时再随股骨后摆。
		thigh += lerpf(5.0, 8.0, run) * sin(PI * foot.stance)
		thigh += sprint * 3.0 * sin(TAU * foot.stance) * (1.0 - foot.stance)
		var roll_start := lerpf(0.52, 0.33, run) - 0.03 * sprint
		roll = push * weight * smoothstep(roll_start, 1.0, foot.stance)
		# 后蹬末段，支点从末节移到趾尖。
		var tip_push := lerpf(15.0, 30.0, run) + 18.0 * sprint
		foot.tip_roll = deg_to_rad(tip_push * weight * smoothstep(0.75 - 0.15 * run, 1.0, foot.stance))
	else:
		var t := foot.progress
		thigh = FRONT

		# 各档共用摆动相位。速度越高，后蹬越长，跖骨越早向前转。
		var stride := smoothstep(0, 55, foot.lift_roll)
		var release_end := 0.22 - 0.07 * run * smoothstep(0.65, 1.0, alignment)
		var release := smoothstep(0, release_end, t) * (1.0 - smoothstep(0.68, 1.0, t))
		foot.free_swing = weight * stride * release
		var running := _sample(RUN_ANGLES, t).lerp(_sample(SPRINT_ANGLES, t), sprint)
		foot.swing_angles = _sample(WALK_ANGLES, t).lerp(running, run)

		# 脚趾滞后于跖骨展开，冲刺时自然形成短暂反弓。
		roll = lerpf(foot.lift_roll, weight * lerpf(16.0, 78.0, stride), smoothstep(0, 0.28, t))
		var open_start := 0.38 - 0.20 * run + 0.08 * sprint
		roll *= 1.0 - smoothstep(open_start, 1.0 - 0.22 * run + 0.09 * sprint, t)
		var tip := lerpf(foot.lift_tip, weight * lerpf(20.0, 95.0, stride), smoothstep(0, 0.34, t))
		tip *= 1.0 - smoothstep(0.39 - 0.09 * run + 0.09 * sprint, 1.0, t)
		foot.tip_roll = deg_to_rad(tip)

	foot.thigh_angle = deg_to_rad(thigh)
	foot.toe_roll = deg_to_rad(roll)
	if foot.progress < 1.0:
		var swing := smoothstep(0.04 + 0.10 * run, 0.80, foot.progress)
		foot.thigh_angle = lerpf(foot.lift_thigh, foot.thigh_angle, swing)
		foot.thigh_angle -= deg_to_rad(6.0) * sprint * sin(PI * minf(foot.progress / 0.28, 1.0))
