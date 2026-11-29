extends Node3D
## マウスで回せるオービットカメラ（左ドラッグ：回転、右ドラッグ：平行移動、ホイール：ズーム）

var yaw := 0.38
var pitch := -0.2
var distance := 40.0
var target := Vector3(11, 0, 0)
var cam: Camera3D

var _shake := 0.0


func _ready() -> void:
	cam = Camera3D.new()
	cam.fov = 45.0
	cam.near = 0.1
	cam.far = 2000.0
	add_child(cam)
	cam.make_current()
	_apply()


func shake(amount: float) -> void:
	_shake = maxf(_shake, amount)


func _unhandled_input(event: InputEvent) -> void:
	var mm := event as InputEventMouseMotion
	if mm != null:
		if mm.button_mask & MOUSE_BUTTON_MASK_LEFT:
			yaw -= mm.relative.x * 0.005
			pitch = clampf(pitch - mm.relative.y * 0.005, -1.4, 0.35)
		elif mm.button_mask & MOUSE_BUTTON_MASK_RIGHT:
			var b := global_transform.basis
			target += (-b.x * mm.relative.x + b.y * mm.relative.y) * distance * 0.0015
	var mb := event as InputEventMouseButton
	if mb != null and mb.pressed:
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			distance = maxf(distance * 0.9, 8.0)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			distance = minf(distance * 1.1, 300.0)


func _process(delta: float) -> void:
	_shake = maxf(_shake - delta * 1.5, 0.0)
	_apply()


func _apply() -> void:
	rotation = Vector3(pitch, yaw, 0.0)
	position = target
	var s := _shake * _shake
	cam.position = Vector3(0, 0, distance) + Vector3(randf_range(-1, 1), randf_range(-1, 1), 0) * s * 1.5
