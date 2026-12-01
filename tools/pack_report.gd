extends SceneTree
## パック類焼モデルの検証（ヘッドレス）
## 実行: godot --headless --path . -s res://tools/pack_report.gd

const PackSim := preload("res://pack_sim.gd")


func _init() -> void:
	for cfg in [[false, true, "断熱なし・冷却あり"], [true, true, "断熱あり・冷却あり"], [false, false, "断熱なし・冷却なし"]]:
		_run(cfg[0], cfg[1], cfg[2])
	quit()


func _run(ins: bool, cool: bool, label: String) -> void:
	var s := PackSim.new()
	s.insulation = ins
	s.cooling = cool
	s.trigger(3)
	var t0 := Time.get_ticks_msec()
	var seen := 0
	var peak_p := 0.0
	var peak_tp := 0.0
	while s.t < 3600.0 and s.phase != "stopped" and s.phase != "all":
		s.advance(1.0, 1000000)
		peak_p = maxf(peak_p, s.p_pack)
		peak_tp = maxf(peak_tp, s.t_pack)
		while seen < s.events.size():
			var ev: Array = s.events[seen]
			seen += 1
			if ev[1] != "cell_vent":
				print("   %7.1f s  %-10s #%d" % [ev[0], ev[1], int(ev[2]) + 1])
	var order := PackedStringArray()
	var ruptured := 0
	var cell_peak := 0.0
	for c in PackSim.NCELL:
		ruptured += s.cell_rupture[c]
		cell_peak = maxf(cell_peak, s.cell_p_peak[c])
		var pk := 0.0
		for z in PackSim.NZ:
			for r in 2:
				pk = maxf(pk, s.hist[s.idx(c, z, r)])
		order.append("#%d:%s(%.0fC)" % [c + 1, "-" if s.cell_runaway_t[c] < 0 else "%.0fs" % s.cell_runaway_t[c], pk - 273.15])
	print("[%s] t=%.0f s phase=%s runaway=%d/14 缶破裂=%d  セル最大内圧=%.1f MPa  maxT=%.0f C  パック最大圧=%.1f kPa(g)  パック内ガス最高=%.0f C  放出=%.0f g  cpu=%d ms" % [
		label, s.t, s.phase, s.runaway_count, ruptured, cell_peak / 1e6, s.t_max - 273.15, (peak_p - 101325.0) / 1000.0, peak_tp - 273.15, s.mass_out * 1000.0, Time.get_ticks_msec() - t0])
	print("   ", " ".join(order))
