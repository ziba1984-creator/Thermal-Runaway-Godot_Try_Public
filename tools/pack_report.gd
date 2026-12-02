extends SceneTree
## パック類焼モデルの検証（ヘッドレス）
## 実行: godot --headless --path . -s res://tools/pack_report.gd

const PackSim := preload("res://pack_sim.gd")
const Layout := preload("res://pack_layout.gd")


func _init() -> void:
	# [レイアウト, セル間の熱結合（contact_options の番号）, 断熱シート, 冷却, 表示名, 釘刺しセル（省略時は既定）]
	for cfg in [
			["14s", 0, false, true, "14直列 アルミ・断熱なし・冷却あり"],
			["14s", 0, true, true, "14直列 アルミ・断熱あり・冷却あり"],
			["14s", 0, false, false, "14直列 アルミ・断熱なし・冷却なし"],
			["28s", 0, false, true, "28直列 空気層・冷却あり"],
			["28s", 1, false, true, "28直列 ポッティング・冷却あり"],
			["28s", 0, false, false, "28直列 空気層・冷却なし"],
			["28s", 0, false, true, "28直列 空気層・冷却あり・角の#1を釘刺し", 0]]:
		_run(cfg)
	quit()


func _run(cfg: Array) -> void:
	var l := Layout.make(cfg[0])
	var s := PackSim.new(null, l)
	s.g_contact = l.contact_options[cfg[1]][1]
	s.insulation = cfg[2]
	s.cooling = cfg[3]
	var label: String = cfg[4]
	s.trigger(cfg[5] if cfg.size() > 5 else l.default_nail)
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
	for c in s.ncell:
		ruptured += s.cell_rupture[c]
		cell_peak = maxf(cell_peak, s.cell_p_peak[c])
		var pk := 0.0
		for z in PackSim.NZ:
			for r in 2:
				pk = maxf(pk, s.hist[s.idx(c, z, r)])
		order.append("#%d:%s(%.0fC)" % [c + 1, "-" if s.cell_runaway_t[c] < 0 else "%.0fs" % s.cell_runaway_t[c], pk - 273.15])
	print("[%s] t=%.0f s phase=%s runaway=%d/%d 缶破裂=%d  セル最大内圧=%.1f MPa  maxT=%.0f C  パック最大圧=%.1f kPa(g)  パック内ガス最高=%.0f C  放出=%.0f g  cpu=%d ms" % [
		label, s.t, s.phase, s.runaway_count, s.ncell, ruptured, cell_peak / 1e6, s.t_max - 273.15, (peak_p - 101325.0) / 1000.0, peak_tp - 273.15, s.mass_out * 1000.0, Time.get_ticks_msec() - t0])
	print("   ", " ".join(order))
