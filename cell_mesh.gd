extends RefCounted
## セルの防爆弁側の端面（穴あき）のメッシュ
##  surface 0: 端面の円環（缶と同じ材質で塗る）
##  surface 1: 穴の内壁と奥の面。外から見ると裏面になる向きで作る
##             （缶のシェーダーは裏面を暗く塗るので、そのまま穴の陰になる）


## r_out: 缶の半径, r_hole: 穴の半径, depth: 穴の深さ,
## y_end: 端面の高さ（ローカル）, outward: 端面の向き（+1 = +Y, -1 = -Y）
static func vent_end(r_out: float, r_hole: float, depth: float, y_end: float, outward: float, seg := 48) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var up := Vector3(0, outward, 0)
	var y_floor := y_end - outward * depth

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in seg:
		var a0 := TAU * i / seg
		var a1 := TAU * (i + 1) / seg
		var o0 := Vector3(cos(a0) * r_out, y_end, sin(a0) * r_out)
		var o1 := Vector3(cos(a1) * r_out, y_end, sin(a1) * r_out)
		var h0 := Vector3(cos(a0) * r_hole, y_end, sin(a0) * r_hole)
		var h1 := Vector3(cos(a1) * r_hole, y_end, sin(a1) * r_hole)
		_tri(st, o0, o1, h1, up)
		_tri(st, o0, h1, h0, up)
	st.commit(mesh)

	st = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in seg:
		var a0 := TAU * i / seg
		var a1 := TAU * (i + 1) / seg
		var d0 := Vector3(cos(a0), 0, sin(a0))
		var d1 := Vector3(cos(a1), 0, sin(a1))
		var t0 := d0 * r_hole + Vector3(0, y_end, 0)
		var t1 := d1 * r_hole + Vector3(0, y_end, 0)
		var b0 := d0 * r_hole + Vector3(0, y_floor, 0)
		var b1 := d1 * r_hole + Vector3(0, y_floor, 0)
		var n := (d0 + d1).normalized()   # 内壁は軸から外向きを表にする
		_tri(st, t0, t1, b1, n)
		_tri(st, t0, b1, b0, n)
		_tri(st, Vector3(0, y_floor, 0), b0, b1, -up)   # 奥の面は内向きを表にする
	st.commit(mesh)
	return mesh


## 法線 n の側から見て表になる向きで三角形を加える（Godot は時計回りが表）
static func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, n: Vector3) -> void:
	if (c - a).cross(b - a).dot(n) < 0.0:
		var tmp := b
		b = c
		c = tmp
	for v in [a, b, c]:
		st.set_normal(n)
		st.add_vertex(v)
