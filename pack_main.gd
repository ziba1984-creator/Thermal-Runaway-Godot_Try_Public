extends Node3D
## 4680 密閉パックの類焼デモ（14直列 2×7 / 28直列 4×7。シーンの layout_kind で選ぶ）
## セルをクリック（または N キー）で釘刺し → 熱暴走 → 隣接セルへ熱連鎖。
## 座標は 1 unit = 1 cm。セルは直立（上が正極、下が負極側の防爆弁 → 底のベント流路へ噴出）。
## バスバーはすべて上面：正極端子 → 隣のセルの缶の縁（負極）。

const PackSim := preload("res://pack_sim.gd")
const JetFX := preload("res://jet_fx.gd")
const PackFX := preload("res://pack_fx.gd")
const PackGraph := preload("res://pack_graph.gd")
const PackMap := preload("res://pack_map.gd")
const OrbitCam := preload("res://orbit_camera.gd")
const SettingsDialog := preload("res://settings_dialog.gd")
const PackLayout := preload("res://pack_layout.gd")
const PackSection := preload("res://pack_section.gd")
const CellMesh := preload("res://cell_mesh.gd")

@export var layout_kind := "14s"
const R_U := 2.3
const H_U := 8.0
const PITCH_U := 4.8
const CELL_BOTTOM := 1.5          # ベント流路の高さ
const IN_Y := 11.4                # 筐体内寸（高さ）。幅・奥行きの半分はレイアウトから
const WALL := 0.4
const VENT_HOLE_R := 1.1          # 防爆弁の穴の半径（底面）
const T_RANGE := 1200.0

const EVENT_TEXT := {
	"nail": "#%d 釘刺し（内部短絡）",
	"runaway": "#%d 熱暴走",
	"cell_vent": "#%d 防爆弁 開放",
	"pack_vent": "パック圧力解放弁 開放",
	"cell_rupture": "#%d 缶 側面破裂",
}

var sim: PackSim
var layout: PackLayout
var ncell := 14
var in_x := 17.6
var in_z := 5.6
var section: PackSection
var section_planes: Node3D
var show_sections := true
var contact_idx := 0
var temp_img: Image
var temp_tex: ImageTexture
var cell_mat: ShaderMaterial
var cells: Array[MeshInstance3D] = []
var vent_covers: Array[MeshInstance3D] = []   # 底面の防爆弁（開弁で消え、穴が見える）
var labels: Array[Label3D] = []
var fx: PackFX
var jet: JetFX
var cam: OrbitCam
var fog_mat: FogMaterial
var front_wall: MeshInstance3D
var lid: MeshInstance3D
var front_mat_glass: StandardMaterial3D
var front_mat_solid: StandardMaterial3D
var holder: CSGCombiner3D
var holder_mat: StandardMaterial3D
var sheets: Node3D
var cold_plate_mat: StandardMaterial3D
var tim_mat: StandardMaterial3D
var vent_disc: MeshInstance3D
var vent_hole: MeshInstance3D   # 圧力解放弁の穴（弁が飛ぶと見える）

var font: SystemFont
var phase_label: Label
var info_label: Label
var log_label: Label
var help_label: Label
var graph: PackGraph
var pmap: PackMap

var paused := false
var user_speed := 1.0
var cutaway := true
var thermal_view := false
var hover_cell := -1
var _press_pos := Vector2.ZERO
var _events_seen := 0
var _log: PackedStringArray = []
var _flash := 0.0

# 検証用: -- --trigger=4 --warp=秒 --screenshot=path --frames=N --insulation --thermal
var screenshot_path := ""
var shot_frames := 200
var frame_count := 0


func _ready() -> void:
	layout = PackLayout.make(layout_kind)
	ncell = layout.ncell
	in_x = layout.cols * PITCH_U * 0.5 + 0.8
	in_z = layout.rows * PITCH_U * 0.5 + 0.8
	sim = PackSim.new(SimulationSettings.pack, layout)
	font = SystemFont.new()
	font.font_names = PackedStringArray(["Yu Gothic UI", "Meiryo", "MS Gothic", "sans-serif"])
	_build_environment()
	_build_lab()
	_build_pack()
	_build_cells()
	fx = PackFX.new()
	add_child(fx)
	var bottoms: Array[Vector3] = []
	for c in ncell:
		var p := _cell_pos(c)
		bottoms.append(Vector3(p.x, CELL_BOTTOM - 0.05, p.z))
	fx.setup(bottoms)
	jet = JetFX.new()
	jet.position = Vector3(in_x + WALL + 0.2, 2.2, 0)
	add_child(jet)
	cam = OrbitCam.new()
	cam.target = Vector3(9, 3, 0) if layout.rows <= 2 else Vector3(6, 3, 0)
	cam.distance = 68.0 if layout.rows <= 2 else 74.0
	cam.pitch = -0.42 if layout.rows > 2 else -0.24
	cam.yaw = 0.2
	add_child(cam)
	_build_hud()
	_apply_settings()

	var args := OS.get_cmdline_user_args()
	for arg in args:
		if arg == "--insulation":
			sim.insulation = true
		elif arg == "--thermal":
			thermal_view = true
	_apply_settings()
	for arg in args:
		if arg.begins_with("--trigger="):
			_nail(arg.get_slice("=", 1).to_int() - 1)
		elif arg.begins_with("--warp="):
			var warp := arg.get_slice("=", 1).to_float()
			while sim.t < warp - 1e-6:
				sim.advance(minf(0.25, warp - sim.t), 1000000)
				_record()
		elif arg.begins_with("--screenshot="):
			screenshot_path = arg.get_slice("=", 1)
		elif arg.begins_with("--frames="):
			shot_frames = arg.get_slice("=", 1).to_int()


# ------------------------------------------------------------
# 構築
# ------------------------------------------------------------
func _mat(color: Color, metallic := 0.0, roughness := 0.7) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.metallic = metallic
	m.roughness = roughness
	return m


func _box(parent: Node, size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = pos
	mi.material_override = mat
	parent.add_child(mi)
	return mi


func _cell_pos(c: int) -> Vector3:
	var xz := sim.cell_xz(c) * 100.0   # m → cm
	return Vector3(xz.x, CELL_BOTTOM + H_U * 0.5, xz.y)


func _build_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.015, 0.017, 0.022)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.35, 0.38, 0.45)
	env.ambient_light_energy = 0.45
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.glow_enabled = true
	env.glow_intensity = 0.9
	env.glow_bloom = 0.06
	env.glow_hdr_threshold = 1.0
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.0
	env.volumetric_fog_length = 160.0
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-55, 30, 0)
	key.light_energy = 0.6
	key.shadow_enabled = true
	add_child(key)
	var spot := SpotLight3D.new()
	add_child(spot)
	spot.look_at_from_position(Vector3(-10, 55, 40), Vector3(0, 4, 0))
	spot.light_energy = 6.0
	spot.spot_range = 120.0
	spot.spot_angle = 30.0
	spot.shadow_enabled = true


func _build_lab() -> void:
	var floor_y := -WALL
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(600, 2, 600)
	cs.shape = box
	cs.position.y = floor_y - 1.0
	body.add_child(cs)
	var fm := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(600, 600)
	fm.mesh = plane
	fm.position.y = floor_y
	fm.material_override = _mat(Color(0.16, 0.16, 0.17), 0.5, 0.6)
	body.add_child(fm)
	add_child(body)
	var pcol := GPUParticlesCollisionBox3D.new()
	pcol.size = Vector3(600, 4, 600)
	pcol.position.y = floor_y - 2.0
	add_child(pcol)
	# パック内の床（ベント流路の底）
	var pin := GPUParticlesCollisionBox3D.new()
	pin.size = Vector3(in_x * 2.0, 2.0, in_z * 2.0)
	pin.position.y = -1.0
	add_child(pin)


func _build_pack() -> void:
	var alu := _mat(Color(0.72, 0.74, 0.77), 0.8, 0.35)
	var ox := in_x + WALL * 0.5
	var oz := in_z + WALL * 0.5
	var full_x := in_x * 2.0 + WALL * 2.0
	# 床・奥・左右
	_box(self, Vector3(full_x, WALL, in_z * 2.0 + WALL * 2.0), Vector3(0, -WALL * 0.5, 0), alu)
	_box(self, Vector3(full_x, IN_Y, WALL), Vector3(0, IN_Y * 0.5, -oz), alu)
	_box(self, Vector3(WALL, IN_Y, in_z * 2.0), Vector3(-ox, IN_Y * 0.5, 0), alu)
	_box(self, Vector3(WALL, IN_Y, in_z * 2.0), Vector3(ox, IN_Y * 0.5, 0), alu)
	# 手前の壁（カットアウェイ時はガラス風）
	front_mat_solid = alu
	front_mat_glass = StandardMaterial3D.new()
	front_mat_glass.albedo_color = Color(0.7, 0.8, 0.9, 0.08)
	front_mat_glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	front_mat_glass.roughness = 0.05
	front_mat_glass.metallic = 0.2
	front_wall = _box(self, Vector3(full_x, IN_Y, WALL), Vector3(0, IN_Y * 0.5, oz), front_mat_glass)
	lid = _box(self, Vector3(full_x, WALL, in_z * 2.0 + WALL * 2.0), Vector3(0, IN_Y + WALL * 0.5, 0), alu)

	# 冷却板（セル上面）
	cold_plate_mat = _mat(Color(0.45, 0.6, 0.85), 0.7, 0.4)
	_box(self, Vector3(in_x * 2.0 - 0.4, 0.8, in_z * 2.0 - 0.4), Vector3(0, CELL_BOTTOM + H_U + 0.9, 0), cold_plate_mat)
	# 冷却板とバスバーの間の絶縁性の伝熱シート（TIM）
	tim_mat = _mat(Color(0.25, 0.25, 0.28), 0.0, 0.9)
	_box(self, Vector3(in_x * 2.0 - 0.4, 0.3, in_z * 2.0 - 0.4), Vector3(0, CELL_BOTTOM + H_U + 0.45, 0), tim_mat)

	# セルホルダー
	holder_mat = _mat(Color(0.75, 0.77, 0.8), 0.8, 0.4)
	holder = CSGCombiner3D.new()
	add_child(holder)
	if layout.holder == "clamp":
		# 上下の樹脂ホルダでセルを挟む（上：肩を押さえる、下：底を受ける。下側の穴から弁がベント流路に面する）
		_holder_plate(CELL_BOTTOM + H_U - 0.5, 1.0)
		_holder_plate(CELL_BOTTOM + 0.5, 1.0)
		# 下ホルダの脚（ベント流路の高さを確保）
		for sx in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				_box(self, Vector3(0.8, CELL_BOTTOM, 0.8), Vector3(sx * (in_x - 0.6), CELL_BOTTOM * 0.5, sz * (in_z - 0.6)), holder_mat)
	else:
		# 胴の下部を穴あき板で保持
		_holder_plate(CELL_BOTTOM + 1.6, 1.2)

	# 直列バスバー（すべて上面）：正極端子 → 隣のセルの缶の縁（負極）
	var copper := _mat(Color(0.85, 0.5, 0.3), 0.9, 0.3)
	var weld := _mat(Color(0.55, 0.45, 0.4), 0.6, 0.6)
	var gasket := _mat(Color(0.08, 0.08, 0.09), 0.0, 0.8)
	var top_y := CELL_BOTTOM + H_U
	for c in ncell:
		# 正極端子のまわりの絶縁ガスケット（その外側の缶の縁が負極）
		var g := MeshInstance3D.new()
		var gm := CylinderMesh.new()
		gm.top_radius = 1.45
		gm.bottom_radius = 1.45
		gm.height = 0.06
		g.mesh = gm
		g.material_override = gasket
		g.position = _cell_pos(c) + Vector3(0, H_U * 0.5 + 0.03, 0)
		add_child(g)
	for bar in layout.busbars:
		var a := _cell_pos(bar[0])
		var b := _cell_pos(bar[1])
		var d := Vector3(a.x - b.x, 0, a.z - b.z).normalized()
		var rim := b + d * (R_U - 0.45)      # 相手セルの缶の縁（こちら側）
		var start := Vector3(a.x, 0, a.z)
		var end := Vector3(rim.x, 0, rim.z)
		var mid := (start + end) * 0.5
		var strip := _box(self, Vector3(start.distance_to(end) + 1.0, 0.15, 1.2), Vector3(mid.x, top_y + 0.2, mid.z), copper)
		strip.rotation.y = -atan2(end.z - start.z, end.x - start.x)
		_box(self, Vector3(0.7, 0.06, 0.7), Vector3(a.x, top_y + 0.3, a.z), weld)
		_box(self, Vector3(0.7, 0.06, 0.7), Vector3(rim.x, top_y + 0.3, rim.z), weld)
	_label3d("+", _cell_pos(0) + Vector3(-3.5, H_U * 0.5 + 3.5, 0), 72, Color(1, 0.4, 0.3))
	_label3d("−", _cell_pos(ncell - 1) + Vector3(-3.5, H_U * 0.5 + 3.5, 0), 72, Color(0.4, 0.7, 1))

	# 類焼対策：セル間断熱シート＋ベント流路の仕切り（列の間と行の間）
	sheets = Node3D.new()
	add_child(sheets)
	var mica := _mat(Color(0.86, 0.82, 0.7), 0.0, 0.8)
	for k in layout.cols - 1:
		var x := (k + 1 - layout.cols * 0.5) * PITCH_U
		_box(sheets, Vector3(0.12, CELL_BOTTOM + H_U, in_z * 2.0 - 0.4), Vector3(x, (CELL_BOTTOM + H_U) * 0.5, 0), mica)
	for k in layout.rows - 1:
		var z := (k + 1 - layout.rows * 0.5) * PITCH_U
		_box(sheets, Vector3(in_x * 2.0 - 0.4, CELL_BOTTOM + H_U, 0.12), Vector3(0, (CELL_BOTTOM + H_U) * 0.5, z), mica)

	# パック圧力解放弁（右側面・ベント流路の高さ）
	vent_disc = MeshInstance3D.new()
	var vm := CylinderMesh.new()
	vm.top_radius = 2.5
	vm.bottom_radius = 2.5
	vm.height = 0.3
	vent_disc.mesh = vm
	vent_disc.rotation_degrees = Vector3(0, 0, 90)
	vent_disc.position = Vector3(in_x + WALL + 0.15, 2.2, 0)
	vent_disc.material_override = _mat(Color(0.9, 0.75, 0.2), 0.6, 0.4)
	add_child(vent_disc)
	# 弁座（壁に取り付けたフランジ。弁が飛んでも残る）
	var seat := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 2.5
	tm.outer_radius = 2.9
	seat.mesh = tm
	seat.rotation_degrees = Vector3(0, 0, 90)
	seat.position = Vector3(in_x + WALL + 0.05, 2.2, 0)
	seat.material_override = _mat(Color(0.6, 0.6, 0.62), 0.8, 0.35)
	add_child(seat)
	# 壁を貫く穴（暗い円筒で表現）
	vent_hole = MeshInstance3D.new()
	var hm := CylinderMesh.new()
	hm.top_radius = 2.5
	hm.bottom_radius = 2.5
	hm.height = WALL + 0.06
	hm.radial_segments = 48
	vent_hole.mesh = hm
	vent_hole.rotation_degrees = Vector3(0, 0, 90)
	vent_hole.position = Vector3(in_x + WALL * 0.5, 2.2, 0)
	vent_hole.material_override = _mat(Color(0.03, 0.03, 0.03), 0.0, 1.0)
	vent_hole.visible = false
	add_child(vent_hole)
	_label3d("圧力解放弁", Vector3(in_x + 3.0, IN_Y + 3.0, 0), 40, Color(1, 0.9, 0.6))

	# パック内の煙（ボリュメトリックフォグ）
	var fog := FogVolume.new()
	fog.size = Vector3(in_x * 2.0, IN_Y, in_z * 2.0)
	fog.shape = RenderingServer.FOG_VOLUME_SHAPE_BOX
	fog.position = Vector3(0, IN_Y * 0.5, 0)
	fog_mat = FogMaterial.new()
	fog_mat.density = 0.0
	fog_mat.albedo = Color(0.25, 0.23, 0.22)
	fog_mat.edge_fade = 0.05
	fog.material = fog_mat
	add_child(fog)


## セル位置に穴のあいたホルダ板（中心高さ y、厚さ t）
func _holder_plate(y: float, t: float) -> void:
	var plate := CSGBox3D.new()
	plate.size = Vector3(in_x * 2.0 - 0.2, t, in_z * 2.0 - 0.2)
	plate.position.y = y
	plate.material = holder_mat
	holder.add_child(plate)
	for c in ncell:
		var hole := CSGCylinder3D.new()
		hole.operation = CSGShape3D.OPERATION_SUBTRACTION
		hole.radius = R_U + 0.02
		hole.height = t + 0.8
		hole.sides = 32
		hole.material = holder_mat
		var p := _cell_pos(c)
		hole.position = Vector3(p.x, y, p.z)
		holder.add_child(hole)


## 断面の位置を3Dに半透明の面で示す
func _update_section_planes() -> void:
	for ch in section_planes.get_children():
		ch.queue_free()
	section_planes.visible = show_sections
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = Color(0.25, 0.8, 1.0, 0.07)
	var edge := _mat(Color(0.3, 0.85, 1.0))
	edge.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var y0 := 0.2
	var y1 := CELL_BOTTOM + H_U + 0.6
	for s in section.selected:
		var n: int = s[1]
		match s[0]:
			"row":
				var z := ((layout.rows - 1) * 0.5 - n) * PITCH_U
				_box(section_planes, Vector3(in_x * 2.0, y1 - y0, 0.02), Vector3(0, (y0 + y1) * 0.5, z), mat)
				_box(section_planes, Vector3(in_x * 2.0, 0.08, 0.08), Vector3(0, y1, z), edge)
			"col":
				var x := (n - (layout.cols - 1) * 0.5) * PITCH_U
				_box(section_planes, Vector3(0.02, y1 - y0, in_z * 2.0), Vector3(x, (y0 + y1) * 0.5, 0), mat)
				_box(section_planes, Vector3(0.08, 0.08, in_z * 2.0), Vector3(x, y1, 0), edge)
			"level":
				var y := CELL_BOTTOM + (n + 0.5) * H_U / PackSim.NZ
				_box(section_planes, Vector3(in_x * 2.0, 0.02, in_z * 2.0), Vector3(0, y, 0), mat)
				_box(section_planes, Vector3(in_x * 2.0, 0.08, 0.08), Vector3(0, y, in_z), edge)


func _build_cells() -> void:
	temp_img = Image.create_empty(ncell, PackSim.NZ, false, Image.FORMAT_RGF)
	temp_tex = ImageTexture.create_from_image(temp_img)
	cell_mat = ShaderMaterial.new()
	cell_mat.shader = load("res://shaders/pack_cell.gdshader")
	cell_mat.set_shader_parameter("temp_tex", temp_tex)
	cell_mat.set_shader_parameter("height", H_U)
	cell_mat.set_shader_parameter("t_range", T_RANGE)
	var cyl := CylinderMesh.new()
	cyl.top_radius = R_U
	cyl.bottom_radius = R_U
	cyl.height = H_U
	cyl.radial_segments = 48
	cyl.rings = 10
	cyl.cap_bottom = false   # 防爆弁側（底面）は穴あきで別に作る
	var vent_end_mesh := CellMesh.vent_end(R_U, VENT_HOLE_R, 0.5, -H_U * 0.5, -1.0)
	var hole_mat := _mat(Color(0.04, 0.035, 0.03), 0.0, 1.0)
	hole_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var cover_mesh := CylinderMesh.new()
	cover_mesh.top_radius = VENT_HOLE_R + 0.15
	cover_mesh.bottom_radius = VENT_HOLE_R + 0.15
	cover_mesh.height = 0.06
	cover_mesh.radial_segments = 32
	var cover_mat := _mat(Color(0.7, 0.7, 0.72), 0.9, 0.3)
	var term_mesh := CylinderMesh.new()
	term_mesh.top_radius = 0.9
	term_mesh.bottom_radius = 0.9
	term_mesh.height = 0.2
	var term_mat := _mat(Color(0.8, 0.8, 0.82), 0.9, 0.25)
	for c in ncell:
		var p := _cell_pos(c)
		var mi := MeshInstance3D.new()
		mi.mesh = cyl
		mi.material_override = cell_mat
		mi.position = p
		mi.set_instance_shader_parameter("cell_u", (c + 0.5) / ncell)
		add_child(mi)
		cells.append(mi)
		var ve := MeshInstance3D.new()
		ve.mesh = vent_end_mesh
		ve.position = p
		ve.set_surface_override_material(0, cell_mat)
		ve.set_surface_override_material(1, hole_mat)
		ve.set_instance_shader_parameter("cell_u", (c + 0.5) / ncell)
		add_child(ve)
		var cover := MeshInstance3D.new()
		cover.mesh = cover_mesh
		cover.material_override = cover_mat
		cover.position = p - Vector3(0, H_U * 0.5 + 0.03, 0)
		add_child(cover)
		vent_covers.append(cover)
		var term := MeshInstance3D.new()
		term.mesh = term_mesh
		term.material_override = term_mat
		term.position = p + Vector3(0, H_U * 0.5 + 0.1, 0)
		add_child(term)
		# クリック判定用
		var body := StaticBody3D.new()
		body.position = p
		body.set_meta("cell", c)
		var cs := CollisionShape3D.new()
		var shape := CylinderShape3D.new()
		shape.radius = R_U
		shape.height = H_U
		cs.shape = shape
		body.add_child(cs)
		add_child(body)
		var l := _label3d("#%d" % (c + 1), p + Vector3(0, H_U * 0.5 + 4.6 + layout.row_col(c).x * 1.4, 0), 36 if layout.rows <= 2 else 30, Color.WHITE)
		labels.append(l)
	_update_texture()


func _label3d(text: String, pos: Vector3, size: int, color: Color) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.font = font
	l.font_size = size
	l.pixel_size = 0.02
	l.outline_size = 10
	l.modulate = color
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.position = pos
	add_child(l)
	return l


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	phase_label = _make_label(28)
	phase_label.anchor_right = 1.0
	phase_label.offset_top = 12.0
	phase_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	layer.add_child(phase_label)

	info_label = _make_label(16)
	info_label.position = Vector2(16, 58)
	layer.add_child(info_label)

	log_label = _make_label(14)
	log_label.position = Vector2(16, 300)
	layer.add_child(log_label)

	pmap = PackMap.new()
	pmap.font = font
	pmap.setup(layout)
	pmap.anchor_left = 1.0
	pmap.anchor_right = 1.0
	pmap.offset_left = -pmap.custom_minimum_size.x - 14.0
	pmap.offset_right = -14.0
	pmap.offset_top = 56.0
	pmap.offset_bottom = 56.0 + pmap.custom_minimum_size.y
	pmap.cell_clicked.connect(_nail)
	layer.add_child(pmap)

	# 断面図：上面図の下から、右下の操作説明の上まで
	section = PackSection.new()
	section.font = font
	section.anchor_left = 1.0
	section.anchor_right = 1.0
	section.anchor_bottom = 1.0
	section.offset_left = -pmap.custom_minimum_size.x - 14.0
	section.offset_right = -14.0
	section.offset_top = pmap.offset_bottom + 8.0
	section.offset_bottom = -180.0
	layer.add_child(section)
	var nail_row: int = layout.row_col(layout.default_nail).x
	section.setup(sim, [["row", nail_row], ["level", PackSim.NZ / 2]])
	section_planes = Node3D.new()
	add_child(section_planes)
	section.selection_changed.connect(_update_section_planes)
	_update_section_planes()

	graph = PackGraph.new()
	graph.font = font
	graph.setup(ncell)
	graph.anchor_top = 1.0
	graph.anchor_bottom = 1.0
	graph.offset_left = 14.0
	graph.offset_right = 740.0
	graph.offset_top = -260.0
	graph.offset_bottom = -14.0
	layer.add_child(graph)

	help_label = _make_label(14)
	help_label.anchor_left = 1.0
	help_label.anchor_right = 1.0
	help_label.anchor_top = 1.0
	help_label.anchor_bottom = 1.0
	help_label.offset_left = -560.0
	help_label.offset_right = -16.0
	help_label.offset_top = -170.0
	help_label.offset_bottom = -14.0
	help_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	help_label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	layer.add_child(help_label)


func _make_label(size: int) -> Label:
	var l := Label.new()
	l.add_theme_font_override("font", font)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", Color.WHITE)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	l.add_theme_constant_override("outline_size", 5)
	return l


# ------------------------------------------------------------
# 操作
# ------------------------------------------------------------
func _nail(c: int) -> void:
	if c < 0 or c >= ncell or sim.cell_runaway_t[c] >= 0.0:
		return
	sim.trigger(c)


func _apply_settings() -> void:
	sim.g_contact = layout.contact_options[contact_idx][1]
	# 14直列：アルミ／樹脂の保持板。28直列：樹脂ホルダ
	var metal: bool = layout.holder == "plate" and contact_idx == 0
	holder_mat.albedo_color = Color(0.75, 0.77, 0.8) if metal else Color(0.12, 0.12, 0.13)
	holder_mat.metallic = 0.8 if metal else 0.0
	section.visible = show_sections
	section_planes.visible = show_sections
	sheets.visible = sim.insulation
	# 透視時は冷却板と伝熱シートを半透明にして、上面のバスバーを見せる
	var plate_col := Color(0.45, 0.6, 0.85) if sim.cooling else Color(0.55, 0.55, 0.57)
	plate_col.a = 0.22 if cutaway else 1.0
	cold_plate_mat.albedo_color = plate_col
	tim_mat.albedo_color = Color(0.25, 0.25, 0.28, 0.15 if cutaway else 1.0)
	for m in [cold_plate_mat, tim_mat]:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA if cutaway else BaseMaterial3D.TRANSPARENCY_DISABLED
	cell_mat.set_shader_parameter("thermal", thermal_view)
	front_wall.material_override = front_mat_glass if cutaway else front_mat_solid
	lid.visible = not cutaway
	help_label.text = "\n".join(PackedStringArray([
		"クリック（3D／上面図）釘刺し　N  #%d に釘刺し　X 断面図：%s" % [layout.default_nail + 1, "表示" if show_sections else "非表示"],
		"H %s：%s　I 断熱シート＋流路仕切り：%s" % ["ホルダー" if layout.holder == "plate" else "セル間", layout.contact_options[contact_idx][0], "あり" if sim.insulation else "なし"],
		"K 冷却：%s　T 表示：%s　C 筐体：%s" % ["ON" if sim.cooling else "OFF", "サーモ" if thermal_view else "実写", "透視" if cutaway else "閉"],
		"Space 一時停止　↑↓ 再生速度　F2 セル設定　R 最初から　Esc メニュー",
		"左ドラッグ 回転　右ドラッグ 移動　ホイール ズーム"]))


func _unhandled_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb != null and mb.button_index == MOUSE_BUTTON_LEFT:
		if mb.pressed:
			_press_pos = mb.position
		elif mb.position.distance_to(_press_pos) < 6.0:
			var c := _pick(mb.position)
			if c >= 0:
				_nail(c)
	var mm := event as InputEventMouseMotion
	if mm != null and mm.button_mask == 0:
		var h := _pick(mm.position)
		if h != hover_cell:
			if hover_cell >= 0:
				cells[hover_cell].set_instance_shader_parameter("highlight", 0.0)
			hover_cell = h
			if h >= 0:
				cells[h].set_instance_shader_parameter("highlight", 1.0)
			graph.highlight = h
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	match key.physical_keycode:
		KEY_F2:
			_open_settings()
		KEY_N:
			_nail(layout.default_nail)
		KEY_X:
			show_sections = not show_sections
		KEY_H:
			contact_idx = (contact_idx + 1) % layout.contact_options.size()
		KEY_I:
			sim.insulation = not sim.insulation
		KEY_K:
			sim.cooling = not sim.cooling
		KEY_T:
			thermal_view = not thermal_view
		KEY_C:
			cutaway = not cutaway
		KEY_SPACE:
			paused = not paused
		KEY_UP:
			user_speed = minf(user_speed * 2.0, 128.0)
		KEY_DOWN:
			user_speed = maxf(user_speed * 0.5, 0.0625)
		KEY_R:
			get_tree().reload_current_scene()
			return
		KEY_ESCAPE:
			get_tree().change_scene_to_file("res://menu.tscn")
			return
	_apply_settings()


func _pick(screen_pos: Vector2) -> int:
	var from := cam.cam.project_ray_origin(screen_pos)
	var to := from + cam.cam.project_ray_normal(screen_pos) * 1000.0
	var q := PhysicsRayQueryParameters3D.create(from, to)
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return -1
	var col: Object = hit["collider"]
	if col != null and col.has_meta("cell"):
		return int(col.get_meta("cell"))
	return -1


# ------------------------------------------------------------
# 毎フレーム
# ------------------------------------------------------------
func _process(delta: float) -> void:
	if not paused and sim.triggered_cell >= 0:
		sim.advance(delta * user_speed, 60)
		_record()
	_handle_events()
	_update_visuals(delta)
	_update_hud(delta)
	if screenshot_path != "":
		frame_count += 1
		if frame_count == shot_frames:
			get_viewport().get_texture().get_image().save_png(screenshot_path)
			get_tree().quit()


func _open_settings() -> void:
	var was_paused := paused
	paused = true
	var dialog := SettingsDialog.new()
	add_child(dialog)
	dialog.settings_applied.connect(func() -> void: get_tree().reload_current_scene())
	dialog.canceled.connect(func() -> void:
		paused = was_paused
		dialog.queue_free())
	dialog.show_settings(true, true)


func _record() -> void:
	var arr := PackedFloat32Array()
	arr.resize(ncell)
	for c in ncell:
		arr[c] = sim.cell_tmax[c] - 273.15
	graph.add_sample(sim.t, arr)


func _fmt_time(t: float) -> String:
	return "%d:%04.1f" % [int(t / 60.0), fmod(t, 60.0)]


func _handle_events() -> void:
	while _events_seen < sim.events.size():
		var ev: Array = sim.events[_events_seen]
		_events_seen += 1
		var key: String = ev[1]
		var c: int = ev[2]
		if EVENT_TEXT.has(key):
			var txt: String = EVENT_TEXT[key]
			_log.append("%s　%s" % [_fmt_time(ev[0]), txt % (c + 1) if c >= 0 else txt])
		match key:
			"runaway":
				graph.runaway_t[c] = ev[0]
				cam.shake(0.5)
				_flash = 1.0
			"cell_rupture":
				_spawn_rupture(c)
				cam.shake(0.7)
				_flash = 1.0
			"pack_vent":
				_launch_vent_disc()
				jet.trigger_burst()
				cam.shake(0.8)
				_flash = 1.0


func _spawn_rupture(c: int) -> void:
	# 破裂した段の、向かいの列（隣接セルが多い内側）に面した側面
	var p := _cell_pos(c)
	var dir := Vector3(0, 0, -signf(p.z))
	var y := CELL_BOTTOM + (sim.cell_rupture_z[c] + 0.5) * H_U / PackSim.NZ
	var pos := Vector3(p.x, y, p.z) + dir * (R_U + 0.05)
	var slit := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.5, H_U / PackSim.NZ * 1.2, 0.12)
	slit.mesh = bm
	slit.material_override = _mat(Color(0.05, 0.04, 0.035), 0.3, 0.9)
	slit.position = pos - dir * 0.03
	add_child(slit)
	fx.add_rupture(c, pos, dir)


func _launch_vent_disc() -> void:
	vent_disc.visible = false
	vent_hole.visible = true
	var disc := RigidBody3D.new()
	disc.mass = 0.02
	var cs := CollisionShape3D.new()
	var shape := CylinderShape3D.new()
	shape.radius = 2.5
	shape.height = 0.3
	cs.shape = shape
	disc.add_child(cs)
	var mi := MeshInstance3D.new()
	mi.mesh = vent_disc.mesh
	mi.material_override = vent_disc.material_override
	disc.add_child(mi)
	disc.transform = vent_disc.transform
	disc.position.x += 0.5
	disc.linear_velocity = Vector3(320, 220, randf_range(-80, 80))
	disc.angular_velocity = Vector3(randf_range(-25, 25), randf_range(-25, 25), randf_range(-25, 25))
	add_child(disc)


func _update_texture() -> void:
	for c in ncell:
		for z in PackSim.NZ:
			var k := sim.idx(c, z, 1)
			temp_img.set_pixel(c, z, Color((sim.temp[k] - 273.15) / T_RANGE, (sim.hist[k] - 273.15) / T_RANGE, 0.0))
	temp_tex.update(temp_img)


func _update_visuals(delta: float) -> void:
	_update_texture()
	var glow_sum := 0.0
	for c in ncell:
		var tc := sim.cell_tmax[c] - 273.15
		# ラベル
		var col := Color.WHITE
		if sim.cell_runaway_t[c] >= 0.0:
			col = Color(1.0, 0.45, 0.25)
		elif tc > 100.0:
			col = Color(1.0, 0.85, 0.4)
		labels[c].modulate = col
		labels[c].text = "#%d\n%d°C" % [c + 1, int(tc)]
		# セル底部の噴出
		# 弁（底面）と破裂口（側面）に面積比で分ける
		var share := sim.cell_side_share[c]
		var nd := sim.cell_ndot_smooth[c]
		var ej := sim.cell_ejecta_rate[c]
		var glow := clampf((sim.cell_tavg[c] - 773.0) / 500.0, 0.0, 1.0)
		glow_sum += glow
		var hot := 1.0 if sim.cell_tjet[c] > 600.0 else 0.35
		var v_vis := 8.0 + 30.0 * clampf(nd / 0.3, 0.0, 1.0)
		fx.set_cell(c, clampf(sqrt(nd * (1.0 - share) / 0.15), 0.0, 1.0) * hot,
			clampf(sqrt(ej * (1.0 - share) / 0.004), 0.0, 1.0), glow, v_vis)
		fx.set_side(c, clampf(sqrt(nd * share / 0.15), 0.0, 1.0) * hot,
			clampf(sqrt(ej * share / 0.004), 0.0, 1.0), v_vis)
		# 上面図
		pmap.temps_c[c] = tc
		pmap.runaway[c] = 1 if sim.cell_runaway_t[c] >= 0.0 else 0
		pmap.burnt[c] = 1 if sim.cell_soc[c] < 0.05 else 0
		pmap.venting[c] = sim.cell_vent[c]
		vent_covers[c].visible = sim.cell_vent[c] == 0
	pmap.queue_redraw()
	if show_sections:
		section.queue_redraw()

	# パック内の煙（ベントガスの割合）と赤熱の照り返し
	var smoke_frac := clampf(sim.n_smoke / maxf(sim.n_pack, 1e-6), 0.0, 1.0)
	fog_mat.density = lerpf(fog_mat.density, smoke_frac * 0.35, 1.0 - exp(-3.0 * delta))
	var hot := clampf((sim.t_pack - 400.0) / 500.0, 0.0, 1.0)
	fog_mat.emission = Color(1.0, 0.35, 0.08) * (hot * 0.6 + glow_sum * 0.05)

	# 圧力解放弁が膨らむ
	if not sim.pack_vent:
		var pr := clampf((sim.p_pack - PackSim.C.P_ATM) / (PackSim.P_PACK_BURST - PackSim.C.P_ATM), 0.0, 1.0)
		vent_disc.scale = Vector3(1.0 + pr * 0.6, 1, 1)

	# 外への噴出：高温のベントガスは外気と混ざって着火
	var flow := sim.pack_ndot_smooth
	var flame := 0.0
	var smoke := 0.0
	if sim.pack_vent:
		if sim.t_pack > 450.0 and sim.runaway_count > 0:
			flame = clampf(sqrt(flow / 0.4), 0.0, 1.0)
			smoke = clampf(sqrt(flow / 0.05), 0.0, 1.0) * 0.4
		else:
			smoke = clampf(sqrt(flow / 0.02), 0.0, 1.0)
	var v_vis := 15.0 + 60.0 * clampf(sim.pack_v_smooth / 80.0, 0.0, 1.0)
	jet.set_state(smoke, flame, flame * 0.6, v_vis, delta)


func _update_hud(delta: float) -> void:
	_flash = maxf(_flash - delta * 0.8, 0.0)
	var n := sim.runaway_count
	var phase_text := ""
	match sim.phase:
		"standby":
			phase_text = "待機中 ― セルをクリックして釘刺し（N キーで #%d）" % (layout.default_nail + 1)
		"trigger":
			phase_text = "#%d 釘刺し ― 内部短絡で発熱" % (sim.triggered_cell + 1)
		"propagating":
			phase_text = "熱連鎖（類焼）進行中 ― %d / %d セル熱暴走" % [n, ncell]
		"stopped":
			phase_text = "類焼停止 ― %d / %d セルで止まった" % [n, ncell]
		"all":
			phase_text = "全 %d セル熱暴走" % ncell
		"burnt":
			phase_text = "全セル焼損 ― 冷却中"
	phase_label.text = phase_text
	var base := Color(1.0, 0.5, 0.3) if n > 0 and sim.phase != "stopped" else Color.WHITE
	phase_label.add_theme_color_override("font_color", base.lerp(Color(1, 1, 0.4), _flash))

	var volt := 0.0
	for c in ncell:
		if sim.cell_runaway_t[c] < 0.0:
			volt += 3.0 + 1.2 * sim.cell_soc[c]
	var lines := PackedStringArray()
	lines.append("経過時間　%s　　再生 ×%s%s" % [_fmt_time(sim.t), str(user_speed), "（一時停止）" if paused else ""])
	var ruptured := 0
	for c in ncell:
		ruptured += sim.cell_rupture[c]
	lines.append("熱暴走　　%d / %d セル　　缶破裂 %d セル　　最高温度 %4.0f °C" % [n, ncell, ruptured, sim.t_max - 273.15])
	lines.append("パック内　%5.1f kPa(ゲージ)　ガス %4.0f °C　%s" % [
		(sim.p_pack - PackSim.C.P_ATM) / 1000.0, sim.t_pack - 273.15, "弁：開" if sim.pack_vent else "弁：閉（%.0f kPa で開放）" % ((PackSim.P_PACK_BURST - PackSim.C.P_ATM) / 1000.0)])
	lines.append("外への噴出 %5.3f mol/s　　放出質量 %4.0f g（噴出物 %3.0f g）" % [
		sim.pack_ndot_smooth, sim.mass_out * 1000.0 + sim.ejecta_mass * 1000.0, sim.ejecta_mass * 1000.0])
	lines.append("パック電圧 %5.1f V（%s）" % [volt, layout.label()])
	lines.append(sim.parameters.summary() + "　[F2 設定]")
	info_label.text = "\n".join(lines)

	var start := maxi(_log.size() - 10, 0)
	log_label.text = "イベント\n" + "\n".join(_log.slice(start))
