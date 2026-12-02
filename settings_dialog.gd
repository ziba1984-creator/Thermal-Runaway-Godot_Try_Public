extends ConfirmationDialog
## 編集はローカルのコピーに行い、適用時だけセッション設定を更新する。

signal settings_applied

const Parameters := preload("res://cell_parameters.gd")
const FIELDS := [
	["opening_mpa", "開弁差圧 [MPaG]", 0.001],
	["vent_area_mm2", "弁の有効開口面積 [mm²]", 1.0],
	["isc_temp_c", "短絡・急速放出の開始温度 [°C]", 1.0],
	["electrical_wh", "セルの電気エネルギー [Wh]", 0.1],
	["heat_fraction", "電気エネルギーが熱になる割合 [0–1]", 0.01],
	["isc_tau_s", "通常の内部短絡の時定数 [s]", 0.005],
	["release99_s", "急速モードの99%放出時間 [s]", 0.01],
	["burst_mpa", "缶の破裂差圧（常温） [MPaG]", 0.1],
	["rupture_area_mm2", "破裂口の初期面積 [mm²]", 5.0],
]

var _for_pack := false
var _fields := {}
var _rapid: CheckBox
var _burst: CheckBox
var _pressure: Label
var _description: Label


func _ready() -> void:
	min_size = Vector2i(760, 720)
	size = min_size
	exclusive = true
	get_cancel_button().text = "キャンセル"
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Yu Gothic UI", "Meiryo", "sans-serif"])
	theme = Theme.new()
	theme.default_font = font
	theme.default_font_size = 17
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 12)
	add_child(content)
	var presets := HBoxContainer.new()
	presets.add_theme_constant_override("separation", 12)
	content.add_child(presets)
	for fast in [false, true]:
		var button := Button.new()
		button.text = "従来の設定" if not fast else "急速放出：0.1秒 / 1 MPaG"
		button.pressed.connect(func() -> void:
			var p := Parameters.new(_for_pack)
			if fast:
				p.use_rapid_preset()
			_fill(p))
		presets.add_child(button)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 22)
	grid.add_theme_constant_override("v_separation", 8)
	content.add_child(grid)
	for field in FIELDS:
		var label := Label.new()
		label.text = field[1]
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(label)
		var spin := SpinBox.new()
		spin.min_value = Parameters.LIMITS[field[0]][0]
		spin.max_value = Parameters.LIMITS[field[0]][1]
		# 値は細かい精度で保持し（既定の1.498675 MPaGを丸めない）、矢印だけ扱いやすい刻みにする。
		spin.step = 0.000001
		spin.custom_arrow_step = field[2]
		spin.custom_minimum_size.x = 170
		grid.add_child(spin)
		_fields[field[0]] = spin
		spin.value_changed.connect(func(_value: float) -> void: _update_notes())
	_rapid = CheckBox.new()
	_rapid.text = "急速放出モード（開始温度に達したセル全体に適用）"
	_rapid.toggled.connect(func(_on: bool) -> void: _update_notes())
	content.add_child(_rapid)
	_burst = CheckBox.new()
	_burst.text = "缶の破裂を計算する（高温で強度が下がり、破裂口は内圧に応じて広がる）"
	_burst.toggled.connect(func(_on: bool) -> void: _update_notes())
	content.add_child(_burst)
	_pressure = Label.new()
	content.add_child(_pressure)
	_description = Label.new()
	_description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_description.custom_minimum_size = Vector2(710, 112)
	content.add_child(_description)
	confirmed.connect(_apply)


func show_settings(for_pack: bool, restart := false) -> void:
	_for_pack = for_pack
	title = "セル設定 — " + ("パック内の全セル（14直列・28直列共通）" if for_pack else "単セル")
	get_ok_button().text = "適用して最初から" if restart else "設定を適用"
	var settings := get_node("/root/SimulationSettings")
	_fill(settings.pack if for_pack else settings.single)
	popup_centered()


func _fill(p: Parameters) -> void:
	for key in _fields:
		_fields[key].set_value_no_signal(p.get(key))
		# SpinBoxの表示更新を待たずに適用しても古い入力文字列を読まない。
		_fields[key].get_line_edit().text = str(_fields[key].value)
	_rapid.set_pressed_no_signal(p.rapid_enabled)
	_burst.set_pressed_no_signal(p.burst_enabled)
	_update_notes()


func _update_notes() -> void:
	if _pressure == null:
		return
	_pressure.text = "大気中：%.3f MPaG = %.3f MPa(abs)　パック内：内外差圧で開弁" % [
		_fields.opening_mpa.value, _fields.opening_mpa.value + 0.101325]
	if _burst.button_pressed:
		var b: float = _fields.burst_mpa.value
		_pressure.text += "
缶の破裂差圧：常温 %.1f / 500°C %.1f / 700°C %.2f / 900°C %.2f MPaG" % [
			b, b * Parameters.steel_strength_factor(500.0), b * Parameters.steel_strength_factor(700.0), b * Parameters.steel_strength_factor(900.0)]
	_fields.release99_s.editable = _rapid.button_pressed
	_fields.burst_mpa.editable = _burst.button_pressed
	_fields.rupture_area_mm2.editable = _burst.button_pressed
	_description.text = (
		"急速モードは、開始温度に達してから残存する分解反応・短絡エネルギーの99%を指定時間で熱に変え、ガスを生成する経験的モデルです。排気にかかる時間は開口面積と圧力にも依存します。"
		if _rapid.button_pressed else
		"通常モードは温度依存の分解反応と内部短絡を計算します。短絡の時定数は63%の放電にかかる時間で、99%の放電には約4.6倍かかります。")
	_description.text += "\n設定はアプリ終了まで保持。実測値への適合は別途必要です。"


func _apply() -> void:
	# 編集中の入力欄も確定してから読み取る。
	var p := Parameters.new(_for_pack)
	for key in _fields:
		_fields[key].apply()
		p.set(key, _fields[key].value)
	p.rapid_enabled = _rapid.button_pressed
	p.burst_enabled = _burst.button_pressed
	var settings := get_node("/root/SimulationSettings")
	if _for_pack:
		settings.pack = p.validated_copy()
	else:
		settings.single = p.validated_copy()
	settings_applied.emit()
