extends Control
## 温度・内圧の時系列グラフ（ARC 試験のチャート風）

const T_TOP := 1200.0
const EVENT_NAMES := {
	"onset": "自己発熱",
	"vent": "弁開放",
	"isc": "内部短絡",
	"runaway": "熱暴走",
	"rupture": "缶破裂",
}

var font: Font
var ts := PackedFloat32Array()
var tmax := PackedFloat32Array()
var tsurf := PackedFloat32Array()
var pres := PackedFloat32Array()
var events: Array = []
var p_top := 2.0
var p_burst := 1.6


func add_sample(t: float, tmax_c: float, tsurf_c: float, p_mpa: float) -> void:
	if ts.size() > 0 and t - ts[ts.size() - 1] < maxf(t, 10.0) / 1500.0:
		# 間隔が短すぎる点は最新値だけ更新（急変時の情報は残す）
		var k := ts.size() - 1
		tmax[k] = maxf(tmax[k], tmax_c)
		tsurf[k] = tsurf_c
		pres[k] = maxf(pres[k], p_mpa)
	else:
		ts.append(t)
		tmax.append(tmax_c)
		tsurf.append(tsurf_c)
		pres.append(p_mpa)
	p_top = maxf(p_top, ceilf(p_mpa * 1.1))
	queue_redraw()


func _nice_step(span: float) -> float:
	for s in [10.0, 30.0, 60.0, 120.0, 300.0, 600.0]:
		if span / s <= 8.0:
			return s
	return 1200.0


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.02, 0.03, 0.05, 0.72))
	draw_rect(Rect2(Vector2.ZERO, size), Color(1, 1, 1, 0.15), false, 1.0)
	if font == null:
		return
	var pr := Rect2(Vector2(54, 30), size - Vector2(54 + 58, 30 + 30))
	var t_end := 60.0
	if ts.size() > 0:
		t_end = maxf(ts[ts.size() - 1] * 1.05, 60.0)

	# グリッドと軸ラベル
	var fs := 13
	for k in 7:
		var tc := k * 200.0
		var y := pr.end.y - pr.size.y * tc / T_TOP
		draw_line(Vector2(pr.position.x, y), Vector2(pr.end.x, y), Color(1, 1, 1, 0.08))
		draw_string(font, Vector2(4, y + 5), "%d" % int(tc), HORIZONTAL_ALIGNMENT_RIGHT, 44, fs, Color(1, 0.6, 0.4))
	for k in 5:
		var p := p_top * k / 4.0
		var y := pr.end.y - pr.size.y * k / 4.0
		draw_string(font, Vector2(pr.end.x + 6, y + 5), "%.1f" % p, HORIZONTAL_ALIGNMENT_LEFT, 50, fs, Color(0.4, 0.85, 1.0))
	var step := _nice_step(t_end)
	var tt := 0.0
	while tt <= t_end:
		var x := pr.position.x + pr.size.x * tt / t_end
		draw_line(Vector2(x, pr.position.y), Vector2(x, pr.end.y), Color(1, 1, 1, 0.06))
		draw_string(font, Vector2(x - 20, pr.end.y + 18), "%d" % int(tt), HORIZONTAL_ALIGNMENT_CENTER, 40, fs, Color(1, 1, 1, 0.6))
		tt += step
	draw_string(font, Vector2(pr.end.x - 30, pr.end.y + 18), "[s]", HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(1, 1, 1, 0.6))

	# 弁開放圧の目安線
	var yb := pr.end.y - pr.size.y * p_burst / p_top
	draw_dashed_line(Vector2(pr.position.x, yb), Vector2(pr.end.x, yb), Color(0.4, 0.85, 1.0, 0.35), 1.0, 6.0)

	# イベント
	for ev in events:
		var et: float = ev[0]
		var key: String = ev[1]
		if not EVENT_NAMES.has(key):
			continue
		var x := pr.position.x + pr.size.x * et / t_end
		draw_dashed_line(Vector2(x, pr.position.y), Vector2(x, pr.end.y), Color(1, 1, 1, 0.35), 1.0, 4.0)
		var label: String = EVENT_NAMES[key]
		# 熱暴走の直後に起きやすい缶破裂は3段目に置いて重ならないようにする
		var yo := 0.0 if key in ["onset", "isc"] else (28.0 if key == "rupture" else 14.0)
		var lx := x + 3.0
		if x > pr.end.x - 70.0:
			lx = x - 3.0 - font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
		draw_string(font, Vector2(lx, pr.position.y + 10 + yo), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1, 1, 1, 0.75))

	# 曲線
	if ts.size() >= 2:
		var a := PackedVector2Array()
		var b := PackedVector2Array()
		var c := PackedVector2Array()
		for k in ts.size():
			var x := pr.position.x + pr.size.x * ts[k] / t_end
			a.append(Vector2(x, pr.end.y - pr.size.y * clampf(tmax[k] / T_TOP, 0, 1)))
			b.append(Vector2(x, pr.end.y - pr.size.y * clampf(tsurf[k] / T_TOP, 0, 1)))
			c.append(Vector2(x, pr.end.y - pr.size.y * clampf(pres[k] / p_top, 0, 1)))
		draw_polyline(c, Color(0.4, 0.85, 1.0), 1.6, true)
		draw_polyline(b, Color(1.0, 0.85, 0.3), 1.8, true)
		draw_polyline(a, Color(1.0, 0.35, 0.2), 2.2, true)

	# 凡例
	var lx := pr.position.x + 4
	var ly := 18.0
	for item in [["最高温度 [°C]", Color(1.0, 0.35, 0.2)], ["表面温度 [°C]", Color(1.0, 0.85, 0.3)], ["内圧 [MPa]", Color(0.4, 0.85, 1.0)]]:
		draw_line(Vector2(lx, ly - 4), Vector2(lx + 18, ly - 4), item[1], 3.0)
		draw_string(font, Vector2(lx + 22, ly), item[0], HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 1, 1, 0.85))
		lx += 130.0
