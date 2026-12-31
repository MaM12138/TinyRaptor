extends RefCounted
## 灰羽伶盗龙。局部坐标以米为单位，前肢和翼羽共用同一根翼骨。
const Geometry = preload("geometry.gd")
const LegIK = preload("leg_ik.gd")
const LINK := 0.17
const TAIL_COUNT := 10
const INK := Color("211c21")
const CLAW := Color("41383a")

const MANTLE := Color("5b5b60")
const BACK := Color("35363c")
const FLANK := Color("7c7772")
const BUFF := Color("aea499")
const CREAM := Color("d8d0bf")
const MASK := Color("292529")
const BROW := Color("e3d4b8")
const FLIGHT := Color("2c2b31")
const VANE := Color("58545a")
const SPOT := Color("38363a")
const FEET := Color("715743")
const IRIS := Color("cd8134")
const MUZZLE := Color("595051")


# 羽片横向展开，背面轻微拱起。尖端位置随弯曲量变化。
static func _feather(mesh: Geometry, base: Vector3, tip: Vector3, width: float,
		depth: float, color: Color, normal := Vector3.BACK, bend := 0.0) -> void:
	var length := base.distance_to(tip)
	mesh.loft(Geometry.frame(base, tip - base, normal), [
		[0, 0, 0, 0],
		[length * 0.32, bend * 0.65, width * 0.88, depth],
		[length * 0.65, bend, width, depth * 0.84],
		[length * 0.88, bend * 0.56, width * 0.59, depth * 0.44],
		[length, 0, 0, 0],
	], [color], 6)


#region 头部

# 每个半截面从头顶绕到下巴。吻端的上颌略微前探，口缝在嘴角收尖。
# 顺序为 x、头顶、半宽、眉线上缘、眼罩上缘、眼罩下缘、口缝、下巴。
static func head() -> Geometry:
	var mesh := Geometry.new()
	var snout: float = 1.01
	var crown: float = 0.94
	var rows := [
		[-0.157, 0.035, 0.000, 0.033, 0.032,  0.030,  0.029,  0.027],
		[-0.122, 0.091, 0.070, 0.067, 0.058,  0.018, -0.025, -0.064],
		[-0.074, 0.126, 0.099, 0.086, 0.071, -0.002, -0.044, -0.090],
		[-0.017, 0.136, 0.110, 0.103, 0.079, -0.012, -0.047, -0.105],
		[ 0.038, 0.131, 0.108, 0.103, 0.078, -0.009, -0.041, -0.108],
		[ 0.074, 0.116, 0.101, 0.092, 0.069,  0.002, -0.035, -0.096],
		[ 0.100, 0.100, 0.090, 0.078, 0.060,  0.019, -0.033, -0.084],
		[ 0.136, 0.080, 0.077, 0.063, 0.054,  0.029, -0.035, -0.075],
		[ 0.177, 0.066, 0.064, 0.053, 0.048,  0.031, -0.034, -0.064],
		[ 0.228, 0.060, 0.054, 0.049, 0.046,  0.034, -0.024, -0.049],
		[ 0.268, 0.063, 0.050, 0.051, 0.047,  0.035, -0.015, -0.041],
		[ 0.294, 0.058, 0.041, 0.046, 0.042,  0.027, -0.014, -0.038],
		[ 0.307, 0.043, 0.028, 0.035, 0.031,  0.017, -0.016, -0.031],
		[ 0.312, 0.017, 0.000, 0.012, 0.009,  0.006, -0.013, -0.017],
	]
	for side in [-1, 1]:
		var previous: Array[Vector3] = []
		for i in rows.size():
			var row: Array = rows[i]
			var x := _nose_x(row[0], snout)
			var top: float = row[1] * (crown if i < 6 else 1.0)
			var w: float = row[2] * side
			var arch: float = row[3]
			var lid: float = row[4]
			var cheek: float = row[5]
			var lip: float = row[6]
			var chin: float = row[7]
			var seam := 0.0031 if i >= 5 else 0.0002
			var section: Array[Vector3] = [
				Vector3(x, top, 0),
				Vector3(x, lerpf(top, arch, 0.27), w * 0.52),
				Vector3(x, arch, w * 0.83),
				Vector3(x, lid, w * 0.97),
				Vector3(x, lerpf(lid, cheek, 0.54), w),
				Vector3(x, cheek, w * 0.98),
				Vector3(x, lerpf(cheek, lip, 0.73), w * 0.93),
				Vector3(x, lip + seam, w * 0.92),
				Vector3(x, lip - seam, w * 0.90),
				Vector3(x, lerpf(lip, chin, 0.60), w * 0.77),
				Vector3(x, chin, w * 0.39),
				Vector3(x, chin - 0.003, 0),
			]
			if i > 0:
				var fur := MANTLE if i < 7 else MUZZLE
				var stripe := BROW if i < 8 else MUZZLE.lightened(0.08)
				var eye_band := MASK if i < 8 else MUZZLE
				var cheek_color := BUFF if i < 7 else MUZZLE.lightened(0.13)
				if i < 5:
					cheek_color = Color("685247")
				var jaw := MUZZLE.lightened(0.1)
				var colors := [
					BACK if i < 9 else MUZZLE.darkened(0.15), fur, stripe,
					eye_band, eye_band.lightened(0.045) if i < 7 else MUZZLE,
					cheek_color, jaw if i < 8 else cheek_color,
					INK if i >= 5 else jaw, cheek_color if i > 10 else jaw, jaw, jaw
				]
				for j in colors.size():
					var a := previous[j]
					var b := section[j]
					var c := section[j + 1]
					var d := previous[j + 1]
					if side == 1:
						mesh.triangle(a, b, c, colors[j])
						mesh.triangle(a, c, d, colors[j])
					else:
						mesh.triangle(a, c, b, colors[j])
						mesh.triangle(a, d, c, colors[j])
			previous = section

		# 鼻孔和角质边缘沿吻部收窄，眉羽向后汇入鬓羽。
		_feather(mesh, Vector3(-0.013, 0.093, side * 0.097),
			Vector3(-0.184, -0.011, side * 0.084), 0.014, 0.014, BROW, Vector3.BACK, -0.011)
		for i in 5:
			var u := i / 4.0
			var p := Vector3(_nose_x(0.148 + 0.118 * u, snout), -0.021 + 0.017 * u * u, side * (0.067 - 0.022 * u))
			mesh.spindle(p - Vector3.RIGHT * 0.004, p + Vector3.RIGHT * 0.004, 0.0028, 0.0026, MUZZLE.darkened(0.28))
		var nostril := Vector3(_nose_x(0.242, snout), 0.025, 0.052 * side)
		var axis := Vector3(0.017, 0.005, -0.0016 * side)
		mesh.spindle(nostril - axis, nostril + axis, 0.008, 0.0035, MASK, 10)
		mesh.spindle(nostril - axis * 0.64, nostril + axis * 0.84, 0.005, 0.0042, INK, 10)
		for j in 4:
			var start := Vector3(0.019 - j * 0.004, 0.069 - 0.021 * j, side * 0.104)
			var end := Vector3(-0.129 - 0.006 * j, 0.018 - 0.017 * j, 0.081 * side)
			var color := BROW if j == 0 else MASK.lightened(0.055 * (j % 2))
			_feather(mesh, start, end, 0.015, 0.012, color, Vector3.BACK, -0.007)
		_feather(mesh, Vector3(0.107, 0.067, side * 0.081),
			Vector3(-0.078, 0.085, side * 0.098), 0.013, 0.016, BROW, Vector3.BACK, -0.013)
		for j in 3:
			var start := Vector3(0.038, -0.014 - 0.012 * j, side * (0.098 - 0.004 * j))
			var end := Vector3(-0.109 - 0.013 * j, -0.034 - 0.018 * j, side * 0.079)
			_feather(mesh, start, end, 0.012, 0.013, MUZZLE)

	# 后枕羽束从额顶顺向后掠。
	var sweep: float = 0.152
	for j in range(-3, 4):
		var t := absf(j / 3.0)
		var start := Vector3(0.084 - t * 0.043, crown * (0.103 - 0.028 * t), j * 0.017)
		var tip := Vector3(-sweep + 0.029 * t, 0.141 * crown - 0.052 * t * t, j * 0.030)
		tip.y -= 0.048 * (1.0 - t)
		_feather(mesh, start, tip, 0.026, 0.016, BACK if j % 2 == 0 else MANTLE,
			Vector3.UP, -0.003 * j)
	return mesh


static func _nose_x(x: float, snout: float) -> float:
	return x + maxf(0.0, x - 0.10) * (snout - 1.0)


static func eyes() -> Geometry:
	var mesh := Geometry.new()
	# 眼球略朝前，眼睑随整组网格绕 y = 0 眨动。
	for side in [-1, 1]:
		var center := Vector3(0.051, 0, 0.107 * side)
		var forward := Vector3(0.985, 0, -0.174 * side)
		var normal := Vector3(0.174, 0, 0.985 * side)
		var radius: float = 0.028
		for layer in [
			[0.0, 0.0, 0.000, 1.35, 1.09, MASK.lightened(0.17)],
			[0.0, 0.0, 0.003, 1.21, 1.00, INK],
			[0.003, 0.0, 0.006, 0.86, 0.84, IRIS.darkened(0.26)],
			[0.003, -0.002, 0.009, 0.76, 0.73, IRIS],
			[0.006, 0.001, 0.012, 0.49, 0.56, Color("17151a")],
			[0.0, 0.011, 0.016, 0.145, 0.14, Color.WHITE],
			[0.013, -0.008, 0.015, 0.060, 0.06, CREAM],
		]:
			var p: Vector3 = center + forward * layer[0] + Vector3.UP * layer[1] + normal * layer[2]
			var rx: float = radius * layer[3]
			var ry: float = radius * layer[4]
			var frame := Geometry.frame(p, normal, forward * -side)
			mesh.loft(frame, [
				[-0.004, 0, 0, 0], [0, 0, ry, rx], [0.002, 0, ry * 0.90, rx * 0.90],
				[0.003, 0, 0, 0],
			], [layer[5]], 16)
	return mesh
#endregion

#region 躯干与颈羽

# 按截面插值在表面取点，随胸腹曲线排布羽斑。
static func _surface(rows: Array, x: float, angle: float) -> Vector3:
	for i in range(1, rows.size()):
		var a: Array = rows[i - 1]
		var b: Array = rows[i]
		if x > b[0]:
			continue
		var u := inverse_lerp(a[0], b[0], x)
		var y := lerpf(a[1], b[1], u) + cos(angle) * lerpf(a[2], b[2], u)
		return Vector3(x, y, sin(angle) * lerpf(a[3], b[3], u))
	return Vector3.ZERO


static func _plumes(mesh: Geometry, rows: Array, x0: float, x1: float, length: float,
		angle: float, count: int, color: Color, width: float) -> void:
	for i in count:
		var x := lerpf(x0, x1, i / float(count - 1))
		var a := angle + 0.052 * sin(i * 3.8 + angle)
		var normal := Vector3(0, cos(a), sin(a))
		var start := _surface(rows, x, a) - normal * 0.007
		var end := _surface(rows, x - length * (1 + 0.1 * sin(1.7 * i)), a * 1.14)
		var c := color.lerp(FLANK, 0.1 + 0.12 * sin(i * 2.3))
		_feather(mesh, start, end + normal * 0.011, width, 0.011, c, normal)


static func torso() -> Geometry:
	var mesh := Geometry.new()
	var rows := [
		[-0.36, -0.012, 0, 0], [-0.275, -0.006, 0.139, 0.128],
		[-0.155, 0.002, 0.184, 0.165], [-0.038, -0.011, 0.214, 0.194],
		[0.095, -0.024, 0.231, 0.201], [0.236, -0.044, 0.249, 0.212],
		[0.382, -0.053, 0.255, 0.215], [0.5, -0.043, 0.233, 0.198],
		[0.607, -0.016, 0.187, 0.159], [0.694, 0.027, 0.109, 0.1], [0.763, 0.046, 0, 0],
	]
	for row in rows:
		row[2] *= 0.94
		row[3] *= 0.95
	mesh.loft(Transform3D.IDENTITY, rows, [BACK, MANTLE, FLANK, BUFF, CREAM, CREAM], 18)
	for s in [-1, 1]:
		_plumes(mesh, rows, -0.133, 0.55, 0.153, 0.13 * s, 13, MANTLE, 0.041)
		_plumes(mesh, rows, -0.12, 0.56, 0.121, 0.42 * s, 12, MANTLE, 0.039)
		_plumes(mesh, rows, -0.12, 0.55, 0.098, 0.61 * s, 10, SPOT, 0.019)
		_plumes(mesh, rows, -0.11, 0.53, 0.118, 0.83 * s, 10, FLANK, 0.033)
		_plumes(mesh, rows, -0.16, 0.54, 0.078, 1.02 * s, 11, SPOT, 0.014)
		_plumes(mesh, rows, 0.23, 0.63, 0.105, 2.38 * s, 9, CREAM, 0.026)
	return mesh


static func neck() -> Geometry:
	var mesh := Geometry.new()
	var rows := [
		[-0.18, -0.018, 0, 0], [-0.065, -0.031, 0.185, 0.164], [0.014, -0.046, 0.174, 0.144],
		[0.105, -0.054, 0.146, 0.115], [0.185, -0.048, 0.120, 0.100],
		[0.262, -0.03, 0.102, 0.090], [0.334, -0.01, 0.097, 0.085],
		[0.402, 0.004, 0.099, 0.087], [0.465, 0.004, 0.097, 0.090],
		[0.537, 0, 0.078, 0.063], [0.59, 0, 0, 0],
	]
	var colors := [BACK, MANTLE, MASK, MASK, MUZZLE, FLANK]
	for row in rows:
		row[2] *= 0.95
	mesh.loft(Transform3D.IDENTITY, rows, colors, 18)
	_plumes(mesh, rows, 0.079, 0.47, 0.118, 0.0, 9, MANTLE, 0.041)
	for s in [-1, 1]:
		_plumes(mesh, rows, 0.092, 0.474, 0.105, 0.48 * s, 9, MANTLE, 0.029)
		_plumes(mesh, rows, 0.074, 0.451, 0.081, 0.78 * s, 8, SPOT, 0.014)
		_plumes(mesh, rows, 0.105, 0.458, 0.108, 1.00 * s, 8, BROW, 0.018)
		_plumes(mesh, rows, 0.096, 0.452, 0.091, 1.27 * s, 9, MASK, 0.018)
		_plumes(mesh, rows, 0.091, 0.438, 0.076, 1.68 * s, 8, MUZZLE, 0.012)
		_plumes(mesh, rows, 0.12, 0.48, 0.107, 2.18 * s, 8, MUZZLE, 0.022)
		_plumes(mesh, rows, 0.12, 0.48, 0.093, 2.63 * s, 8, colors[-1], 0.021)
	return mesh
#endregion

#region 前肢与飞羽

# 同一翼骨局部坐标。肘在后，前臂转向前下，腕向尺侧折，左右掌面相对。
static func wing(side: int) -> Geometry:
	var mesh := Geometry.new()
	var shoulder := Vector3(0.033, 0.041, 0.018 * side)
	var elbow := Vector3(-0.205, -0.095, 0.136 * side)
	var wrist := Vector3(0.063, -0.209, 0.146 * side)
	var knuckle := Vector3(0.045, -0.345, 0.132 * side)
	_arm_segment(mesh, shoulder, elbow, 0.083, 0.055, MANTLE)
	_arm_segment(mesh, elbow, wrist, 0.061, 0.036, FLANK)
	_arm_segment(mesh, wrist, knuckle, 0.041, 0.034, FEET)
	_digits(mesh, wrist, knuckle, side)

	# 次级飞羽沿尺骨后缘排列，初级飞羽从掌部接续，前缘让出指爪。
	for i in 19:
		var u := i / 18.0
		var base := elbow.lerp(wrist, i / 12.0) if i <= 12 else wrist.lerp(knuckle, (i - 12) / 6.0)
		var tip := Vector3(-0.452 + 0.385 * pow(u, 1.38),
			-0.224 - 0.36 * sin(1.57 * u), side * (0.138 + 0.029 * sin(u * PI)))
		tip.x += 0.069 * (1.0 - u)
		tip.y += 0.031 * u
		base.z += (0.007 + 0.018 * u) * side
		tip.z += 0.002 * i * side
		_flight_feather(mesh, base, tip, i, u)

	# 大覆羽与小覆羽的根部分别落在前臂和上臂外侧。
	for i in 13:
		var u := i / 12.0
		var base := elbow.lerp(wrist, u) + Vector3(0, 0.032, (0.026 + 0.013 * (1 - u)) * side)
		var tip := Vector3(-0.359 + 0.372 * u, -0.187 - 0.215 * u, (0.178 + 0.03 * u) * side)
		_feather(mesh, base, tip, 0.035, 0.017, MANTLE.darkened(0.06 * (i % 3)), Vector3.BACK, -0.013)
		_feather(mesh, base.lerp(tip, 0.42), tip + Vector3(0, 0, 0.011 * side),
			0.012, 0.009, BACK)
	for i in 11:
		var u := i / 10.0
		var base := Vector3(0.074 - 0.262 * u, 0.072 - 0.116 * u, (0.04 + 0.101 * u) * side)
		var tip := Vector3(0.046 - 0.35 * u, -0.265 + 0.131 * u, (0.211 - 0.01 * u) * side)
		var mid := base.lerp(tip, 0.65) + Vector3(0.0, 0, 0.041 * side)
		_feather(mesh, base, tip, 0.044, 0.029, MANTLE.darkened(0.09 * (i % 3)))
		_feather(mesh, base, mid, 0.041, 0.034, MANTLE if i % 3 else BACK)
		_feather(mesh, mid.lerp(base, 0.25), tip, 0.016, 0.012, FLANK)
	return mesh


static func _arm_segment(mesh: Geometry, a: Vector3, b: Vector3, r: float, end: float, color: Color) -> void:
	var d := a.distance_to(b)
	mesh.loft(Geometry.frame(a, b - a), [
		[-r * 0.77, 0, 0, 0], [-r * 0.35, 0, r * 0.72, r * 0.65],
		[0, 0, r * 0.91, r * 0.84], [d * 0.27, 0, r, r * 0.87],
		[d * 0.76, 0, end * 0.95, end * 0.94], [d, 0, end, end],
		[d + end * 0.72, 0, 0, 0],
	], [color, color, color.lightened(0.13)], 10)


static func _digits(mesh: Geometry, wrist: Vector3, knuckle: Vector3, side: int) -> void:
	# 拇指根较高，第二指最长。指节依次向掌面弯曲，爪尖向内钩。
	for i in 3:
		var base := wrist.lerp(knuckle, 0.52 if i == 0 else 0.92)
		base.x += 0.023 * (1 - i)
		var length: float = [0.094, 0.137, 0.109][i]
		var radius: float = [0.016, 0.014, 0.011][i]
		var n := i + 1
		var offset: float = [0.038, 0.014, -0.025][i]
		var point := base
		for j in n:
			var u := (j + 1.0) / n
			var end := base + Vector3(offset * u - 0.019 * u * u, -length * u, -0.046 * u * u * side)
			_arm_segment(mesh, point, end, radius, radius * 0.90, FEET)
			point = end
		var axis := Vector3(offset * 0.22 - 0.016, -0.041, -0.041 * side)
		var frame := Geometry.frame(point, axis, Vector3.RIGHT * side)
		mesh.loft(frame, [
			[-0.012, 0, 0, 0], [0, 0, radius, radius * 0.8], [0.021, 0.003, radius * 0.88, radius * 0.61],
			[0.041, 0.011, radius * 0.56, radius * 0.42], [0.054, 0.036, 0, 0],
		], [CLAW, INK], 8)


static func _flight_feather(mesh: Geometry, base: Vector3, tip: Vector3, i: int, u: float) -> void:
	var d := base.distance_to(tip)
	var w := 0.034 - 0.007 * u
	var color := VANE.darkened(0.06 * (i % 3))
	mesh.loft(Geometry.frame(base, tip - base), [
		[0, 0, 0, 0], [d * 0.27, -0.009, w, 0.014, [FLIGHT]],
		[d * 0.53, -0.017, w, 0.013, [FLANK]],
		[d * 0.59, -0.018, w, 0.012, [color]],
		[d * 0.78, -0.014, w * 0.96, 0.011, [color.darkened(0.18)]],
		[d * 0.92, -0.007, w * 0.68, 0.007, [FLIGHT]],
		[d * 0.98, -0.002, w * 0.36, 0.003, [FLIGHT]], [d, 0, 0, 0],
	], [MANTLE], 8)
#endregion


#region 尾羽和后肢

static func tail(i: int) -> Geometry:
	var mesh := Geometry.new()
	var radii := [0.166, 0.131, 0.101, 0.080, 0.063, 0.051, 0.044, 0.037, 0.030, 0.023, 0.011]
	var r: float = radii[i]
	var end: float = radii[i + 1]
	var colors := [BACK, MANTLE, FLANK, BUFF, BUFF] if i < 5 else [FLIGHT, VANE, VANE, FLANK]
	mesh.loft(Transform3D.IDENTITY, [
		[-0.042, 0, 0, 0], [-0.01, 0, r, r * 0.92], [LINK, 0, end, end * 0.92],
		[LINK + 0.037, 0, 0, 0],
	], colors, 14)
	for side in [-1, 1]:
		for j in 4:
			var t := j * 0.25
			var f := (i + t) / TAIL_COUNT
			var h := lerpf(r, end, t)
			var base := Vector3(LINK * t, 0.48 * h, 0.55 * h * side)
			var tip := base + Vector3(0.125, -h * 0.69, 0.34 * h * side)
			if i < 5:
				_feather(mesh, base, tip, 0.023, 0.017, SPOT if (i * 4 + j) % 3 == 0 else MANTLE)
				_feather(mesh, base, tip + Vector3(0.037, 0.42 * h, 0), 0.014, 0.012, FLANK)
			else:
				_feather(mesh, base, tip, 0.026, 0.014, VANE)
			if i < 3:
				continue
			# 扇面向后逐步增宽，羽片跨过下一节的接缝。
			var fullness := smoothstep(0.29, 0.82, f)
			var span := lerpf(0.027, 0.104, fullness)
			span *= 1.0 - 0.95 * smoothstep(0.85, 1.03, f)
			var root := Vector3(LINK * t, 0.009, 0.3 * h * side)
			var point := root + Vector3(0.184 + 0.074 * fullness, -0.049 - 0.025 * fullness, span * side)
			var color := FLIGHT.lightened(0.03 * (j % 3)) if i >= 5 else MANTLE
			_feather(mesh, root, point, 0.041, 0.013, color.darkened(0.046 * (j % 3)), Vector3.UP)
			_feather(mesh, root, root.lerp(point, 0.75) + Vector3.UP * 0.019, 0.028, 0.011,
				FLIGHT if i > 4 else BACK, Vector3.UP)
	if i == 9:
		_feather(mesh, Vector3(0.08, 0, 0), Vector3(0.426, -0.058, 0), 0.053, 0.016, VANE, Vector3.UP)
	return mesh


static func thigh() -> Geometry:
	var mesh := Geometry.new()
	var d := LegIK.FEMUR
	var rows := [
		[-0.152, 0, 0, 0], [-0.09, -0.012, 0.125, 0.090],
		[0, -0.021, 0.168, 0.117], [d * 0.29, -0.028, 0.176, 0.122],
		[d * 0.54, -0.021, 0.150, 0.106], [d * 0.78, -0.01, 0.114, 0.080],
		[d, 0, 0.082, 0.071], [d + 0.048, 0, 0.057, 0.046], [d + 0.076, 0, 0, 0],
	]
	var colors := [MANTLE, FLANK, BUFF, BUFF]
	mesh.loft(Transform3D.IDENTITY, rows, colors, 14)
	for s in [-1, 1]:
		for j in 6:
			var a: float = (0.73 + j * 0.36) * s
			var normal := Vector3(0, cos(a), sin(a))
			for k in 3:
				var x := -0.015 + 0.09 * k + 0.021 * sin(4.0 * j)
				var base := _surface(rows, x, a) - normal * 0.009
				var tip := _surface(rows, x + 0.146, a + 0.21 * s) + normal * 0.013
				var c: Color = colors[mini(k + 1, 3)]
				_feather(mesh, base, tip, 0.033, 0.013, c.darkened((j % 3) * 0.05), normal)
	return mesh


static func shin() -> Geometry:
	var mesh := Geometry.new()
	var d := LegIK.SHIN
	var colors := [MUZZLE, FLANK, BUFF]
	mesh.loft(Transform3D.IDENTITY, [
		[-0.079, 0, 0, 0], [0, 0, 0.081, 0.069],
		[d * 0.23, -0.013, 0.092, 0.074], [d * 0.43, -0.018, 0.083, 0.065],
		[d * 0.67, -0.012, 0.061, 0.050], [d * 0.89, -0.003, 0.042, 0.039],
		[d, 0, 0.041, 0.038, [FEET]], [d + 0.037, 0, 0, 0],
	], colors, 12)
	for i in 11:
		var a := TAU * i / 11.0
		var n := Vector3(0, cos(a), sin(a))
		var base := Vector3(0.171, -0.018, 0) + n * 0.060
		var tip := Vector3(0.337 + 0.023 * sin(i * 3.7), 0, 0) + n * 0.047
		_feather(mesh, base, tip, 0.021, 0.011, colors[1] if i % 3 else colors[0], n)
	return mesh


static func shank() -> Geometry:
	var mesh := Geometry.new()
	var d := LegIK.METATARSUS
	mesh.loft(Transform3D.IDENTITY, [
		[-0.032, 0, 0, 0], [0, 0, 0.036, 0.032], [0.027, 0, 0.030, 0.027],
		[d * 0.65, 0, 0.022, 0.021], [d, 0, 0.028, 0.028], [d + 0.022, 0, 0, 0],
	], [FEET.lightened(0.19), FEET, FEET.darkened(0.15)], 10)
	for i in 7:
		var x := 0.039 + 0.020 * i
		var p := Vector3(x, 0.021 + 0.005 * absf(i - 4) / 4, 0)
		mesh.spindle(p - Vector3.RIGHT * 0.015, p + Vector3.RIGHT * 0.016, 0.005, 0.016, FEET.lightened(0.24))
	return mesh


static func toes(side: int) -> Geometry:
	var mesh := Geometry.new()

	for j in [-1, 1]:
		var hinge := Vector3(LegIK.TOES, 0, 0.038 * j)
		mesh.spindle(Vector3(-0.04, 0, 0), hinge + Vector3.RIGHT * 0.021, 0.027, 0.025, FEET)

	var claw := Vector3(0.066, 0.055, -0.041 * side)
	mesh.spindle(Vector3.ZERO, claw, 0.023, 0.021, FEET)
	mesh.loft(Transform3D(Basis.IDENTITY, claw), [
		[-0.017,     0,     0,     0],
		[     0, 0.012, 0.022, 0.015],
		[ 0.035, 0.056, 0.018, 0.013],
		[ 0.064, 0.065, 0.012, 0.009],
		[  0.09,  0.04,     0,     0],
	], [CLAW, INK], 9)

	return mesh


static func toe_tips() -> Geometry:
	var mesh := Geometry.new()
	for j in [-1, 1]:
		var hinge := Vector3(0, 0, 0.038 * j)
		var pad := hinge + Vector3(0.032, -0.003, 0.007 * j)
		var tip := hinge + Vector3(LegIK.TIP, -0.025, 0.013 * j)
		mesh.spindle(hinge - Vector3.RIGHT * 0.024, pad, 0.027, 0.022, FEET)
		mesh.spindle(hinge, tip, 0.015, 0.016, INK)
	return mesh


#endregion
