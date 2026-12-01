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
# 缶の破裂（作者の仮定）: 肉厚0.5 mm・引張強さ約350 MPaの鋼製薄肉円筒のフープ応力 p = 2tσ/D から概算
@export var burst_enabled := true
@export var burst_mpa := 7.0         # 常温での破裂差圧 [MPaG]。高温では鋼の強度低下に応じて下がる
@export var rupture_area_mm2 := 100.0 # 破裂口の面積（側面の裂け目）

const LIMITS := {
	"opening_mpa": [0.05, 5.0],
	"vent_area_mm2": [1.0, 500.0],
	"isc_temp_c": [80.0, 300.0],
	"electrical_wh": [1.0, 200.0],
	"heat_fraction": [0.0, 1.0],
	"isc_tau_s": [0.005, 20.0],
	"release99_s": [0.01, 10.0],
	"burst_mpa": [0.5, 30.0],
	"rupture_area_mm2": [5.0, 2000.0],
}

# 炭素鋼の高温での強度低下係数 k_y,θ（EN 1993-1-2 表3.1）。[温度 °C, 係数]
const STEEL_STRENGTH := [
	[20.0, 1.0], [400.0, 1.0], [500.0, 0.78], [600.0, 0.47], [700.0, 0.23],
	[800.0, 0.11], [900.0, 0.06], [1000.0, 0.04], [1100.0, 0.02], [1200.0, 0.0]]
const STEEL_STRENGTH_MIN := 0.02     # 1100 °C 超でも破裂差圧を0にしない（数値上の下限）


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


## 缶壁温度 [K] での破裂差圧 [Pa]
func burst_pa(wall_t: float) -> float:
	return burst_mpa * 1e6 * maxf(steel_strength_factor(wall_t - 273.15), STEEL_STRENGTH_MIN)


static func steel_strength_factor(t_c: float) -> float:
	if t_c <= STEEL_STRENGTH[0][0]:
		return STEEL_STRENGTH[0][1]
	for i in range(1, STEEL_STRENGTH.size()):
		var a: Array = STEEL_STRENGTH[i - 1]
		var b: Array = STEEL_STRENGTH[i]
		if t_c <= b[0]:
			return lerpf(a[1], b[1], (t_c - a[0]) / (b[0] - a[0]))
	return STEEL_STRENGTH[-1][1]


func summary() -> String:
	return "開弁 %.3f MPaG / 開口 %.0f mm² / %s / %s" % [opening_mpa, vent_area_mm2,
		"急速放出 99%% / %.3f s" % release99_s if rapid_enabled else "温度依存反応",
		"缶破裂 %.1f MPaG（常温）" % burst_mpa if burst_enabled else "缶破裂なし"]
