extends Control
## パックの断面図（2D）。行・列に沿った縦断面と、高さごとの水平断面を複数選んで並べる。
##  - 縦断面はセル中心を通る面。各段を「外周部｜中心部｜外周部」の3つに分けて温度で塗る
##  - 水平断面は選んだ段の高さで切った上面図。外周部をリング、中心部を円で塗る
##  - 下にベント流路（パック内ガス温度）、上に冷却板を描く
## 上部のボタンで断面を選ぶ（最大 MAX_SECTIONS 個。超えたら古いものから外す）。

signal selection_changed

const PackMap := preload("res://pack_map.gd")
const MAX_SECTIONS := 3
const T_TOP := 1200.0
const BTN_H := 20.0
const BTN_GAP := 3.0

var sim: RefCounted
var font: Font
var selected: Array = []       # [["row", 行], ["col", 列], ["level", 段]]
var _buttons: Array = []       # [Rect2, 種類, 番号]


func setup(pack_sim: RefCounted, defaults: Array) -> void:
	sim = pack_sim
	selected = defaults.duplicate(true)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_layout_buttons()


func is_selected(kind: String, n: int) -> bool:
	for s in selected:
		if s[0] == kind and s[1] == n:
			return true
	return false


func toggle(kind: String, n: int) -> void:
	for i in selected.size():
		if selected[i][0] == kind and selected[i][1] == n:
			selected.remove_at(i)
			selection_changed.emit()
			queue_redraw()
			return
	selected.append([kind, n])
	while selected.size() > MAX_SECTIONS:
		selected.remove_at(0)
	selection_changed.emit()
	queue_redraw()


func _layout_buttons() -> void:
	_buttons.clear()
	var x := 10.0
	var y := 26.0
	var groups := [["row", "行", sim.layout.rows], ["col", "列", sim.layout.cols], ["level", "高", sim.NZ]]
	for g in groups:
		var w := 30.0
		if x + (w + BTN_GAP) * g[2] > size.x - 8.0 and x > 10.0:
			x = 10.0
			y += BTN_H + BTN_GAP
		for n in g[2]:
			_buttons.append([Rect2(x, y, w, BTN_H), g[0], n, "%s%d" % [g[1], n + 1]])
			x += w + BTN_GAP
		x += 8.0


func _buttons_bottom() -> float:
	var b := 26.0
	for btn in _buttons:
		b = maxf(b, (btn[0] as Rect2).end.y)
	return b + 6.0


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED and sim != null:
		_layout_buttons()
		queue_redraw()


func _gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
		for btn in _buttons:
			if (btn[0] as Rect2).has_point(mb.position):
				toggle(btn[1], btn[2])
				accept_event()
				return
		accept_event()


static func _col(tc: float) -> Color:
	return PackMap.inferno(tc / T_TOP * 0.95 + 0.05)


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.02, 0.03, 0.05, 0.72))
	draw_rect(Rect2(Vector2.ZERO, size), Color(1, 1, 1, 0.15), false, 1.0)
	if font == null or sim == null:
		return
	draw_string(font, Vector2(10, 18), "断面図（最大%d面。ボタンで選択／解除）" % MAX_SECTIONS, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 1, 1, 0.85))
	for btn in _buttons:
		var r: Rect2 = btn[0]
		var on := is_selected(btn[1], btn[2])
		draw_rect(r, Color(0.25, 0.75, 1.0, 0.55) if on else Color(1, 1, 1, 0.08))
		draw_rect(r, Color(1, 1, 1, 0.3), false, 1.0)
		draw_string(font, r.position + Vector2(0, 15), btn[3], HORIZONTAL_ALIGNMENT_CENTER, r.size.x, 12, Color.WHITE)
	var top := _buttons_bottom()
	var legend_h := 22.0
	var n := selected.size()
	if n == 0:
		draw_string(font, Vector2(10, top + 20), "断面が選ばれていません", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 1, 1, 0.5))
		return
	var slot := (size.y - top - legend_h) / n
	for i in n:
		var area := Rect2(8.0, top + slot * i, size.x - 16.0, slot - 4.0)
		var s: Array = selected[i]
		match s[0]:
			"row":
				_draw_vertical(area, "行%d（手前から）の縦断面　左→右" % (s[1] + 1), _row_cells(s[1]), true)
			"col":
				_draw_vertical(area, "列%d（左から）の縦断面　手前→奥" % (s[1] + 1), _col_cells(s[1]), false)
			"level":
				_draw_level(area, s[1])
	_draw_legend(Rect2(10.0, size.y - legend_h + 4.0, size.x - 20.0, 8.0))


func _row_cells(row: int) -> Array:
	var cells := []
	for k in sim.layout.cols:
		cells.append(sim.layout.cell_at(row, k))
	return cells


func _col_cells(col: int) -> Array:
	var cells := []
	for r in sim.layout.rows:
		cells.append(sim.layout.cell_at(r, col))
	return cells


## 縦断面。cells は断面の左から並ぶセル。along_x: 行断面（x方向）か列断面（z方向）か
func _draw_vertical(area: Rect2, title: String, cells: Array, along_x: bool) -> void:
	draw_string(font, area.position + Vector2(0, 12), title, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.6, 0.9, 1.0))
	var pitch: float = sim.PITCH
	var radius: float = sim.C.RADIUS
	var r_mid: float = sim.R_MID
	var height: float = sim.C.HEIGHT
	var channel := 0.015       # ベント流路の高さ m
	var plate := 0.008         # 冷却板
	var span_w := pitch * cells.size()
	var span_h := height + channel + plate
	var body := Rect2(area.position + Vector2(0, 16), area.size - Vector2(0, 16))
	var sc := minf(body.size.x / span_w, body.size.y / span_h)
	var origin := Vector2(body.position.x + (body.size.x - span_w * sc) * 0.5, body.position.y)
	var w := span_w * sc
	var cell_top := origin.y + plate * sc
	var cell_h := height * sc
	# 背景（パック内ガス）、ベント流路、冷却板
	var gas_col := _col(sim.t_pack - 273.15)
	draw_rect(Rect2(origin.x, cell_top, w, cell_h + channel * sc), gas_col.darkened(0.55))
	draw_rect(Rect2(origin.x, cell_top + cell_h, w, channel * sc), gas_col)
	draw_rect(Rect2(origin.x, origin.y, w, plate * sc), Color(0.45, 0.6, 0.85) if sim.cooling else Color(0.5, 0.5, 0.52))
	var dz: float = cell_h / sim.NZ
	for i in cells.size():
		var c: int = cells[i]
		var cx := origin.x + (i + 0.5) * pitch * sc
		for z in sim.NZ:
			# z=0 が下（負極側・弁）
			var y: float = cell_top + cell_h - (z + 1) * dz
			var core := _col(sim.temp[sim.idx(c, z, 0)] - 273.15)
			var shell := _col(sim.temp[sim.idx(c, z, 1)] - 273.15)
			draw_rect(Rect2(cx - radius * sc, y, (radius - r_mid) * sc, dz), shell)
			draw_rect(Rect2(cx - r_mid * sc, y, 2.0 * r_mid * sc, dz), core)
			draw_rect(Rect2(cx + r_mid * sc, y, (radius - r_mid) * sc, dz), shell)
		var outline := Color(1, 1, 1, 0.35)
		var ow := 1.0
		if sim.cell_runaway_t[c] >= 0.0:
			outline = Color(1.0, 0.35, 0.1)
			ow = 2.0
		draw_rect(Rect2(cx - radius * sc, cell_top, 2.0 * radius * sc, cell_h), outline, false, ow)
		# 破裂した段の印（断面の向きによらず外周に描く）
		if sim.cell_rupture[c] == 1:
			var yr: float = cell_top + cell_h - (sim.cell_rupture_z[c] + 0.5) * dz
			draw_line(Vector2(cx + radius * sc - 3, yr - dz * 0.35), Vector2(cx + radius * sc + 3, yr + dz * 0.35), Color(0.1, 1.0, 1.0), 2.0)
		if c == sim.triggered_cell:
			draw_line(Vector2(cx - radius * sc - 6, cell_top + cell_h * 0.5), Vector2(cx, cell_top + cell_h * 0.5), Color(0.85, 0.9, 1.0), 2.0)
		var fs := 11 if sc * pitch > 34.0 else 9
		draw_string(font, Vector2(cx - pitch * sc * 0.5, cell_top + 11), "#%d" % (c + 1), HORIZONTAL_ALIGNMENT_CENTER, pitch * sc, fs, Color.WHITE)
	if not along_x:
		draw_string(font, Vector2(origin.x + w + 4, cell_top + cell_h), "奥", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1, 1, 1, 0.6))


## 水平断面（段 level の高さ）。手前（行0）を下に描く
func _draw_level(area: Rect2, level: int) -> void:
	var z_mm: float = (level + 0.5) * sim.C.HEIGHT / sim.NZ * 1000.0
	draw_string(font, area.position + Vector2(0, 12), "高さ%d（底から %.0f mm）の水平断面" % [level + 1, z_mm], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.6, 0.9, 1.0))
	var pitch: float = sim.PITCH
	var rows: int = sim.layout.rows
	var cols: int = sim.layout.cols
	var body := Rect2(area.position + Vector2(0, 16), area.size - Vector2(0, 16))
	var sc := minf(body.size.x / (pitch * cols), body.size.y / (pitch * rows))
	var size_px := Vector2(pitch * cols, pitch * rows) * sc
	var origin := body.position + Vector2((body.size.x - size_px.x) * 0.5, 0)
	draw_rect(Rect2(origin, size_px), _col(sim.t_pack - 273.15).darkened(0.55))
	var radius: float = sim.C.RADIUS * sc
	var r_mid: float = sim.R_MID * sc
	for c in sim.ncell:
		var rc: Vector2i = sim.layout.row_col(c)
		var center := origin + Vector2((rc.y + 0.5) * pitch * sc, (rows - 1 - rc.x + 0.5) * pitch * sc)
		draw_circle(center, radius, _col(sim.temp[sim.idx(c, level, 1)] - 273.15))
		draw_circle(center, r_mid, _col(sim.temp[sim.idx(c, level, 0)] - 273.15))
		draw_circle(center, sim.C.R_CORE * sc, Color(0.05, 0.05, 0.06))
		var outline := Color(1, 1, 1, 0.35)
		var ow := 1.0
		if sim.cell_runaway_t[c] >= 0.0:
			outline = Color(1.0, 0.35, 0.1)
			ow = 2.0
		draw_arc(center, radius, 0.0, TAU, 32, outline, ow)
		if sim.cell_rupture[c] == 1 and sim.cell_rupture_z[c] == level:
			draw_arc(center, radius + 2.0, -0.5, 0.5, 8, Color(0.1, 1.0, 1.0), 2.0)
		if radius > 12.0:
			draw_string(font, center + Vector2(-radius, 4), "%d" % (c + 1), HORIZONTAL_ALIGNMENT_CENTER, radius * 2.0, 10, Color(1, 1, 1, 0.9))


func _draw_legend(r: Rect2) -> void:
	var steps := 48
	for i in steps:
		var x := r.position.x + r.size.x * i / steps
		draw_rect(Rect2(x, r.position.y, r.size.x / steps + 1.0, r.size.y), _col(T_TOP * i / steps))
	for tc in [0, 400, 800, 1200]:
		var x: float = r.position.x + r.size.x * tc / T_TOP
		draw_string(font, Vector2(x - 20, r.position.y - 1), "%d" % tc, HORIZONTAL_ALIGNMENT_CENTER, 40, 10, Color(1, 1, 1, 0.7))
