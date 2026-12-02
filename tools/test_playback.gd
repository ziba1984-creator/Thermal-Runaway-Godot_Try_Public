extends SceneTree
## godot --headless --path . -s res://tools/test_playback.gd
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)


func press(scene: Node, code: Key) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	scene._unhandled_input(event)


func _run() -> void:
	for path in ["res://main.tscn", "res://pack.tscn", "res://pack28.tscn"]:
		change_scene_to_file(path)
		await process_frame
		await process_frame
		var scene := current_scene
		scene.set_process(false)
		check(scene.user_speed == 1.0, path + ": start at 1x")
		press(scene, KEY_UP)
		check(scene.user_speed == 2.0, path + ": up doubles speed")
		var is_pack: bool = path.contains("pack")
		if is_pack:
			scene._nail(3)
			check(scene.user_speed == 2.0, "nail must not reset selected speed")
		for phase in ["heating", "venting", "runaway", "cooling", "stopped", "burnt"]:
			scene.sim.phase = phase
			scene.sim.max_rate = 10000.0 if phase == "runaway" else 0.0
			if is_pack:
				scene.sim.pack_ndot_smooth = 0.1
			else:
				scene.sim.n_dot_smooth = 0.1
			var before: float = scene.sim.t
			scene._process(0.001)
			check(scene.user_speed == 2.0, path + ": no automatic speed change in " + phase)
			check(absf(scene.sim.t - before - 0.002) < 1e-7, path + ": honor selected speed in " + phase)
		press(scene, KEY_SPACE)
		var paused_at: float = scene.sim.t
		scene._process(0.1)
		check(scene.sim.t == paused_at and scene.user_speed == 2.0, path + ": pause preserves speed")
		press(scene, KEY_SPACE)
		press(scene, KEY_DOWN)
		check(scene.user_speed == 1.0, path + ": down halves speed")
		for i in 20:
			press(scene, KEY_UP)
		check(scene.user_speed == 128.0, path + ": upper speed limit")
		for i in 20:
			press(scene, KEY_DOWN)
		check(scene.user_speed == 0.0625, path + ": lower speed limit")
		scene._update_hud(0.0)
		check(scene.info_label.text.contains("0.0625"), path + ": HUD shows exact selected slow speed")
	print("Playback tests: %d failures" % failures)
	quit(1 if failures else 0)
