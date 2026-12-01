extends RefCounted
## 4680円筒セル 熱暴走モデル
##  - 巻回体を軸対称(r-z)の2次元有限体積で解く熱伝導（異方性あり）
##  - 4段階の分解反応（Hatchard / Kim et al. 2007 型のアレニウス式）
##  - セパレータ崩壊による内部短絡（電気エネルギーの一部を放出）
##  - ガス発生・電解液蒸気圧 → 内圧
##  - 負極側の防爆弁：破裂圧で開放、圧縮性オリフィス流れ（チョーク判定あり）で噴出
##  - 缶の破裂：缶壁の最高温度で強度を下げた破裂差圧を超えると、側面に破裂口が開く
## パラメータは文献値ベースの近似。定量予測ではなく現象の流れを示すためのもの。
## 参考: Hatchard et al., J. Electrochem. Soc. 148 (2001) A755 / Kim et al., J. Power Sources 170 (2007) 476
##       （出典の詳細と独自の調整点は README.md の「参考文献・謝辞」を参照）

const R_GAS := 8.314
const T_AMB := 298.15
const P_ATM := 101325.0
const SIGMA := 5.670e-8
const Parameters := preload("res://cell_parameters.gd")

var parameters: Parameters
var rapid_active := false
var rapid_started_at := -1.0

# --- 形状 [m] ---
const RADIUS := 0.023     # 直径46mm
const R_CORE := 0.0015    # 中心の空洞
const HEIGHT := 0.080     # 高さ80mm
const NR := 10            # 半径方向の分割数
const NZ := 20            # 軸方向の分割数（j=0 が正極側, j=NZ-1 が負極側/防爆弁）

# --- 熱物性（巻回体の等価値）---
const RHO := 2670.0       # kg/m3（約355gのセル）
const CP := 1000.0        # J/kgK
const K_R := 1.0          # 半径方向（積層を横切る）W/mK
const K_Z := 30.0         # 軸方向（タブレス構造で高い）W/mK
const H_CONV := 10.0      # 自然対流 W/m2K
const EMISSIVITY := 0.8

# --- 外部ヒーター（胴の中央60%に巻いたバンドヒーター）---
const HEATER_POWER := 100.0
const HEATER_BAND := 0.6

# --- 分解反応（Kim et al. 2007 を NMC 向けに調整）---
const A_SEI := 1.667e15
const E_SEI := 1.3508e5
const H_SEI := 2.57e5
const C_SEI0 := 0.15
const A_NE := 2.5e13
const E_NE := 1.3508e5
const H_NE := 1.714e6
const C_NE0 := 0.75
const T_SEI0 := 0.033
const W_C := 610.4
const A_PE := 6.667e13
const E_PE := 1.396e5
const H_PE := 6.0e5
const W_P := 1221.2
const ALPHA0 := 0.04
const A_E := 5.14e25
const E_E := 2.74e5
const H_E := 1.55e5
const W_E := 406.9

# 内部短絡の温度・エネルギー・時定数は cell_parameters.gd で設定する。

# --- ガス ---
const V_FREE := 6.6e-6        # 内部の空隙体積 m3
const GAS_SEI := 0.1          # 各反応の総ガス発生量 mol
const GAS_NE := 0.6
const GAS_PE := 0.5
const GAS_E := 0.8
const SOLVENT0 := 0.35        # 溶媒（DMC等）mol
const L_VAP := 3.5e4          # 蒸発潜熱 J/mol
const T_BOIL := 363.0         # DMC沸点
const P_VAP_MAX := 4.0e6
const CP_GAS_MOL := 40.0

# --- 防爆弁 ---
# 開弁差圧・開口面積は cell_parameters.gd で設定する。
const CD := 0.8
const GAMMA := 1.3
const M_GAS := 0.030          # ベントガス平均分子量 kg/mol
# 破裂口は内圧が破裂差圧を超えている間広がる（裂け目の進展）。上限は缶の断面積（底抜けに相当）
const RUPTURE_AREA_MAX_MM2 := PI * RADIUS * RADIUS * 1e6
const RUPTURE_GROWTH_MAX := 2.0   # 1ステップで広がる倍率の上限

# ---------------- 状態 ----------------
var t := 0.0
var temp := PackedFloat64Array()
var temp_hist_max := PackedFloat64Array()
var c_sei := PackedFloat64Array()
var c_ne := PackedFloat64Array()
var t_sei := PackedFloat64Array()
var alpha := PackedFloat64Array()
var c_e := PackedFloat64Array()
var soc := PackedFloat64Array()
var isc := PackedByteArray()

var heater_on := true
var n_gas := 0.0
var solvent := SOLVENT0
var vent_open := false
var ruptured := false
var rupture_j := -1       # 破裂した段（缶壁が最も熱い段）
var rupture_area := 0.0   # 現在の破裂口の面積 mm²
var burst_now := 0.0      # 現在の缶壁温度での破裂差圧 Pa
var t_wall_max := T_AMB   # 缶壁（外周ノード）の最高温度
var _wall_j := 0
var pressure := P_ATM
var n_dot_out := 0.0      # mol/s
var m_dot_out := 0.0      # kg/s
var v_exit := 0.0         # m/s
var t_gas := T_AMB
var choked := false

var t_max := T_AMB
var t_avg := T_AMB
var t_surf := T_AMB
var peak_t := T_AMB
var peak_p := P_ATM
var q_react := 0.0        # 反応＋短絡の発熱 W
var max_rate := 0.0       # 最大昇温速度 K/s
var max_self_rate := 0.0  # 自己発熱による最大昇温速度 K/s
var soc_avg := 1.0
var gas_total := 0.0
var mass_vented := 0.0

var phase := "heating"
var events: Array = []    # [時刻, キー]
var _flags := {}

# ---------------- 幾何 ----------------
var dr := 0.0
var dz := 0.0
var v_total := 0.0
var cell_vol := PackedFloat64Array()
var g_r := PackedFloat64Array()
var g_z := PackedFloat64Array()
var a_end := PackedFloat64Array()
var a_side := 0.0
var heater_mask := PackedByteArray()
var heater_count := 0
var dt_diff := 0.1
var _flux := PackedFloat64Array()
var _gk_sei := 0.0
var _gk_ne := 0.0
var _gk_pe := 0.0
var _gk_e := 0.0
var _e_isc_vol := 0.0
var _gk := PackedFloat64Array()


func _init(settings: Parameters = null) -> void:
	parameters = (settings if settings != null else Parameters.new()).validated_copy()
	var n := NR * NZ
	for arr_name in ["temp", "temp_hist_max", "c_sei", "c_ne", "t_sei", "alpha", "c_e", "soc", "_flux"]:
		var a := PackedFloat64Array()
		a.resize(n)
		set(arr_name, a)
	isc.resize(n)
	cell_vol.resize(NR)
	g_r.resize(NR)
	g_z.resize(NR)
	a_end.resize(NR)
	heater_mask.resize(NZ)

	dr = (RADIUS - R_CORE) / NR
	dz = HEIGHT / NZ
	for i in NR:
		var ri := R_CORE + i * dr
		var ro := ri + dr
		var ring := PI * (ro * ro - ri * ri)
		cell_vol[i] = ring * dz
		a_end[i] = ring
		g_z[i] = K_Z * ring / dz
		g_r[i] = K_R * 2.0 * PI * ro * dz / dr if i < NR - 1 else 0.0
	a_side = 2.0 * PI * RADIUS * dz
	v_total = PI * (RADIUS * RADIUS - R_CORE * R_CORE) * HEIGHT

	for j in NZ:
		var zc := (j + 0.5) * dz
		heater_mask[j] = 1 if absf(zc - HEIGHT * 0.5) < HEATER_BAND * HEIGHT * 0.5 else 0
		heater_count += heater_mask[j]

	# 陽解法の安定条件
	dt_diff = INF
	for i in NR:
		var g_sum := 2.0 * g_z[i] + g_r[i] + (g_r[i - 1] if i > 0 else 0.0) + 300.0 * (a_side + a_end[i])
		dt_diff = minf(dt_diff, 0.45 * RHO * CP * cell_vol[i] / g_sum)

	_gk_sei = GAS_SEI / (C_SEI0 * v_total)
	_gk_ne = GAS_NE / (C_NE0 * v_total)
	_gk_pe = GAS_PE / ((1.0 - ALPHA0) * v_total)
	_gk_e = GAS_E / v_total
	_e_isc_vol = parameters.electrical_wh * 3600.0 * parameters.heat_fraction / v_total
	_gk = PackedFloat64Array([_gk_sei, _gk_ne, _gk_pe, _gk_e])

	for k in n:
		temp[k] = T_AMB
		temp_hist_max[k] = T_AMB
		c_sei[k] = C_SEI0
		c_ne[k] = C_NE0
		t_sei[k] = T_SEI0
		alpha[k] = ALPHA0
		c_e[k] = 1.0
		soc[k] = 1.0
	n_gas = P_ATM * V_FREE / (R_GAS * T_AMB)
	burst_now = parameters.burst_pa(T_AMB)


## 実時間 duration [s] だけ進める（内部で適応刻み）。上限ステップ数で打ち切る。
func advance(duration: float, max_steps := 40) -> void:
	var remaining := duration
	var steps := 0
	while remaining > 1e-9 and steps < max_steps:
		var dt := minf(remaining, dt_limit())
		_step(dt)
		remaining -= dt
		steps += 1


func dt_limit() -> float:
	var dt := dt_diff
	if parameters.rapid_enabled and ((rapid_active and t - rapid_started_at < parameters.release99_s * 3.0)
			or (not rapid_active and t_max >= parameters.isc_temp_c + 272.15)):
		dt = minf(dt, parameters.release99_s / 100.0)
	if t_max > parameters.isc_temp_c + 253.15 and soc_avg > 1e-6:
		dt = minf(dt, parameters.isc_tau_s / 20.0)
	if max_rate > 0.0:
		dt = minf(dt, 8.0 / max_rate)
	if vent_open and n_dot_out > 1e-3:
		dt = minf(dt, 0.05)
	# 熱暴走域（セパレータ崩壊が近い／反応が活発）は細かく刻む
	if t_max > 430.0 and (soc_avg > 0.02 or max_self_rate > 0.5):
		dt = minf(dt, 0.01)
	return maxf(dt, 1e-5)


func _h(T: float) -> float:
	return H_CONV + EMISSIVITY * SIGMA * (T * T + T_AMB * T_AMB) * (T + T_AMB)


func _step(dt: float) -> void:
	var rcp := RHO * CP
	if parameters.rapid_enabled and not rapid_active:
		for T in temp:
			if T >= parameters.isc_temp_c + 273.15:
				rapid_active = true
				rapid_started_at = t
				_event("isc")
				_event("runaway")
				heater_on = false
				break
	var heater_q := HEATER_POWER / heater_count if heater_on else 0.0

	# 1) 熱伝導・境界（旧温度で評価）
	for j in NZ:
		for i in NR:
			var idx := j * NR + i
			var T := temp[idx]
			var q := 0.0
			if i < NR - 1:
				q += g_r[i] * (temp[idx + 1] - T)
			if i > 0:
				q += g_r[i - 1] * (temp[idx - 1] - T)
			if j < NZ - 1:
				q += g_z[i] * (temp[idx + NR] - T)
			if j > 0:
				q += g_z[i] * (temp[idx - NR] - T)
			if i == NR - 1:
				q += _h(T) * a_side * (T_AMB - T)
				if heater_mask[j] == 1:
					q += heater_q
			if j == 0 or j == NZ - 1:
				q += _h(T) * a_end[i] * (T_AMB - T)
			_flux[idx] = q

	# 2) 反応（指数積分で硬い系でも安定）＋温度更新
	var gas := 0.0
	var q_tot := 0.0
	var mrate := 0.0
	var mself := 0.0
	var tmax := 0.0
	var tsum := 0.0
	var tsurf := 0.0
	var soc_sum := 0.0
	for j in NZ:
		for i in NR:
			var idx := j * NR + i
			var T := temp[idx]
			var v := cell_vol[i]
			var e := 0.0   # J/m3
			var g := 0.0   # mol/m3
			if rapid_active:
				var released := release_remaining(self, idx, dt, _gk, _e_isc_vol)
				e = released.x
				g = released.y
			elif T > 320.0:
				var inv_rt := 1.0 / (R_GAS * T)
				# SEI分解
				var c := c_sei[idx]
				if c > 1e-7:
					var cn := c * exp(-A_SEI * exp(-E_SEI * inv_rt) * dt)
					e += H_SEI * W_C * (c - cn)
					g += _gk_sei * (c - cn)
					c_sei[idx] = cn
				# 負極-電解液反応（SEIが厚くなるほど抑制）
				c = c_ne[idx]
				if c > 1e-7:
					var k := A_NE * exp(-E_NE * inv_rt) * exp(-t_sei[idx] / T_SEI0)
					var cn := c * exp(-k * dt)
					e += H_NE * W_C * (c - cn)
					g += _gk_ne * (c - cn)
					t_sei[idx] += c - cn
					c_ne[idx] = cn
				# 正極分解（自己触媒型：ロジスティック解）
				var a := alpha[idx]
				if a < 0.9999:
					var k := A_PE * exp(-E_PE * inv_rt)
					var an := 1.0 / (1.0 + (1.0 - a) / a * exp(-k * dt))
					e += H_PE * W_P * (an - a)
					g += _gk_pe * (an - a)
					alpha[idx] = an
				# 電解液分解
				c = c_e[idx]
				if c > 1e-7:
					var cn := c * exp(-A_E * exp(-E_E * inv_rt) * dt)
					e += H_E * W_E * (c - cn)
					g += _gk_e * (c - cn)
					c_e[idx] = cn
				# 内部短絡
				if isc[idx] == 0 and T > parameters.isc_temp_c + 273.15:
					isc[idx] = 1
					_event("isc")
				if isc[idx] == 1 and soc[idx] > 1e-6:
					var sn := soc[idx] * exp(-dt / parameters.isc_tau_s)
					e += _e_isc_vol * (soc[idx] - sn)
					soc[idx] = sn
			var d_self := e / rcp
			var Tn := T + _flux[idx] * dt / (rcp * v) + d_self
			temp[idx] = Tn
			mrate = maxf(mrate, absf(Tn - T) / dt)
			mself = maxf(mself, d_self / dt)
			q_tot += e * v / dt
			gas += g * v
			tmax = maxf(tmax, Tn)
			tsum += Tn * v
			soc_sum += soc[idx] * v
			if i == NR - 1:
				tsurf += Tn
			if Tn > temp_hist_max[idx]:
				temp_hist_max[idx] = Tn

	t += dt
	max_rate = mrate
	max_self_rate = mself
	q_react = q_tot
	t_max = tmax
	t_avg = tsum / v_total
	t_surf = tsurf / NZ
	soc_avg = soc_sum / v_total
	n_gas += gas
	gas_total += gas

	# 3) 内圧と防爆弁
	_update_vent(dt)
	peak_p = maxf(peak_p, pressure)   # 排気後の圧力（1ステップ分のガスを溜めた瞬間値ではなく）
	_grow_rupture()
	_smooth(dt)

	# ベントガスが持ち去るエンタルピー
	if n_dot_out > 0.0 and t_avg > T_AMB + 1.0:
		var e_loss := n_dot_out * dt * CP_GAS_MOL * (t_avg - T_AMB)
		var k_loss := minf(e_loss / (rcp * v_total * (t_avg - T_AMB)), 1.0)
		for idx in temp.size():
			temp[idx] -= k_loss * (temp[idx] - T_AMB)
	_refresh_temperature()

	_update_phase()


func _p_vap(T: float) -> float:
	var p := P_ATM * exp(-L_VAP / R_GAS * (1.0 / T - 1.0 / T_BOIL))
	return minf(p, P_VAP_MAX) * (solvent / SOLVENT0)


func _update_vent(dt: float) -> void:
	t_gas = t_avg
	var p_vap := _p_vap(t_gas)
	var p_gas := n_gas * R_GAS * t_gas / V_FREE
	pressure = p_gas + p_vap

	burst_now = parameters.burst_pa(t_wall_max)
	if not vent_open and pressure - P_ATM >= parameters.opening_mpa * 1e6:
		vent_open = true
		_event("vent")
	if parameters.burst_enabled and not ruptured and pressure - P_ATM >= burst_now:
		ruptured = true
		rupture_j = _wall_j
		rupture_area = parameters.rupture_area_mm2
		_event("rupture")
	if not vent_open and not ruptured:
		n_dot_out = 0.0
		m_dot_out = 0.0
		v_exit = 0.0
		return

	var flow := _vent_flow(pressure, t_gas)
	if flow <= 0.0:
		n_dot_out = 0.0
		m_dot_out = 0.0
		v_exit = 0.0
		choked = false
		_equalize_pressure()
		return
	v_exit = _exit_velocity(pressure, t_gas)

	# 非凝縮ガス：後退オイラー（流量 ∝ 圧力 の線形化）で硬さを回避
	var x_g := p_gas / pressure
	var n_amb := maxf(P_ATM - p_vap, 0.0) * V_FREE / (R_GAS * t_gas)
	var excess := maxf(n_gas - n_amb, 1e-12)
	var k := flow * x_g / excess
	var n_new := minf((n_gas + k * dt * n_amb) / (1.0 + k * dt), n_gas)
	var ng_out := (n_gas - n_new) / dt
	n_gas = n_new
	# 電解液蒸気：瞬時蒸発とみなし、液がある限り蒸気分を流す
	var nv_out := minf(flow * (1.0 - x_g), solvent / dt)
	solvent -= nv_out * dt

	n_dot_out = ng_out + nv_out
	m_dot_out = n_dot_out * M_GAS
	mass_vented += m_dot_out * dt
	_equalize_pressure()


func _equalize_pressure() -> void:
	# 弁が開いている以上、大気圧を下回ったら外気が入る
	var n_floor := maxf(P_ATM - _p_vap(t_gas), 0.0) * V_FREE / (R_GAS * t_gas)
	n_gas = maxf(n_gas, n_floor)
	pressure = n_gas * R_GAS * t_gas / V_FREE + _p_vap(t_gas)


## 表示用に平滑化した値（セル単位の発火による細かい振動をならす）
var pressure_smooth := P_ATM
var n_dot_smooth := 0.0
var v_exit_smooth := 0.0


func _smooth(dt: float) -> void:
	var k := 1.0 - exp(-dt / 0.15)
	pressure_smooth = lerpf(pressure_smooth, pressure, k)
	n_dot_smooth = lerpf(n_dot_smooth, n_dot_out, k)
	v_exit_smooth = lerpf(v_exit_smooth, v_exit, k)


## 圧縮性オリフィス流れ [mol/s]
func _vent_flow(P: float, T: float) -> float:
	if P <= P_ATM:
		return 0.0
	var rs := R_GAS / M_GAS
	var pr_crit := pow(2.0 / (GAMMA + 1.0), GAMMA / (GAMMA - 1.0))
	var pr := P_ATM / P
	choked = pr < pr_crit
	pr = maxf(pr, pr_crit)
	var term := pow(pr, 2.0 / GAMMA) - pow(pr, (GAMMA + 1.0) / GAMMA)
	var mdot := CD * open_area_m2() * P * sqrt(2.0 * GAMMA / ((GAMMA - 1.0) * rs * T) * term)
	return mdot / M_GAS


## 排気後も破裂差圧を超えていれば裂け目が広がる（流量は面積にほぼ比例）
func _grow_rupture() -> void:
	if not ruptured or rupture_area >= RUPTURE_AREA_MAX_MM2:
		return
	var ratio := (pressure - P_ATM) / maxf(burst_now, 1.0)
	if ratio > 1.0:
		rupture_area = minf(rupture_area * minf(ratio, RUPTURE_GROWTH_MAX), RUPTURE_AREA_MAX_MM2)


## 開いている排気口の合計面積 [m²]（防爆弁＋破裂口）
func open_area_m2() -> float:
	var a := 0.0
	if vent_open:
		a += parameters.vent_area_mm2
	if ruptured:
		a += rupture_area
	return a * 1e-6


## 噴出のうち破裂口から出る割合（面積比）
func rupture_share() -> float:
	if not ruptured:
		return 0.0
	return rupture_area / (rupture_area + (parameters.vent_area_mm2 if vent_open else 0.0))


## 弁出口の噴出速度 [m/s]（チョーク時は音速）
func _exit_velocity(P: float, T: float) -> float:
	var rs := R_GAS / M_GAS
	var pr_crit := pow(2.0 / (GAMMA + 1.0), GAMMA / (GAMMA - 1.0))
	var pr := maxf(P_ATM / P, pr_crit)
	return sqrt(2.0 * GAMMA / (GAMMA - 1.0) * rs * T * (1.0 - pow(pr, (GAMMA - 1.0) / GAMMA)))


func _event(key: String) -> void:
	if _flags.has(key):
		return
	_flags[key] = true
	events.append([t, key])


func _refresh_temperature() -> void:
	t_max = 0.0
	t_avg = 0.0
	t_surf = 0.0
	t_wall_max = 0.0
	for j in NZ:
		for i in NR:
			var T := temp[j * NR + i]
			t_max = maxf(t_max, T)
			t_avg += T * cell_vol[i] / v_total
			if i == NR - 1:
				t_surf += T / NZ
				if T > t_wall_max:
					t_wall_max = T
					_wall_j = j


## 急速放出の経験的モデル。温度依存反応に代わり、残存量だけを消費する。
## 単セル・パックで共通。戻り値は発熱 [J/m³] と生成ガス [mol/m³]。
static func release_remaining(state: RefCounted, k: int, dt: float, gk: PackedFloat64Array, e_isc: float) -> Vector2:
	var f: float = state.parameters.release_fraction(dt)
	var sei: float = state.c_sei[k] * f
	var ne: float = state.c_ne[k] * f
	var pe: float = (1.0 - state.alpha[k]) * f
	var el: float = state.c_e[k] * f
	var charge: float = state.soc[k] * f
	state.c_sei[k] -= sei
	state.c_ne[k] -= ne
	state.t_sei[k] += ne
	state.alpha[k] += pe
	state.c_e[k] -= el
	state.soc[k] -= charge
	state.isc[k] = 1
	return Vector2(H_SEI * W_C * sei + H_NE * W_C * ne + H_PE * W_P * pe + H_E * W_E * el + e_isc * charge,
		gk[0] * sei + gk[1] * ne + gk[2] * pe + gk[3] * el)


func has_event(key: String) -> bool:
	return _flags.has(key)


func _update_phase() -> void:
	if max_self_rate > 0.02 / 60.0:   # ARC の自己発熱判定 0.02 °C/min
		_event("onset")
	if (rapid_active if parameters.rapid_enabled else max_self_rate > 1.0) and not has_event("runaway"):
		_event("runaway")
		heater_on = false
	if t_max > peak_t:
		peak_t = t_max
	elif has_event("runaway") and t_max < peak_t - 20.0 and not has_event("peak"):
		_event("peak")

	if has_event("runaway"):
		if has_event("peak") and t_max < peak_t - 60.0 and n_dot_out < 0.01:
			phase = "cooling"
		else:
			phase = "runaway"
	elif vent_open:
		phase = "venting"
	elif has_event("onset"):
		phase = "self_heating"
	else:
		phase = "heating"
