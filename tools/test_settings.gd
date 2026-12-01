extends SceneTree
## 設定UIの回帰テスト。-- --capture=path.png で描画結果も保存できる。
const Dialog := preload("res://settings_dialog.gd")
const Params := preload("res://cell_parameters.gd")
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)


func _run() -> void:
	root.gui_embed_subwindows = true
	change_scene_to_file("res://menu.tscn")
	await process_frame
	await process_frame
	var settings := root.get_node("SimulationSettings")
	var dialog: ConfirmationDialog
	for child in current_scene.get_children():
		if child is Dialog:
			dialog = child
	check(dialog != null, "menu must offer settings")
	dialog.show_settings(false)
	# 開いてそのまま適用しても、既定値が入力欄の刻みで丸められないこと。
	dialog._apply()
	for key in Params.LIMITS:
		check(is_equal_approx(settings.single.get(key), Params.new().get(key)), "applying unchanged defaults must keep %s (got %s)" % [key, settings.single.get(key)])
	dialog.show_settings(false)
	var content := dialog.get_child(0)
	# ConfirmationDialogの内部ボタンは通常get_children()に含まれない。
	var rapid_button: Button = content.get_child(0).get_child(1)
	rapid_button.pressed.emit()
	check(dialog._rapid.button_pressed and dialog._fields.opening_mpa.value == 1.0, "rapid preset button must fill the draft")
	content.get_child(0).get_child(0).pressed.emit()
	check(not dialog._rapid.button_pressed and dialog._fields.heat_fraction.value == 0.35, "original preset must restore normal reaction settings")
	rapid_button.pressed.emit()
	await process_frame
	await process_frame
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--capture="):
			await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png(arg.trim_prefix("--capture="))
	dialog._fields.opening_mpa.get_line_edit().text = "1.234"
	dialog._apply()
	check(absf(settings.single.opening_mpa - 1.234) < 1e-6 and settings.single.rapid_enabled, "apply must include uncommitted text in SpinBox")
	check(not settings.pack.rapid_enabled and settings.pack.isc_temp_c == 170.0, "single settings must not modify pack settings")
	dialog.hide()
	dialog.show_settings(true)
	rapid_button.pressed.emit()
	dialog.get_cancel_button().pressed.emit()
	check(not settings.pack.rapid_enabled, "cancel must discard draft changes")
	# Rと同じシーン再読み込みで設定を保持し、F2のキャンセルで一時停止を復元。
	change_scene_to_file("res://main.tscn")
	await process_frame
	await process_frame
	check(current_scene.sim.parameters.rapid_enabled and absf(current_scene.sim.parameters.opening_mpa - 1.234) < 1e-6, "scene must use selected settings")
	current_scene._open_settings()
	check(current_scene.paused, "opening settings must pause simulation")
	for child in current_scene.get_children():
		if child is Dialog:
			child.get_cancel_button().pressed.emit()
	check(not current_scene.paused, "cancel must restore prior pause state")
	reload_current_scene()
	await process_frame
	await process_frame
	check(current_scene.sim.parameters.rapid_enabled, "scene reload must retain session settings")
	change_scene_to_file("res://pack.tscn")
	await process_frame
	await process_frame
	current_scene.paused = true
	current_scene._open_settings()
	for child in current_scene.get_children():
		if child is Dialog:
			child.get_cancel_button().pressed.emit()
	check(current_scene.paused, "cancel must preserve a previously paused pack")
	await process_frame
	current_scene._open_settings()
	for child in current_scene.get_children():
		if child is Dialog:
			var p := Params.new(true)
			p.use_rapid_preset()
			child._fill(p)
			child._apply()
	await process_frame
	await process_frame
	check(current_scene.sim.parameters.rapid_enabled and current_scene.sim.parameters.isc_temp_c == 170.0,
		"applying pack settings must restart with the selected parameters (rapid=%s, temperature=%s, stored=%s)" % [
			current_scene.sim.parameters.rapid_enabled, current_scene.sim.parameters.isc_temp_c, settings.pack.isc_temp_c])
	check(current_scene.sim.triggered_cell == -1 and current_scene.sim.t == 0.0, "applying settings must start a fresh pack experiment")
	settings.single = Params.new()
	settings.pack = Params.new(true)
	print("Settings UI tests: %d failures" % failures)
	quit(1 if failures else 0)
