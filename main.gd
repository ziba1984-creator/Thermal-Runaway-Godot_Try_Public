extends Node3D
## 4680セル熱暴走ビジュアライザ
## 物理モデル(sim.gd)の結果で、断面温度マップ・缶の赤熱/焼け色・ベント噴流を駆動する。
## 座標は 1 unit = 1 cm。セルは横置きで、左が正極端子、右が負極側の防爆弁。

const Sim := preload("res://sim.gd")
const JetFX := preload("res://jet_fx.gd")
const Graph := preload("res://graph.gd")
const OrbitCam := preload("res://orbit_camera.gd")
const SettingsDialog := preload("res://settings_dialog.gd")
const CellMesh := preload("res://cell_mesh.gd")

const R_U := 2.3     # セル半径 [unit]
const H_U := 8.0     # セル長さ [unit]
const VENT_HOLE_R := 1.1   # 防爆弁の穴の半径 [unit]（飛ぶ弁板と同じ大きさ）
const FLOOR_Y := -4.0
const T_RANGE := 1200.0

const PHASE_TEXT := {
	"heating": "外部加熱中（バンドヒーター 100 W）",
	"self_heating": "自己発熱開始 ― SEI被膜の分解",
	"venting": "防爆弁 開放 ― 電解液蒸気・分解ガスの放出",
	"runaway": "熱暴走 ― 負極側の防爆弁から火炎噴出",
	"cooling": "反応終息 ― 冷却中",
}

var sim: Sim
var temp_img: Image
var temp_tex: ImageTexture
var can_mat: ShaderMaterial
var cut_mat: ShaderMaterial
var heater_mat: ShaderMaterial
var cut_node: MeshInstance3D
var vent_dome: MeshInstance3D
var cell_light: OmniLight3D
var jet: JetFX
var side_jet: JetFX       # 缶の側面破裂口からの噴流（破裂時に生成）
var cam: OrbitCam
var graph: Graph
var font: SystemFont
var info_label: Label
var phase_label: Label
var help_label: Label

var paused := false
var user_speed := 1.0
var cutaway := true
var _events_seen := 0
var _heater_glow := 0.0
var _phase_flash := 0.0

# コマンドライン（検証用）: -- --warp=秒 --screenshot=path.png --frames=N
var screenshot_path := ""
var shot_frames := 240
var frame_count := 0


func _ready() -> void:
	sim = Sim.new(SimulationSettings.single)
	font = SystemFont.new()
	font.font_names = PackedStringArray(["Yu Gothic UI", "Meiryo", "MS Gothic", "sans-serif"])

	_build_environment()
	_build_lab()
	_build_cell()
	jet = JetFX.new()
	jet.position = Vector3(H_U * 0.5 + 0.35, 0, 0)
	add_child(jet)
	cam = OrbitCam.new()
	add_child(cam)
	_build_hud()

	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--warp="):
			var warp := arg.get_slice("=", 1).to_float()
			while sim.t < warp - 1e-6:
				sim.advance(minf(0.5, warp - sim.t), 100000)
				_record()
		elif arg.begins_with("--screenshot="):
			screenshot_path = arg.get_slice("=", 1)
		elif arg.begins_with("--frames="):
			shot_frames = arg.get_slice("=", 1).to_int()


# ------------------------------------------------------------
# シーン構築
# ------------------------------------------------------------
func _mat(color: Color, metallic := 0.0, roughness := 0.7) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.metallic = metallic
	m.roughness = roughness
	return m


func _build_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.015, 0.017, 0.022)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.35, 0.38, 0.45)
	env.ambient_light_energy = 0.35
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.0
	env.glow_enabled = true
	env.glow_intensity = 0.9
	env.glow_bloom = 0.08
	env.glow_hdr_threshold = 1.0
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	env.set_glow_level(3, 1.0)
	env.set_glow_level(5, 0.8)
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-55, 35, 0)
	key.light_energy = 0.5
	key.shadow_enabled = true
	add_child(key)

	var spot := SpotLight3D.new()
	add_child(spot)
	spot.look_at_from_position(Vector3(-6, 30, 22), Vector3(4, 0, 0))
	spot.light_energy = 6.0
	spot.spot_range = 80.0
	spot.spot_angle = 28.0
	spot.shadow_enabled = true


func _build_lab() -> void:
	# 床（鋼板の試験台）
	var floor_body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400, 2, 400)
	cs.shape = box
	cs.position.y = FLOOR_Y - 1.0
	floor_body.add_child(cs)
	var fm := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(400, 400)
	fm.mesh = plane
	fm.position.y = FLOOR_Y
	fm.material_override = _mat(Color(0.16, 0.16, 0.17), 0.6, 0.55)
	floor_body.add_child(fm)
	add_child(floor_body)

	var pcol := GPUParticlesCollisionBox3D.new()
	pcol.size = Vector3(400, 4, 400)
	pcol.position.y = FLOOR_Y - 2.0
	add_child(pcol)

	# 背面の耐火ボード
	var wall := MeshInstance3D.new()
	var wm := PlaneMesh.new()
	wm.size = Vector2(400, 200)
	wall.mesh = wm
	wall.rotation_degrees = Vector3(90, 0, 0)
	wall.position = Vector3(0, FLOOR_Y + 100, -45)
	wall.material_override = _mat(Color(0.2, 0.2, 0.21), 0.0, 0.95)
	add_child(wall)

	# セルを載せるVブロック
	var block_mat := _mat(Color(0.75, 0.73, 0.68), 0.0, 0.9)
	for x in [-3.0, 3.0]:
		var b := MeshInstance3D.new()
		var bm := BoxMesh.new()
		var hgt := -R_U - FLOOR_Y + 0.4
		bm.size = Vector3(1.0, hgt, 5.0)
		b.mesh = bm
		b.position = Vector3(x, FLOOR_Y + hgt * 0.5 - 0.4, 0)
		b.material_override = block_mat
		add_child(b)

	# 床のスケール（噴流の長さの目安）
	var ruler_mat := _mat(Color(0.85, 0.85, 0.8), 0.0, 0.6)
	var rz := 9.0
	var bar := MeshInstance3D.new()
	var barm := BoxMesh.new()
	barm.size = Vector3(100, 0.05, 0.25)
	bar.mesh = barm
	bar.position = Vector3(H_U * 0.5 + 50, FLOOR_Y + 0.03, rz)
	bar.material_override = ruler_mat
	add_child(bar)
	for k in 11:
		var tick := MeshInstance3D.new()
		var tm := BoxMesh.new()
		tm.size = Vector3(0.25, 0.06, 1.2 if k % 5 == 0 else 0.7)
		tick.mesh = tm
		tick.position = Vector3(H_U * 0.5 + k * 10.0, FLOOR_Y + 0.03, rz + 0.5)
		tick.material_override = ruler_mat
		add_child(tick)
		if k > 0 and k % 2 == 0:
			var l := Label3D.new()
			l.text = "%d cm" % (k * 10)
			l.font = font
			l.font_size = 64
			l.pixel_size = 0.02
			l.modulate = Color(0.85, 0.85, 0.8)
			l.rotation_degrees = Vector3(-90, 0, 0)
			l.position = Vector3(H_U * 0.5 + k * 10.0, FLOOR_Y + 0.05, rz + 2.4)
			add_child(l)


func _build_cell() -> void:
	temp_img = Image.create_empty(Sim.NR, Sim.NZ, false, Image.FORMAT_RGF)
	temp_tex = ImageTexture.create_from_image(temp_img)
	_update_texture()

	var cell := Node3D.new()
	cell.rotation_degrees = Vector3(0, 0, -90)   # ローカル+Y（負極側）を右(+X)へ
	add_child(cell)

	# 缶
	can_mat = ShaderMaterial.new()
	can_mat.shader = load("res://shaders/can.gdshader")
	can_mat.set_shader_parameter("temp_tex", temp_tex)
	can_mat.set_shader_parameter("height", H_U)
	can_mat.set_shader_parameter("t_range", T_RANGE)
	var can := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = R_U
	cyl.bottom_radius = R_U
	cyl.height = H_U
	cyl.radial_segments = 96
	cyl.rings = 24
	cyl.cap_top = false   # 防爆弁側の端面は穴あきで別に作る
	can.mesh = cyl
	can.material_override = can_mat
	cell.add_child(can)
	# 防爆弁側の端面と弁の穴（開弁前は弁のドームで塞がっている）
	var vent_end := MeshInstance3D.new()
	vent_end.mesh = CellMesh.vent_end(R_U, VENT_HOLE_R, 0.6, H_U * 0.5, 1.0, 96)
	vent_end.material_override = can_mat
	cell.add_child(vent_end)

	# 断面（r-z 平面）
	cut_mat = ShaderMaterial.new()
	cut_mat.shader = load("res://shaders/cut.gdshader")
	cut_mat.set_shader_parameter("temp_tex", temp_tex)
	cut_mat.set_shader_parameter("radius", R_U)
	cut_mat.set_shader_parameter("height", H_U)
	cut_mat.set_shader_parameter("core_ratio", Sim.R_CORE / Sim.RADIUS)
	cut_mat.set_shader_parameter("t_range", T_RANGE)
	cut_node = MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(R_U * 2.0, H_U)
	cut_node.mesh = quad
	cut_node.material_override = cut_mat
	cell.add_child(cut_node)

	# バンドヒーター（胴の中央60%）
	heater_mat = ShaderMaterial.new()
	heater_mat.shader = load("res://shaders/heater.gdshader")
	var heater := MeshInstance3D.new()
	var hm := CylinderMesh.new()
	hm.top_radius = R_U + 0.12
	hm.bottom_radius = R_U + 0.12
	hm.height = H_U * Sim.HEATER_BAND
	hm.radial_segments = 96
	hm.cap_top = false
	hm.cap_bottom = false
	heater.mesh = hm
	heater.material_override = heater_mat
	cell.add_child(heater)

	# 正極端子
	var term := MeshInstance3D.new()
	var tmesh := CylinderMesh.new()
	tmesh.top_radius = 0.9
	tmesh.bottom_radius = 0.9
	tmesh.height = 0.3
	term.mesh = tmesh
	term.position.y = -H_U * 0.5 - 0.15
	term.material_override = _mat(Color(0.8, 0.8, 0.82), 0.9, 0.25)
	cell.add_child(term)

	# 防爆弁（内圧で膨らむドーム）
	vent_dome = MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 1.3
	sm.height = 2.6
	sm.is_hemisphere = true
	vent_dome.mesh = sm
	vent_dome.position.y = H_U * 0.5
	vent_dome.scale = Vector3(1, 0.05, 1)
	vent_dome.material_override = _mat(Color(0.7, 0.7, 0.72), 0.9, 0.3)
	cell.add_child(vent_dome)

	# 赤熱したセル自体が周囲を照らす光
	cell_light = OmniLight3D.new()
	cell_light.position = Vector3(0, 3, 3)
	cell_light.light_color = Color(1.0, 0.4, 0.1)
	cell_light.omni_range = 40.0
	cell_light.light_energy = 0.0
	add_child(cell_light)

	# ラベル
	_label3d("正極 (+)", Vector3(-H_U * 0.5 - 1.0, R_U + 2.0, 0))
	_label3d("負極側 防爆弁", Vector3(H_U * 0.5 + 1.0, R_U + 2.0, 0))


func _label3d(text: String, pos: Vector3) -> void:
	var l := Label3D.new()
	l.text = text
	l.font = font
	l.font_size = 48
	l.pixel_size = 0.018
	l.outline_size = 10
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.position = pos
	add_child(l)


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)

	phase_label = _make_label(30)
	phase_label.anchor_right = 1.0
	phase_label.offset_top = 14.0
	phase_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	layer.add_child(phase_label)

	info_label = _make_label(17)
	info_label.position = Vector2(18, 64)
	layer.add_child(info_label)

	graph = Graph.new()
	graph.font = font
	graph.p_burst = Sim.P_ATM / 1e6 + sim.parameters.opening_mpa
	graph.anchor_top = 1.0
	graph.anchor_bottom = 1.0
	graph.offset_left = 14.0
	graph.offset_right = 734.0
	graph.offset_top = -270.0
	graph.offset_bottom = -14.0
	layer.add_child(graph)

	# 断面温度のカラーバー
	var legend := Control.new()
	legend.anchor_left = 1.0
	legend.anchor_right = 1.0
	legend.offset_left = -330.0
	legend.offset_right = -20.0
	legend.offset_top = 70.0
	legend.offset_bottom = 130.0
	layer.add_child(legend)
	var title := _make_label(15)
	title.text = "断面温度 [°C]（白線＝100°Cごとの等温線）"
	legend.add_child(title)
	var bar := TextureRect.new()
	bar.texture = _inferno_texture()
	bar.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bar.stretch_mode = TextureRect.STRETCH_SCALE
	bar.position = Vector2(0, 24)
	bar.size = Vector2(300, 14)
	legend.add_child(bar)
	for k in 4:
		var l := _make_label(13)
		l.text = "%d" % (k * 400)
		l.position = Vector2(k * 100.0 - 6.0, 40)
		legend.add_child(l)

	help_label = _make_label(14)
	help_label.anchor_left = 1.0
	help_label.anchor_right = 1.0
	help_label.anchor_top = 1.0
	help_label.anchor_bottom = 1.0
	help_label.offset_left = -420.0
	help_label.offset_right = -18.0
	help_label.offset_top = -120.0
	help_label.offset_bottom = -14.0
	help_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	help_label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	help_label.text = "Space 一時停止　↑↓ 再生速度　C 断面表示\nF2 セル設定　R 最初から　Esc メニュー\n左ドラッグ 回転　右ドラッグ 移動　ホイール ズーム"
	layer.add_child(help_label)


func _make_label(size: int) -> Label:
	var l := Label.new()
	l.add_theme_font_override("font", font)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", Color.WHITE)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	l.add_theme_constant_override("outline_size", 5)
	return l


func _inferno(t: float) -> Color:
	var c0 := Vector3(0.0002189403691192265, 0.001651004631001012, -0.01948089843709184)
	var c1 := Vector3(0.1065134194856116, 0.5639564367884091, 3.932712388889277)
	var c2 := Vector3(11.60249308247187, -3.972853965665698, -15.9423941062914)
	var c3 := Vector3(-41.70399613139459, 17.43639888205313, 44.35414519872813)
	var c4 := Vector3(77.162935699427, -33.40235894210092, -81.80730925738993)
	var c5 := Vector3(-71.31942824499214, 32.62606426397723, 73.20951985803202)
	var c6 := Vector3(25.13112622477341, -12.24266895238567, -23.07032500287172)
	var v := c0 + t * (c1 + t * (c2 + t * (c3 + t * (c4 + t * (c5 + t * c6)))))
	return Color(clampf(v.x, 0, 1), clampf(v.y, 0, 1), clampf(v.z, 0, 1))


func _inferno_texture() -> ImageTexture:
	var img := Image.create_empty(256, 1, false, Image.FORMAT_RGB8)
	for x in 256:
		img.set_pixel(x, 0, _inferno(float(x) / 255.0 * 0.95 + 0.05))
	return ImageTexture.create_from_image(img)


# ------------------------------------------------------------
# 入力
# ------------------------------------------------------------
func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	match key.physical_keycode:
		KEY_F2:
			_open_settings()
		KEY_SPACE:
			paused = not paused
		KEY_UP:
			user_speed = minf(user_speed * 2.0, 128.0)
		KEY_DOWN:
			user_speed = maxf(user_speed * 0.5, 0.0625)
		KEY_C:
			cutaway = not cutaway
			can_mat.set_shader_parameter("cutaway", cutaway)
			heater_mat.set_shader_parameter("cutaway", cutaway)
			cut_node.visible = cutaway
		KEY_R:
			get_tree().reload_current_scene()
		KEY_ESCAPE:
			get_tree().change_scene_to_file("res://menu.tscn")


# ------------------------------------------------------------
# 毎フレーム
# ------------------------------------------------------------
func _process(delta: float) -> void:
	if not paused:
		sim.advance(delta * user_speed, 40)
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
	dialog.show_settings(false, true)


func _record() -> void:
	graph.add_sample(sim.t, sim.t_max - 273.15, sim.t_surf - 273.15, sim.pressure_smooth / 1e6)


func _handle_events() -> void:
	while _events_seen < sim.events.size():
		var ev: Array = sim.events[_events_seen]
		_events_seen += 1
		graph.events.append(ev)
		match ev[1]:
			"vent":
				vent_dome.visible = false
				_spawn_vent_disc()
				jet.trigger_burst()
				cam.shake(0.6)
				_phase_flash = 1.0
			"runaway":
				cam.shake(1.0)
				_phase_flash = 1.0
			"onset":
				_phase_flash = 1.0
			"rupture":
				_spawn_rupture()
				cam.shake(1.2)
				_phase_flash = 1.0


func _spawn_rupture() -> void:
	# 破裂した段（j=0 が正極側 = 左）の上側面に裂け目と噴流を置く
	var x := -H_U * 0.5 + (sim.rupture_j + 0.5) * H_U / Sim.NZ
	var slit := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(H_U / Sim.NZ * 1.6, 0.12, 0.5)
	slit.mesh = bm
	slit.material_override = _mat(Color(0.05, 0.04, 0.035), 0.3, 0.9)
	slit.position = Vector3(x, R_U - 0.02, 0)
	add_child(slit)
	side_jet = JetFX.new()
	side_jet.position = Vector3(x, R_U + 0.1, 0)
	side_jet.rotation_degrees = Vector3(0, 0, 90)   # ローカル+X（噴出方向）を上(+Y)へ
	add_child(side_jet)
	side_jet.trigger_burst()


func _spawn_vent_disc() -> void:
	# 破れた弁の破片を剛体として飛ばす
	var disc := RigidBody3D.new()
	disc.mass = 0.002
	var cs := CollisionShape3D.new()
	var shape := CylinderShape3D.new()
	shape.radius = VENT_HOLE_R
	shape.height = 0.12
	cs.shape = shape
	disc.add_child(cs)
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = VENT_HOLE_R
	cm.bottom_radius = VENT_HOLE_R
	cm.height = 0.12
	mi.mesh = cm
	mi.material_override = _mat(Color(0.7, 0.7, 0.72), 0.9, 0.3)
	disc.add_child(mi)
	disc.position = Vector3(H_U * 0.5 + 0.3, 0, 0)
	disc.rotation_degrees = Vector3(0, 0, -90)
	disc.linear_velocity = Vector3(260, 160, randf_range(-60, 60))
	disc.angular_velocity = Vector3(randf_range(-30, 30), randf_range(-30, 30), randf_range(-30, 30))
	add_child(disc)


func _update_texture() -> void:
	for j in Sim.NZ:
		for i in Sim.NR:
			var idx := j * Sim.NR + i
			temp_img.set_pixel(i, j, Color(
				(sim.temp[idx] - 273.15) / T_RANGE,
				(sim.temp_hist_max[idx] - 273.15) / T_RANGE, 0.0))
	temp_tex.update(temp_img)


func _update_visuals(delta: float) -> void:
	_update_texture()

	# 弁のドーム：内圧で膨らむ
	if not sim.vent_open:
		var pr := clampf((sim.pressure - Sim.P_ATM) / (sim.parameters.opening_mpa * 1e6), 0.0, 1.0)
		vent_dome.scale = Vector3(1, 0.05 + 0.3 * pr * pr, 1)

	# ヒーター
	var hg := clampf((sim.t_surf - 323.0) / 200.0, 0.15, 1.0) if sim.heater_on else 0.0
	_heater_glow = lerpf(_heater_glow, hg, 1.0 - exp(-2.0 * delta))
	heater_mat.set_shader_parameter("glow", _heater_glow)

	# 赤熱の照り返し
	var glow := clampf((sim.t_surf - 773.0) / 500.0, 0.0, 1.0)
	cell_light.light_energy = glow * 4.0

	# 噴流：流量・噴出速度・ガス温度から。弁と破裂口に面積比で分ける。
	var share := sim.rupture_share()
	var v_vis := 10.0 + 70.0 * clampf(sim.v_exit_smooth / 550.0, 0.0, 1.0)
	_set_jet(jet, sim.n_dot_smooth * (1.0 - share) if sim.vent_open else 0.0, v_vis, delta)
	if side_jet != null:
		_set_jet(side_jet, sim.n_dot_smooth * share, v_vis, delta)


func _set_jet(fx: JetFX, flow: float, v_vis: float, delta: float) -> void:
	var ignited := sim.has_event("runaway") and (sim.t_gas > 723.0 or sim.t_max > 900.0)
	var smoke := 0.0
	var flame := 0.0
	var sparks := 0.0
	if ignited:
		flame = clampf(sqrt(flow / 0.35), 0.0, 1.0)
		sparks = clampf(sqrt(flow / 0.5), 0.0, 1.0) * (1.0 if sim.soc_avg > 0.05 else 0.3)
		smoke = clampf(sqrt(flow / 0.01), 0.0, 1.0) * 0.3
	else:
		smoke = clampf(sqrt(flow / 0.004), 0.0, 1.0)
	fx.set_state(smoke, flame, sparks, v_vis, delta)


func _fmt_time(t: float) -> String:
	return "%d:%04.1f" % [int(t / 60.0), fmod(t, 60.0)]


func _update_hud(delta: float) -> void:
	_phase_flash = maxf(_phase_flash - delta * 0.8, 0.0)
	phase_label.text = PHASE_TEXT.get(sim.phase, "")
	if sim.ruptured and sim.phase == "runaway":
		phase_label.text = "熱暴走 ― 缶の側面が破裂し、弁と破裂口から火炎噴出"
	var base := Color(1.0, 0.5, 0.3) if sim.phase == "runaway" else Color.WHITE
	phase_label.add_theme_color_override("font_color", base.lerp(Color(1, 1, 0.4), _phase_flash))

	var lines := PackedStringArray()
	lines.append("経過時間　%s　　再生 ×%s%s" % [_fmt_time(sim.t), str(user_speed), "（一時停止）" if paused else ""])
	lines.append("最高温度　%5.0f °C　　平均 %4.0f °C　　表面 %4.0f °C" % [sim.t_max - 273.15, sim.t_avg - 273.15, sim.t_surf - 273.15])
	lines.append("内圧　　　%5.2f MPa(abs)（開弁 %.3f MPaG）%s" % [sim.pressure_smooth / 1e6, sim.parameters.opening_mpa, "　弁：開" if sim.vent_open else ""])
	lines.append("発熱　　　%7.1f W　　ヒーター %s" % [sim.q_react, "ON" if sim.heater_on else "OFF"])
	lines.append("噴出　　　%6.3f mol/s（%5.1f g/s）　速度 %3.0f m/s%s" % [
		sim.n_dot_smooth, sim.n_dot_smooth * Sim.M_GAS * 1000.0, sim.v_exit_smooth, "（チョーク）" if sim.choked and sim.n_dot_smooth > 0.01 else ""])
	lines.append("放出質量　%5.1f g　　残存SOC %3.0f %%" % [sim.mass_vented * 1000.0, sim.soc_avg * 100.0])
	if not sim.parameters.burst_enabled:
		lines.append("缶　　　　破裂を計算しない")
	elif sim.ruptured:
		lines.append("缶　　　　破裂（側面 %d 段目）　破裂口 %4.0f mm²" % [sim.rupture_j + 1, sim.rupture_area])
	else:
		lines.append("缶　　　　破裂差圧 %5.2f MPaG（缶壁 %4.0f °C）" % [sim.burst_now / 1e6, sim.t_wall_max - 273.15])
	lines.append(sim.parameters.summary() + "　[F2 設定]")
	info_label.text = "\n".join(lines)
