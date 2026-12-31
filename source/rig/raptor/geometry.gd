extends RefCounted
## 一次构造一个彩色网格。截面沿局部 +X 排列，Y 向上，Z 指向右侧。

var surface := SurfaceTool.new()


func _init() -> void:
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)


static func frame(origin: Vector3, direction: Vector3, side := Vector3.BACK) -> Transform3D:
	var x := direction.normalized()
	var y := side.cross(x)
	if y.length_squared() < 0.0001:
		y = Vector3.UP.cross(x)
	y = y.normalized()
	return Transform3D(Basis(x, y, x.cross(y)), origin)


func triangle(a: Vector3, b: Vector3, c: Vector3, color: Color) -> void:
	surface.set_color(color)
	surface.set_normal((c - a).cross(b - a).normalized())
	surface.add_vertex(a)
	surface.add_vertex(b)
	surface.add_vertex(c)


# [轴向位置, 中心高度, 上下半径, 左右半径, 可选的下一段配色]
func loft(frame_transform: Transform3D, sections: Array, palette: Array, sides := 10) -> void:
	var previous: Array[Vector3] = []
	var colors := palette

	for row in sections:
		var axial: float = row[0]
		var center: float = row[1]
		var height: float = row[2]
		var width: float = row[3]

		var ring: Array[Vector3] = []
		for j in sides:
			var angle := TAU * j / sides
			var point := Vector3(axial, center + height * cos(angle), width * sin(angle))
			ring.append(frame_transform * point)

		if not previous.is_empty():
			for j in sides:
				var k := (j + 1) % sides
				var band := (1.0 - cos(TAU * (j + 0.5) / sides)) * 0.5
				var color_index := mini(int(band * colors.size()), colors.size() - 1)
				var color: Color = colors[color_index]

				triangle(previous[j], ring[j], ring[k], color)
				triangle(previous[j], ring[k], previous[k], color)

		previous = ring
		colors = row[4] if row.size() > 4 else palette


func spindle(
		a: Vector3, b: Vector3, height: float, width: float,
		color: Color, sides := 7
) -> void:
	var length := a.distance_to(b)
	loft(frame(a, b - a), [
		[0, 0, 0, 0],
		[length * 0.28, 0, height, width],
		[length * 0.68, 0, height * 0.83, width * 0.83],
		[length, 0, 0, 0]
	], [color], sides)


func build(parent: Node3D, double_sided := false) -> MeshInstance3D:
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.roughness = 1.0
	mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	if double_sided:
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	surface.set_material(mat)

	var node := MeshInstance3D.new()
	node.mesh = surface.commit()
	parent.add_child(node)
	return node
