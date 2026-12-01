extends Resource
## 実行開始時にコピーするセル設定。圧力はセル内外の差圧、温度は摂氏。

@export var opening_mpa := 1.498675 # 従来の 1.6 MPa(abs) − 大気圧
@export var vent_area_mm2 := 25.0
@export var isc_temp_c := 200.0
@export var electrical_wh := 93.6
@export var heat_fraction := 0.35
@export var isc_tau_s := 2.0
@export var rapid_enabled := false
@export var release99_s := 0.1

const LIMITS := {
	"opening_mpa": [0.05, 5.0],
	"vent_area_mm2": [1.0, 500.0],
	"isc_temp_c": [80.0, 300.0],
	"electrical_wh": [1.0, 200.0],
	"heat_fraction": [0.0, 1.0],
	"isc_tau_s": [0.005, 20.0],
	"release99_s": [0.01, 10.0],
}


func _init(for_pack := false) -> void:
	if for_pack:
		isc_temp_c = 170.0


func use_rapid_preset() -> void:
	opening_mpa = 1.0
	rapid_enabled = true
	release99_s = 0.1
	heat_fraction = 1.0


func validated_copy() -> Resource:
	var copy := duplicate()
	for key in LIMITS:
		var value := float(get(key))
		if not is_finite(value):
			value = float(LIMITS[key][0])
		copy.set(key, clampf(value, LIMITS[key][0], LIMITS[key][1]))
	return copy


func release_fraction(dt: float) -> float:
	# 指定時間で残量が1%になる指数減衰。追加エネルギーは作らない。
	return 1.0 - exp(-log(100.0) * dt / release99_s)


func summary() -> String:
	return "開弁 %.3f MPaG / 開口 %.0f mm² / %s" % [opening_mpa, vent_area_mm2,
		"急速放出 99%% / %.3f s" % release99_s if rapid_enabled else "温度依存反応"]
