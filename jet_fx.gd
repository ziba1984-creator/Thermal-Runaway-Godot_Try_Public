extends Node3D
## 防爆弁からの噴流エフェクト。物理モデルの流量・噴出速度・温度で駆動する。
##  - vapor : 第1ベントの電解液蒸気（白煙）
##  - flame : 熱暴走時の火炎噴流（加算合成・HDR）
##  - sparks: 電極材の燃える粒子（床で跳ねる）
##  - soot  : 火炎の先から立ち上る黒煙
##  - burst : 弁が破れた瞬間の一発の噴き出し
## 座標は 1 unit = 1 cm。粒子の速度は実速度(数百 m/s)を見える速さに圧縮している。

var vapor: GPUParticles3D
var flame: GPUParticles3D
var sparks: GPUParticles3D
var soot: GPUParticles3D
var burst: GPUParticles3D
var light: OmniLight3D

var _flame_level := 0.0


func _ready() -> void:
	vapor = _make_vapor()
	flame = _make_flame()
	sparks = _make_sparks()
	soot = _make_soot()
	burst = _make_burst()
	light = OmniLight3D.new()
	light.position = Vector3(14, 3, 0)
	light.light_color = Color(1.0, 0.55, 0.2)
	light.omni_range = 140.0
	light.omni_attenuation = 1.2
	light.light_energy = 0.0
	light.shadow_enabled = true
	add_child(light)


## smoke/flame/spark: 0..1 の強さ, v_vis: 見かけの噴出速度 [unit/s]
func set_state(smoke: float, flame_amt: float, spark_amt: float, v_vis: float, delta: float) -> void:
	_set_emit(vapor, smoke)
	_set_emit(flame, flame_amt)
	_set_emit(sparks, spark_amt)
	_set_emit(soot, flame_amt * 0.9)

	var pv := vapor.process_material as ParticleProcessMaterial
	pv.initial_velocity_min = v_vis * 0.35
	pv.initial_velocity_max = v_vis * 0.6
	var pf := flame.process_material as ParticleProcessMaterial
	pf.initial_velocity_min = v_vis * 0.8
	pf.initial_velocity_max = v_vis * 1.15
	pf.scale_min = 0.6 + flame_amt * 0.6
	pf.scale_max = 1.0 + flame_amt * 1.2
	var ps := sparks.process_material as ParticleProcessMaterial
	ps.initial_velocity_min = v_vis * 0.6
	ps.initial_velocity_max = v_vis * 1.5

	_flame_level = lerpf(_flame_level, flame_amt, 1.0 - exp(-8.0 * delta))
	var flicker := 0.75 + 0.5 * randf()
	light.light_energy = _flame_level * 9.0 * flicker
	light.position.x = 10.0 + 14.0 * _flame_level


func trigger_burst() -> void:
	burst.restart()
	burst.emitting = true


func _set_emit(p: GPUParticles3D, amt: float) -> void:
	var on := amt > 0.02
	if p.emitting != on:
		p.emitting = on
	p.amount_ratio = clampf(amt, 0.05, 1.0)


# ------------------------------------------------------------
# 生成ヘルパー
# ------------------------------------------------------------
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


func _curve(points: Array) -> CurveTexture:
	var c := Curve.new()
	for p in points:
		c.add_point(p)
	var tex := CurveTexture.new()
	tex.curve = c
	return tex


func _quad_material(additive: bool, billboard := true) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if additive:
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.vertex_color_use_as_albedo = true
	m.albedo_texture = _soft_texture()
	if billboard:
		m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.disable_receive_shadows = true
	return m


func _particles(amount: int, lifetime: float, quad_size: Vector2, mat: Material, pm: ParticleProcessMaterial) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = amount
	p.lifetime = lifetime
	p.emitting = false
	p.process_material = pm
	var q := QuadMesh.new()
	q.size = quad_size
	q.material = mat
	p.draw_pass_1 = q
	p.visibility_aabb = AABB(Vector3(-40, -40, -60), Vector3(200, 140, 120))
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(p)
	return p


func _make_vapor() -> GPUParticles3D:
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(1, 0, 0)
	pm.spread = 9.0
	pm.gravity = Vector3(0, 2.5, 0)
	pm.damping_min = 4.0
	pm.damping_max = 7.0
	pm.scale_min = 0.6
	pm.scale_max = 1.0
	pm.scale_curve = _curve([Vector2(0, 0.12), Vector2(0.4, 0.5), Vector2(1, 1)])
	pm.angle_min = -180.0
	pm.angle_max = 180.0
	pm.color_ramp = _ramp([0.0, 0.06, 0.5, 1.0], [
		Color(0.9, 0.9, 0.92, 0.0), Color(0.85, 0.85, 0.88, 0.22),
		Color(0.72, 0.72, 0.75, 0.1), Color(0.7, 0.7, 0.72, 0.0)])
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 2.0
	pm.turbulence_noise_scale = 5.0
	pm.turbulence_influence_min = 0.05
	pm.turbulence_influence_max = 0.15
	return _particles(400, 3.5, Vector2(3, 3), _quad_material(false), pm)


func _make_flame() -> GPUParticles3D:
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(1, 0, 0)
	pm.spread = 4.5
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.25
	pm.gravity = Vector3(0, 18, 0)   # 浮力
	pm.damping_min = 14.0
	pm.damping_max = 28.0
	pm.scale_curve = _curve([Vector2(0, 0.08), Vector2(0.3, 0.4), Vector2(1, 1)])
	pm.angle_min = -180.0
	pm.angle_max = 180.0
	pm.angular_velocity_min = -90.0
	pm.angular_velocity_max = 90.0
	# ノズル直後は暗い（未燃焼の噴流）→ 混合して着火し白黄色 → 橙 → 赤 → 煤
	pm.color_ramp = _ramp([0.0, 0.06, 0.16, 0.38, 0.62, 0.85, 1.0], [
		Color(0.25, 0.3, 0.9, 0.08), Color(1.1, 0.95, 0.7, 0.22), Color(1.6, 1.05, 0.4, 0.3),
		Color(1.4, 0.5, 0.08, 0.28), Color(0.8, 0.17, 0.03, 0.2), Color(0.15, 0.04, 0.01, 0.1),
		Color(0, 0, 0, 0)])
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 4.0
	pm.turbulence_noise_scale = 6.0
	pm.turbulence_noise_speed = Vector3(1.5, 0.5, 0)
	pm.turbulence_influence_min = 0.08
	pm.turbulence_influence_max = 0.22
	return _particles(2400, 1.2, Vector2(2.4, 2.4), _quad_material(true), pm)


func _make_sparks() -> GPUParticles3D:
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(1, 0.1, 0)
	pm.spread = 22.0
	pm.gravity = Vector3(0, -120, 0)
	pm.damping_min = 2.0
	pm.damping_max = 8.0
	pm.scale_min = 0.6
	pm.scale_max = 1.3
	pm.color_ramp = _ramp([0.0, 0.3, 0.7, 1.0], [
		Color(5.0, 4.2, 2.5, 1.0), Color(4.0, 1.8, 0.4, 1.0), Color(1.6, 0.4, 0.05, 0.8), Color(0.2, 0.05, 0.0, 0.0)])
	pm.collision_mode = ParticleProcessMaterial.COLLISION_RIGID
	pm.collision_bounce = 0.35
	pm.collision_friction = 0.4
	var p := _particles(700, 1.6, Vector2(0.08, 0.9), _quad_material(true, false), pm)
	p.transform_align = GPUParticles3D.TRANSFORM_ALIGN_Z_BILLBOARD_Y_TO_VELOCITY
	p.collision_base_size = 0.05
	return p


func _make_soot() -> GPUParticles3D:
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(14, 3, 3)
	pm.direction = Vector3(0.3, 1, 0)
	pm.spread = 20.0
	pm.initial_velocity_min = 6.0
	pm.initial_velocity_max = 14.0
	pm.gravity = Vector3(0, 6, 0)
	pm.damping_min = 1.0
	pm.damping_max = 2.0
	pm.scale_curve = _curve([Vector2(0, 0.3), Vector2(1, 1)])
	pm.scale_min = 1.0
	pm.scale_max = 2.0
	pm.angle_min = -180.0
	pm.angle_max = 180.0
	pm.color_ramp = _ramp([0.0, 0.15, 1.0], [
		Color(0.08, 0.06, 0.05, 0.0), Color(0.07, 0.06, 0.05, 0.55), Color(0.1, 0.1, 0.1, 0.0)])
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 2.0
	pm.turbulence_noise_scale = 8.0
	var p := _particles(400, 5.0, Vector2(8, 8), _quad_material(false), pm)
	p.position = Vector3(30, 6, 0)
	return p


func _make_burst() -> GPUParticles3D:
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(1, 0, 0)
	pm.spread = 55.0
	pm.initial_velocity_min = 20.0
	pm.initial_velocity_max = 45.0
	pm.gravity = Vector3(0, 3, 0)
	pm.damping_min = 15.0
	pm.damping_max = 25.0
	pm.scale_curve = _curve([Vector2(0, 0.3), Vector2(1, 1)])
	pm.scale_min = 0.8
	pm.scale_max = 1.6
	pm.angle_min = -180.0
	pm.angle_max = 180.0
	pm.color_ramp = _ramp([0.0, 0.1, 1.0], [
		Color(0.95, 0.95, 0.97, 0.0), Color(0.92, 0.92, 0.95, 0.5), Color(0.8, 0.8, 0.82, 0.0)])
	var p := _particles(120, 2.5, Vector2(4, 4), _quad_material(false), pm)
	p.one_shot = true
	p.explosiveness = 0.95
	return p
