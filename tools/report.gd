extends SceneTree
## ヘッドレスで物理モデルだけを走らせ、時系列を出力する検証用スクリプト
## 実行: godot --headless --path . -s res://tools/report.gd

const Sim := preload("res://sim.gd")


func _init() -> void:
	var sim := Sim.new()
	var next_print := 0.0
	var seen := 0
	var t0 := Time.get_ticks_msec()
	while sim.t < 1200.0:
		var fast := sim.has_event("runaway") and not sim.has_event("peak")
		sim.advance(0.5 if fast else 2.0, 100000)
		while seen < sim.events.size():
			var ev: Array = sim.events[seen]
			print("  >> EVENT %-8s t=%7.2f s  Tmax=%6.1f C  P=%.2f MPa" % [ev[1], ev[0], sim.t_max - 273.15, sim.pressure / 1e6])
			seen += 1
		if sim.t >= next_print or fast:
			print("t=%7.2f  Tmax=%6.1f Tavg=%6.1f Tsurf=%6.1f C  P=%6.3f MPa  Q=%8.1f W  ndot=%.4f mol/s  v=%5.0f m/s  soc=%.2f  solv=%.2f  phase=%s" % [
				sim.t, sim.t_max - 273.15, sim.t_avg - 273.15, sim.t_surf - 273.15, sim.pressure_smooth / 1e6,
				sim.q_react, sim.n_dot_smooth, sim.v_exit_smooth, sim.soc_avg, sim.solvent / sim.SOLVENT0, sim.phase])
			next_print = sim.t + 30.0
	print("peak T = %.1f C, peak P = %.2f MPa, gas = %.2f mol, vented = %.1f g, cpu = %d ms" % [
		sim.peak_t - 273.15, sim.peak_p / 1e6, sim.gas_total, sim.mass_vented * 1000.0, Time.get_ticks_msec() - t0])
	quit()

