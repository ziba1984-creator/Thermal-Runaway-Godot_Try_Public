extends Control
## 各セルの最高温度の時系列（類焼の伝わり方を見るチャート）

const T_TOP := 1200.0
var ncell := 0

var font: Font
var ts := PackedFloat32Array()
var temps: Array[PackedFloat32Array] = []
var runaway_t := PackedFloat32Array()
var highlight := -1


func setup(cell_count: int) -> void:
	ncell = cell_count
	for c in ncell:
		temps.append(PackedFloat32Array())
	runaway_t.resize(ncell)
	runaway_t.fill(-1.0)


func cell_color(c: int) -> Color:
	return Color.from_hsv(float(c) / ncell * 0.85, 0.65, 1.0)


func add_sample(t: float, cell_temps_c: PackedFloat32Array) -> void:
	var n := ts.size()
	if n > 0 and t - ts[n - 1] < maxf(t, 20.0) / 1200.0:
		for c in ncell:
			temps[c][n - 1] = maxf(temps[c][n - 1], cell_temps_c[c])
	else:
		ts.append(t)
		for c in ncell:
			temps[c].append(cell_temps_c[c])
	queue_redraw()


func _nice_step(span: float) -> float:
	for s in [5.0, 10.0, 30.0, 60.0, 120.0, 300.0, 600.0]:
		if span / s <= 8.0:
			return s
	return 1200.0


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.02, 0.03, 0.05, 0.72))
	draw_rect(Rect2(Vector2.ZERO, size), Color(1, 1, 1, 0.15), false, 1.0)
	if font == null:
		return
	var pr := Rect2(Vector2(50, 28), size - Vector2(50 + 16, 28 + 28))
	var t_end := 30.0
	if ts.size() > 0:
		t_end = maxf(ts[ts.size() - 1] * 1.05, 30.0)
	var fs := 13
	for k in 7:
		var tc := k * 200.0
		var y := pr.end.y - pr.size.y * tc / T_TOP
		draw_line(Vector2(pr.position.x, y), Vector2(pr.end.x, y), Color(1, 1, 1, 0.08))
		draw_string(font, Vector2(2, y + 5), "%d" % int(tc), HORIZONTAL_ALIGNMENT_RIGHT, 42, fs, Color(1, 0.6, 0.4))
	var step := _nice_step(t_end)
	var tt := 0.0
	while tt <= t_end:
		var x := pr.position.x + pr.size.x * tt / t_end
		draw_line(Vector2(x, pr.position.y), Vector2(x, pr.end.y), Color(1, 1, 1, 0.06))
		draw_string(font, Vector2(x - 20, pr.end.y + 18), "%d" % int(tt), HORIZONTAL_ALIGNMENT_CENTER, 40, fs, Color(1, 1, 1, 0.6))
		tt += step
	draw_string(font, Vector2(pr.end.x - 26, pr.end.y + 18), "[s]", HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(1, 1, 1, 0.6))
	draw_string(font, Vector2(pr.position.x + 4, 18), "各セルの最高温度 [°C]（色＝セル番号、白丸＝熱暴走）", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 1, 1, 0.85))

	if ts.size() < 2:
		return
	for c in ncell:
		var pts := PackedVector2Array()
		var arr := temps[c]
		for k in ts.size():
			pts.append(Vector2(pr.position.x + pr.size.x * ts[k] / t_end,
				pr.end.y - pr.size.y * clampf(arr[k] / T_TOP, 0.0, 1.0)))
		var col := cell_color(c)
		var w := 2.6 if c == highlight else 1.4
		draw_polyline(pts, col, w, true)
		if runaway_t[c] >= 0.0:
			# 熱暴走した時刻に印
			var k := ts.bsearch(runaway_t[c])
			k = clampi(k, 0, ts.size() - 1)
			draw_circle(pts[k], 3.5, Color.WHITE)
			draw_circle(pts[k], 2.2, col)
