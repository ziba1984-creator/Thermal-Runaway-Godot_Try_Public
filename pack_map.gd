extends Control
## パックを上から見た温度マップ（行×列はレイアウトに従う）。クリックで釘刺しもできる。

signal cell_clicked(c: int)

var cell_px := 50.0
var gap := 6.0

var layout: RefCounted
var ncell := 0

var font: Font
var temps_c := PackedFloat32Array()
var runaway := PackedByteArray()
var burnt := PackedByteArray()
var venting := PackedByteArray()
var hover := -1


func setup(pack_layout: RefCounted) -> void:
	layout = pack_layout
	ncell = layout.ncell
	# 4行なら少し小さく描く
	cell_px = 50.0 if layout.rows <= 2 else 40.0
	gap = 6.0 if layout.rows <= 2 else 5.0
	temps_c.resize(ncell)
	runaway.resize(ncell)
	burnt.resize(ncell)
	venting.resize(ncell)
	custom_minimum_size = Vector2(layout.cols * (cell_px + gap) + 20, layout.rows * (cell_px + gap) + 44)
	mouse_filter = Control.MOUSE_FILTER_STOP


func _rect_of(c: int) -> Rect2:
	# 直列順（S字）。行0（手前）を下段に描く
	var rc: Vector2i = layout.row_col(c)
	var y: float = 30.0 + (layout.rows - 1 - rc.x) * (cell_px + gap)
	return Rect2(Vector2(10.0 + rc.y * (cell_px + gap), y), Vector2(cell_px, cell_px))


static func inferno(t: float) -> Color:
	var c0 := Vector3(0.0002189403691192265, 0.001651004631001012, -0.01948089843709184)
	var c1 := Vector3(0.1065134194856116, 0.5639564367884091, 3.932712388889277)
	var c2 := Vector3(11.60249308247187, -3.972853965665698, -15.9423941062914)
	var c3 := Vector3(-41.70399613139459, 17.43639888205313, 44.35414519872813)
	var c4 := Vector3(77.162935699427, -33.40235894210092, -81.80730925738993)
	var c5 := Vector3(-71.31942824499214, 32.62606426397723, 73.20951985803202)
	var c6 := Vector3(25.13112622477341, -12.24266895238567, -23.07032500287172)
	t = clampf(t, 0.0, 1.0)
	var v := c0 + t * (c1 + t * (c2 + t * (c3 + t * (c4 + t * (c5 + t * c6)))))
	return Color(clampf(v.x, 0, 1), clampf(v.y, 0, 1), clampf(v.z, 0, 1))


func _gui_input(event: InputEvent) -> void:
	var mm := event as InputEventMouseMotion
	if mm != null:
		var h := -1
		for c in ncell:
			if _rect_of(c).has_point(mm.position):
				h = c
		if h != hover:
			hover = h
			queue_redraw()
	var mb := event as InputEventMouseButton
	if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
		for c in ncell:
			if _rect_of(c).has_point(mb.position):
				cell_clicked.emit(c)
				accept_event()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.02, 0.03, 0.05, 0.72))
	draw_rect(Rect2(Vector2.ZERO, size), Color(1, 1, 1, 0.15), false, 1.0)
	if font == null:
		return
	draw_string(font, Vector2(10, 20), "上面図（温度・状態）", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(1, 1, 1, 0.85))
	for c in ncell:
		var r := _rect_of(c)
		var tc := temps_c[c]
		draw_rect(r, inferno(tc / 1200.0 * 0.95 + 0.05))
		var border := Color(1, 1, 1, 0.25)
		var bw := 1.0
		if runaway[c] == 1:
			border = Color(1.0, 0.3, 0.1)
			bw = 3.0
		if c == hover:
			border = Color(0.4, 0.85, 1.0)
			bw = 3.0
		draw_rect(r, border, false, bw)
		var txt_col := Color.BLACK if tc > 650.0 else Color.WHITE
		draw_string(font, r.position + Vector2(4, 15), "#%d" % (c + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, txt_col)
		draw_string(font, r.position + Vector2(0, cell_px * 0.66), "%d°" % int(tc), HORIZONTAL_ALIGNMENT_CENTER, cell_px, 14 if cell_px >= 50.0 else 12, txt_col)
		var tag := ""
		if burnt[c] == 1:
			tag = "焼損"
		elif runaway[c] == 1:
			tag = "暴走"
		elif venting[c] == 1:
			tag = "弁開"
		if tag != "":
			draw_string(font, r.position + Vector2(0, cell_px * 0.94), tag, HORIZONTAL_ALIGNMENT_CENTER, cell_px, 11 if cell_px >= 50.0 else 9, txt_col)
