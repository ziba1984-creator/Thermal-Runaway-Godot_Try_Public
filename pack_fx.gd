extends Node3D
## パック内の各セル底部（防爆弁）からの噴出エフェクト。
##  - gas   : 酸素の乏しいパック内で赤熱するベントガス（加算合成）
##  - ejecta: 噴出物（電極材の粒）。床で跳ねてベント流路に広がる
##  - light : 赤熱したセル／噴出の照り返し
##  - side  : 缶の側面破裂口からの噴出（破裂したセルだけ add_rupture で生成）

var _gas: Array[GPUParticles3D] = []
var _ejecta: Array[GPUParticles3D] = []
var _lights: Array[OmniLight3D] = []
var _side_gas := {}      # セル番号 → GPUParticles3D
var _side_ejecta := {}


func setup(bottoms: Array[Vector3]) -> void:
	for p in bottoms:
		var g := _make_gas()
		g.position = p
		_gas.append(g)
		var e := _make_ejecta()
		e.position = p
		_ejecta.append(e)
		var l := OmniLight3D.new()
		l.position = p + Vector3(0, 3.5, 3.0)
		l.light_color = Color(1.0, 0.42, 0.12)
		l.omni_range = 16.0
		l.light_energy = 0.0
		l.visible = false
		add_child(l)
		_lights.append(l)


func set_cell(c: int, gas_amt: float, ejecta_amt: float, glow: float, v_vis: float) -> void:
	_emit(_gas[c], gas_amt)
	_emit(_ejecta[c], ejecta_amt)
	var pg := _gas[c].process_material as ParticleProcessMaterial
	pg.initial_velocity_min = v_vis * 0.6
	pg.initial_velocity_max = v_vis
	var pe := _ejecta[c].process_material as ParticleProcessMaterial
	pe.initial_velocity_min = v_vis * 0.5
	pe.initial_velocity_max = v_vis * 1.2
	var e := glow * 2.5 + gas_amt * 2.0
	_lights[c].visible = e > 0.02
	_lights[c].light_energy = e * (0.85 + 0.3 * randf())


## 側面破裂口の噴出を pos から dir 向きに作る
func add_rupture(c: int, pos: Vector3, dir: Vector3) -> void:
	if _side_gas.has(c):
		return
	var g := _make_gas()
	g.position = pos
	(g.process_material as ParticleProcessMaterial).direction = dir
	_side_gas[c] = g
	var e := _make_ejecta()
	e.position = pos
	(e.process_material as ParticleProcessMaterial).direction = dir
	_side_ejecta[c] = e


func set_side(c: int, gas_amt: float, ejecta_amt: float, v_vis: float) -> void:
	if not _side_gas.has(c):
		return
	_emit(_side_gas[c], gas_amt)
	_emit(_side_ejecta[c], ejecta_amt)
	var pg := (_side_gas[c] as GPUParticles3D).process_material as ParticleProcessMaterial
	pg.initial_velocity_min = v_vis * 0.6
	pg.initial_velocity_max = v_vis
	var pe := (_side_ejecta[c] as GPUParticles3D).process_material as ParticleProcessMaterial
	pe.initial_velocity_min = v_vis * 0.5
	pe.initial_velocity_max = v_vis * 1.2


func _emit(p: GPUParticles3D, amt: float) -> void:
	var on := amt > 0.02
	if p.emitting != on:
		p.emitting = on
	p.amount_ratio = clampf(amt, 0.05, 1.0)


func _soft_texture() -> GradientTexture2D:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
	g.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0.45), Color(1, 1, 1, 0)])
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(0.5, 0.0)
	tex.width = 64
	tex.height = 64
	return tex


func _ramp(offsets: Array, colors: Array) -> GradientTexture1D:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array(offsets)
	g.colors = PackedColorArray(colors)
	var tex := GradientTexture1D.new()
	tex.gradient = g
	tex.use_hdr = true
	return tex


func _material(billboard: bool) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.vertex_color_use_as_albedo = true
	m.albedo_texture = _soft_texture()
	if billboard:
		m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	return m


func _particles(amount: int, lifetime: float, size: Vector2, mat: Material, pm: ParticleProcessMaterial) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = amount
	p.lifetime = lifetime
	p.emitting = false
	p.process_material = pm
	var q := QuadMesh.new()
	q.size = size
	q.material = mat
	p.draw_pass_1 = q
	p.visibility_aabb = AABB(Vector3(-30, -10, -20), Vector3(60, 30, 40))
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.collision_base_size = 0.1
	add_child(p)
	return p


func _make_gas() -> GPUParticles3D:
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0, -1, 0)
	pm.spread = 25.0
	pm.gravity = Vector3(0, 4, 0)
	pm.damping_min = 10.0
	pm.damping_max = 20.0
	var c := Curve.new()
	c.add_point(Vector2(0, 0.25))
	c.add_point(Vector2(1, 1))
	var ct := CurveTexture.new()
	ct.curve = c
	pm.scale_curve = ct
	pm.angle_min = -180.0
	pm.angle_max = 180.0
	pm.color_ramp = _ramp([0.0, 0.12, 0.45, 1.0], [
		Color(2.4, 1.3, 0.45, 0.35), Color(1.6, 0.55, 0.1, 0.3),
		Color(0.5, 0.12, 0.03, 0.15), Color(0.05, 0.03, 0.02, 0.0)])
	pm.collision_mode = ParticleProcessMaterial.COLLISION_RIGID
	pm.collision_bounce = 0.1
	pm.collision_friction = 0.0
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 2.0
	pm.turbulence_noise_scale = 3.0
	pm.turbulence_influence_min = 0.05
	pm.turbulence_influence_max = 0.15
	return _particles(260, 0.9, Vector2(1.6, 1.6), _material(true), pm)


func _make_ejecta() -> GPUParticles3D:
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0, -1, 0)
	pm.spread = 40.0
	pm.gravity = Vector3(0, -150, 0)
	pm.damping_min = 1.0
	pm.damping_max = 4.0
	pm.scale_min = 0.6
	pm.scale_max = 1.2
	pm.color_ramp = _ramp([0.0, 0.4, 0.8, 1.0], [
		Color(5.0, 4.0, 2.2, 1.0), Color(3.6, 1.5, 0.3, 1.0), Color(1.2, 0.3, 0.05, 0.8), Color(0.2, 0.05, 0.0, 0.0)])
	pm.collision_mode = ParticleProcessMaterial.COLLISION_RIGID
	pm.collision_bounce = 0.45
	pm.collision_friction = 0.2
	var p := _particles(220, 1.2, Vector2(0.05, 0.45), _material(false), pm)
	p.transform_align = GPUParticles3D.TRANSFORM_ALIGN_Z_BILLBOARD_Y_TO_VELOCITY
	return p
