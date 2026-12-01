extends SceneTree
## 類焼パラメータの掃引（最初の類焼までの時間と、全体の結果）

const PackSim := preload("res://pack_sim.gd")
const Params := preload("res://cell_parameters.gd")


func _init() -> void:
	for gc in [1.6, 2.2, 3.0]:
		for imp in [0.3, 0.38]:
			for tisc_c in [170.0, 180.0]:
				# 開始温度は設定経由で渡す（t_isc を直接書くと parameters と食い違う）
				var p := Params.new(true)
				p.isc_temp_c = tisc_c
				var s := PackSim.new(p)
				s.g_contact = gc
				s.impinge_nb = imp
				s.trigger(3)
				while s.t < 1500.0 and s.phase != "stopped" and s.phase != "all":
					s.advance(1.0, 1000000)
				var ruptured := 0
				for c in PackSim.NCELL:
					ruptured += s.cell_rupture[c]
				var times := PackedFloat64Array()
				for c in PackSim.NCELL:
					if s.cell_runaway_t[c] >= 0.0:
						times.append(s.cell_runaway_t[c])
				times.sort()
				var hops := PackedStringArray()
				for x in times:
					hops.append("%.0f" % x)
				print("G=%.1f imp=%.2f Tisc=%.0fC -> %2d/14 缶破裂=%2d  times=[%s]" % [gc, imp, s.parameters.isc_temp_c, s.runaway_count, ruptured, ",".join(hops)])
	quit()
