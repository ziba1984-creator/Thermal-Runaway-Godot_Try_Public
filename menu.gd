extends Control
## デモ選択メニュー
const SettingsDialog := preload("res://settings_dialog.gd")


func _ready() -> void:
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Yu Gothic UI", "Meiryo", "MS Gothic", "sans-serif"])
	set_anchors_preset(Control.PRESET_FULL_RECT)

	var bg := ColorRect.new()
	bg.color = Color(0.02, 0.025, 0.035)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_CENTER)
	box.custom_minimum_size = Vector2(640, 0)
	box.position = Vector2(-320, -240)
	box.add_theme_constant_override("separation", 18)
	add_child(box)

	var title := Label.new()
	title.text = "4680 円筒電池　熱暴走シミュレーション"
	title.add_theme_font_override("font", font)
	title.add_theme_font_size_override("font_size", 34)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)

	var sub := Label.new()
	sub.text = "物理モデル（熱伝導・分解反応・内部短絡・ガス・防爆弁）＋ 粒子による噴流表現"
	sub.add_theme_font_override("font", font)
	sub.add_theme_font_size_override("font_size", 16)
	sub.add_theme_color_override("font_color", Color(1, 1, 1, 0.6))
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(sub)

	box.add_child(_button(font, "単セル：外部加熱から熱暴走まで（断面温度）", "res://main.tscn"))
	box.add_child(_button(font, "密閉パック（14直列）：1本の釘刺しから類焼", "res://pack.tscn"))
	box.add_child(_button(font, "密閉パック（28直列・4×7）：上下ホルダ＋上面バスバー、断面図つき", "res://pack28.tscn"))
	var settings := SettingsDialog.new()
	add_child(settings)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 16)
	box.add_child(row)
	for for_pack in [false, true]:
		var button := Button.new()
		button.text = "パックのセル設定" if for_pack else "単セルの設定"
		button.add_theme_font_override("font", font)
		button.add_theme_font_size_override("font_size", 18)
		button.pressed.connect(func() -> void: settings.show_settings(for_pack))
		row.add_child(button)

	var note := Label.new()
	note.text = "パラメータは文献値ベースの近似です（定量予測ではありません）"
	note.add_theme_font_override("font", font)
	note.add_theme_font_size_override("font_size", 13)
	note.add_theme_color_override("font_color", Color(1, 1, 1, 0.45))
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(note)


func _button(font: Font, text: String, scene: String) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_override("font", font)
	b.add_theme_font_size_override("font_size", 20)
	b.custom_minimum_size = Vector2(0, 56)
	b.pressed.connect(func() -> void: get_tree().change_scene_to_file(scene))
	return b


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key != null and key.pressed and key.physical_keycode == KEY_ESCAPE:
		get_tree().quit()
