extends SceneTree
## 類焼パラメータの掃引（最初の類焼までの時間と、全体の結果）

const PackSim := preload("res://pack_sim.gd")


func _init() -> void:
	for gc in [1.6, 2.2, 3.0]:
		for imp in [0.3, 0.38]:
			for tisc in [443.15, 453.15]:
				var s := PackSim.new()
				s.g_contact = gc
				s.impinge_nb = imp
				s.t_isc = tisc
				s.trigger(3)
				while s.t < 1500.0 and s.phase != "stopped" and s.phase != "all":
					s.advance(1.0, 1000000)
				var times := PackedFloat64Array()
				for c in PackSim.NCELL:
					if s.cell_runaway_t[c] >= 0.0:
						times.append(s.cell_runaway_t[c])
				times.sort()
				var hops := PackedStringArray()
				for x in times:
					hops.append("%.0f" % x)
				print("G=%.1f imp=%.2f Tisc=%.0fC -> %2d/14  times=[%s]" % [gc, imp, tisc - 273.15, s.runaway_count, ",".join(hops)])
	quit()
