extends RefCounted
## 14直列 4680 密閉パックの類焼（熱連鎖）モデル
##  - 各セル: 高さ方向 NZ 段 × 半径方向 2 ノード（中心部 core / 外周部 shell）
##  - 反応・内部短絡・セル内ガス・セル防爆弁は単セルモデル(sim.gd)と同じ式・定数
##  - セル間: ホルダー経由の伝導 + 向かい合う面の放射 + バスバー
##  - 冷却板(上面) / パック内ガス(1ノード) / 筐体(1ノード)
##  - 噴流の当たり: 弁から出たガスのエンタルピーの一部を隣接セル底部と床板へ
##  - パック圧力解放弁: 破裂圧で開放、オリフィス流れで外へ
##  - 缶の破裂: 単セルと同じ判定（パック内圧との差圧）。破裂口からの噴流は隣接セルの同じ高さの側面に当たる

const C := preload("res://sim.gd")
const Parameters := preload("res://cell_parameters.gd")

var parameters: Parameters
var cell_rapid := PackedByteArray()
var cell_rapid_started_at := PackedFloat64Array()

const NCELL := 14
const COLS := 7
const NZ := 5
const PITCH := 0.048

# --- セル内（2ノード化）---
const R_MID := C.RADIUS * 0.7071   # core / shell の境界（体積を半分ずつ）
const DR_CS := 0.003               # core-shell 実効距離（2ノード化で鈍る広がりを補正）

# --- 熱経路 ---
const G_CONTACT := 3.0             # 隣接セル間 W/K（アルミ製セルホルダーで密着保持。放熱用だが隣へも熱を運ぶ）
const G_CONTACT_RESIN := 0.8       # 樹脂ホルダー＋熱伝導ポッティング
const G_CONTACT_INS := 0.02        # セル間断熱シート（マイカ／エアロゲル）あり
const RAD_AREA := 0.006            # 放射で向かい合う実効面積 m2
const RAD_INS_FACTOR := 0.05       # 断熱シートで放射も遮る
const G_BUSBAR := 0.05             # 直列バスバー W/K
const G_COOL := 0.5                # セル上端→冷却板 W/K
const T_COOLANT := 298.15
const H_GAS := 25.0                # パック内ガスとの熱伝達 W/m2K
const IMPINGE_NB := 0.3            # 噴流（ガス＋噴出物）エンタルピー → 隣接セル底部（共通ベント流路）
const IMPINGE_WALL := 0.2          # 同 → 床板
const IMPINGE_NB_PART := 0.08      # 類焼対策あり（ベント流路を仕切り、噴流を排気側へ導く）
const IMPINGE_SIDE := 0.5          # 側面破裂の噴流 → 隣接セルの同じ高さの側面（間に遮るものがない）
const IMPINGE_SIDE_INS := 0.1      # 同（セル間断熱シートが大半を受け止める）
# 噴出物（電極材の粒）: 熱暴走の進行（SOCの減少）に比例して合計 EJECTA_MASS を噴出し、セルの熱を持ち出す
const EJECTA_MASS := 0.12          # kg（セル質量の約1/3）
const CP_SOLID := 1000.0
const EJECTA_TAU := 1.0            # 開弁前に溜まった噴出物を出し切る時定数 s（1ステップでの一括放出を防ぐ）
# パック用セルはセラミックコートなしPEセパレータを想定（崩壊温度が低い）
const T_ISC_PACK := 443.15

# --- 筐体 ---
const V_PACK := 2.9e-3             # パック内の空間 m3
const WALL_C := 1400.0             # アルミ筐体の熱容量 J/K
const WALL_AREA_IN := 0.2
const WALL_AREA_OUT := 0.25
const P_PACK_BURST := 101325.0 + 15000.0   # 15 kPa(gauge) で開放
const PACK_VENT_AREA := 2.0e-3     # φ50mm
const PACK_VENT_CD := 0.7
const CV_GAS := C.CP_GAS_MOL - C.R_GAS

# ---------------- 設定（実行中に切り替え可）----------------
var insulation := false
# 調整用（既定値は定数）
var g_contact := G_CONTACT
var impinge_nb := IMPINGE_NB
var impinge_side := IMPINGE_SIDE
var t_isc := T_ISC_PACK            # parameters.isc_temp_c から設定。変更は Parameters 経由で行う
var cooling := true

# ---------------- ノード状態 ----------------
var temp := PackedFloat64Array()
var hist := PackedFloat64Array()
var c_sei := PackedFloat64Array()
var c_ne := PackedFloat64Array()
var t_sei := PackedFloat64Array()
var alpha := PackedFloat64Array()
var c_e := PackedFloat64Array()
var soc := PackedFloat64Array()
var isc := PackedByteArray()
var _flux := PackedFloat64Array()
var _gsum := PackedFloat64Array()
var _eimp := PackedFloat64Array()   # 当ステップ内で受け渡す熱量 [J]
var _vol := PackedFloat64Array()   # [core, shell]
var _cap := PackedFloat64Array()   # [core, shell] J/K

# ---------------- セル状態 ----------------
var cell_ngas := PackedFloat64Array()
var cell_solvent := PackedFloat64Array()
var cell_vent := PackedByteArray()
var cell_p := PackedFloat64Array()
var cell_ndot := PackedFloat64Array()
var cell_ndot_smooth := PackedFloat64Array()
var cell_tavg := PackedFloat64Array()
var cell_tmax := PackedFloat64Array()
var cell_soc := PackedFloat64Array()
var cell_self := PackedFloat64Array()
var cell_runaway_t := PackedFloat64Array()   # -1 = 未発生
var cell_tjet := PackedFloat64Array()
var cell_soc_prev := PackedFloat64Array()
var cell_ejecta_rate := PackedFloat64Array()   # kg/s
var cell_ejecta_pending := PackedFloat64Array() # 開弁までセル内に保持する噴出物 [kg]
var cell_rupture := PackedByteArray()
var cell_rupture_z := PackedInt32Array()      # 破裂した段（-1 = 未破裂）
var cell_side_share := PackedFloat64Array()   # 噴出のうち破裂口から出る割合
var cell_burst := PackedFloat64Array()        # 現在の缶壁温度での破裂差圧 Pa
var cell_rupture_area := PackedFloat64Array() # 現在の破裂口の面積 mm²
var cell_p_peak := PackedFloat64Array()       # 排気後のセル内圧の最大 Pa
var cell_pos := PackedVector2Array()         # (x, z) [m]
var neighbors: Array = []                    # [a, b, 重み]
var nb_of: Array = []                        # セルごとの [相手, 重み] 一覧

# ---------------- パック状態 ----------------
var t := 0.0
var n_pack := 0.0
var t_pack := C.T_AMB
var p_pack := C.P_ATM
var t_wall := C.T_AMB
var pack_vent := false
var pack_ndot := 0.0
var pack_ndot_smooth := 0.0
var pack_v := 0.0
var pack_v_smooth := 0.0
var n_smoke := 0.0              # パック内のベントガス量 mol
var mass_out := 0.0
var ejecta_mass := 0.0

var max_rate := 0.0
var t_max := C.T_AMB
var triggered_cell := -1
var runaway_count := 0
var last_runaway_t := -1.0
var phase := "standby"
var events: Array = []          # [時刻, キー, セル]

# 幾何
var _dz := 0.0
var _g_cs := 0.0
var _g_ax := PackedFloat64Array()
var _a_end := PackedFloat64Array()
var _a_side := 0.0
var _gk := PackedFloat64Array()   # ガス係数 sei, ne, pe, e
var _e_isc_vol := 0.0
var _dt_diff := 0.2


func _init(settings: Parameters = null) -> void:
	parameters = (settings if settings != null else Parameters.new(true)).validated_copy()
	t_isc = parameters.isc_temp_c + 273.15
	cell_rapid.resize(NCELL)
	cell_rapid_started_at.resize(NCELL)
	cell_rapid_started_at.fill(-1.0)
	var n := NCELL * NZ * 2
	for arr_name in ["temp", "hist", "c_sei", "c_ne", "t_sei", "alpha", "c_e", "soc", "_flux", "_gsum", "_eimp"]:
		var a := PackedFloat64Array()
		a.resize(n)
		set(arr_name, a)
	isc.resize(n)
	for arr_name in ["cell_ngas", "cell_solvent", "cell_p", "cell_ndot", "cell_ndot_smooth", "cell_tavg", "cell_tmax", "cell_soc", "cell_self", "cell_runaway_t", "cell_tjet", "cell_soc_prev", "cell_ejecta_rate", "cell_ejecta_pending", "cell_side_share", "cell_burst", "cell_rupture_area", "cell_p_peak"]:
		var a := PackedFloat64Array()
		a.resize(NCELL)
		set(arr_name, a)
	cell_vent.resize(NCELL)
	cell_rupture.resize(NCELL)
	cell_rupture_z.resize(NCELL)
	cell_rupture_z.fill(-1)
	cell_burst.fill(parameters.burst_pa(C.T_AMB))

	_dz = C.HEIGHT / NZ
	var rc := C.R_CORE
	var rr := C.RADIUS
	_vol = PackedFloat64Array([PI * (R_MID * R_MID - rc * rc) * _dz, PI * (rr * rr - R_MID * R_MID) * _dz])
	_cap = PackedFloat64Array([_vol[0] * C.RHO * C.CP, _vol[1] * C.RHO * C.CP])
	_a_end = PackedFloat64Array([PI * (R_MID * R_MID - rc * rc), PI * (rr * rr - R_MID * R_MID)])
	_g_ax = PackedFloat64Array([C.K_Z * _a_end[0] / _dz, C.K_Z * _a_end[1] / _dz])
	_g_cs = C.K_R * 2.0 * PI * R_MID * _dz / DR_CS
	_a_side = 2.0 * PI * rr * _dz

	var v_total := PI * (rr * rr - rc * rc) * C.HEIGHT
	_gk = PackedFloat64Array([
		C.GAS_SEI / (C.C_SEI0 * v_total), C.GAS_NE / (C.C_NE0 * v_total),
		C.GAS_PE / ((1.0 - C.ALPHA0) * v_total), C.GAS_E / v_total])
	_e_isc_vol = parameters.electrical_wh * 3600.0 * parameters.heat_fraction / v_total

	for k in n:
		temp[k] = C.T_AMB
		hist[k] = C.T_AMB
		c_sei[k] = C.C_SEI0
		c_ne[k] = C.C_NE0
		t_sei[k] = C.T_SEI0
		alpha[k] = C.ALPHA0
		c_e[k] = 1.0
		soc[k] = 1.0
	for c in NCELL:
		cell_ngas[c] = C.P_ATM * C.V_FREE / (C.R_GAS * C.T_AMB)
		cell_solvent[c] = C.SOLVENT0
		cell_p[c] = C.P_ATM
		cell_tavg[c] = C.T_AMB
		cell_tmax[c] = C.T_AMB
		cell_soc[c] = 1.0
		cell_soc_prev[c] = 1.0
		cell_runaway_t[c] = -1.0
		cell_p_peak[c] = C.P_ATM
		cell_pos.append(cell_xz(c))
	n_pack = C.P_ATM * V_PACK / (C.R_GAS * C.T_AMB)

	# 隣接関係（同列の隣 = 1.0、向かいの列 = 1.0、斜め = 0.25）
	for c in NCELL:
		nb_of.append([])
	for a in NCELL:
		for b in range(a + 1, NCELL):
			var d := cell_pos[a].distance_to(cell_pos[b])
			var w := 0.0
			if d < PITCH * 1.05:
				w = 1.0
			elif d < PITCH * 1.5:
				w = 0.25
			if w > 0.0:
				neighbors.append([a, b, w])
				nb_of[a].append([b, w])
				nb_of[b].append([a, w])


## 直列順（S字）: #1〜#7 が手前の列（左→右）、#8〜#14 が奥の列（右→左）
static func cell_row_col(c: int) -> Vector2i:
	if c < COLS:
		return Vector2i(0, c)
	return Vector2i(1, 2 * COLS - 1 - c)


static func cell_xz(c: int) -> Vector2:
	var rc := cell_row_col(c)
	return Vector2((rc.y - (COLS - 1) * 0.5) * PITCH, PITCH * 0.5 if rc.x == 0 else -PITCH * 0.5)


func idx(c: int, z: int, r: int) -> int:
	return (c * NZ + z) * 2 + r


## 釘刺し：側面から中心まで貫通（高さ中央3段の外周・中心部で内部短絡）
func trigger(c: int) -> void:
	if c < 0 or c >= NCELL:
		return
	if isc[idx(c, NZ / 2, 0)] == 1:
		return
	for z in range(NZ / 2 - 1, NZ / 2 + 2):
		for r in 2:
			isc[idx(c, z, r)] = 1
	if triggered_cell < 0:
		triggered_cell = c
	events.append([t, "nail", c])


func advance(duration: float, max_steps := 60) -> void:
	var remaining := duration
	var steps := 0
	while remaining > 1e-9 and steps < max_steps:
		var dt := minf(remaining, dt_limit())
		_step(dt)
		remaining -= dt
		steps += 1


func dt_limit() -> float:
	var dt := minf(_dt_diff, 1.0)
	if parameters.rapid_enabled:
		for c in NCELL:
			if (cell_rapid[c] == 1 and t - cell_rapid_started_at[c] < parameters.release99_s * 3.0
					or cell_rapid[c] == 0 and cell_tmax[c] >= t_isc - 1.0):
				dt = minf(dt, parameters.release99_s / 100.0)
				break
	if max_rate > 0.0:
		dt = minf(dt, 8.0 / max_rate)
	for c in NCELL:
		if cell_ndot[c] > 1e-3:
			dt = minf(dt, 0.05)
			break
	# 内部短絡の直前／最中のノードがあれば細かく刻む
	for k in temp.size():
		if soc[k] > 0.02 and (isc[k] == 1 or temp[k] > t_isc - 20.0):
			dt = minf(dt, 0.02)
			dt = minf(dt, parameters.isc_tau_s / 20.0)
			break
	return maxf(dt, 1e-5)


func _h_rad(t1: float, t2: float) -> float:
	return C.EMISSIVITY * C.SIGMA * (t1 * t1 + t2 * t2) * (t1 + t2)


func _step(dt: float) -> void:
	var n := temp.size()
	if parameters.rapid_enabled:
		for c in NCELL:
			if cell_rapid[c] == 1:
				continue
			for z in NZ:
				for r in 2:
					if temp[idx(c, z, r)] >= t_isc:
						cell_rapid[c] = 1
						cell_rapid_started_at[c] = t
						_mark_runaway(c, t)
	var g_gas_sum := 0.0
	var gt_gas_sum := 0.0

	# 1) 熱伝導（セル内・境界）
	for c in NCELL:
		for z in NZ:
			for r in 2:
				var k := idx(c, z, r)
				var T := temp[k]
				var q := 0.0
				var gs := 0.0
				var ko := k + (1 if r == 0 else -1)
				q += _g_cs * (temp[ko] - T)
				gs += _g_cs
				if z > 0:
					q += _g_ax[r] * (temp[k - 2] - T)
					gs += _g_ax[r]
				if z < NZ - 1:
					q += _g_ax[r] * (temp[k + 2] - T)
					gs += _g_ax[r]
				var gg := 0.0   # パック内ガスとの結合
				if r == 1:
					gg += H_GAS * _a_side
				if z == 0:
					gg += H_GAS * _a_end[r]
				if z == NZ - 1:
					if cooling:
						q += G_COOL * 0.5 * (T_COOLANT - T)
						gs += G_COOL * 0.5
					else:
						gg += H_GAS * _a_end[r]
				q += gg * (t_pack - T)
				gs += gg
				g_gas_sum += gg
				gt_gas_sum += gg * T
				_flux[k] = q
				_gsum[k] = gs

	# セル間（外周ノード同士）
	var g_c := (G_CONTACT_INS if insulation else g_contact) / NZ
	var rad_f := RAD_AREA / NZ * (RAD_INS_FACTOR if insulation else 1.0)
	for pair in neighbors:
		var a: int = pair[0]
		var b: int = pair[1]
		var w: float = pair[2]
		for z in NZ:
			var ka := idx(a, z, 1)
			var kb := idx(b, z, 1)
			var g := (g_c + _h_rad(temp[ka], temp[kb]) * rad_f) * w
			var q := g * (temp[kb] - temp[ka])
			_flux[ka] += q
			_flux[kb] -= q
			_gsum[ka] += g
			_gsum[kb] += g
	# バスバー（上端どうし）
	for c in NCELL - 1:
		var ka := idx(c, NZ - 1, 1)
		var kb := idx(c + 1, NZ - 1, 1)
		var q := G_BUSBAR * (temp[kb] - temp[ka])
		_flux[ka] += q
		_flux[kb] -= q

	# 2) 反応＋温度更新
	var rcp := C.RHO * C.CP
	var mrate := 0.0
	var dt_d := INF
	var cell_gas := PackedFloat64Array()
	cell_gas.resize(NCELL)
	for c in NCELL:
		var e_self_max := 0.0
		var tsum := 0.0
		var tmax := 0.0
		var socsum := 0.0
		for z in NZ:
			for r in 2:
				var k := idx(c, z, r)
				var T := temp[k]
				var res := _react(k, T, dt)
				var Tn := T + _flux[k] * dt / _cap[r] + res.x / rcp
				temp[k] = Tn
				if Tn > hist[k]:
					hist[k] = Tn
				mrate = maxf(mrate, absf(Tn - T) / dt)
				e_self_max = maxf(e_self_max, res.x / rcp / dt)
				cell_gas[c] += res.y * _vol[r]
				tsum += Tn * _vol[r]
				tmax = maxf(tmax, Tn)
				socsum += soc[k] * _vol[r]
				dt_d = minf(dt_d, 0.4 * _cap[r] / maxf(_gsum[k], 1e-9))
		var vc := (_vol[0] + _vol[1]) * NZ
		cell_tavg[c] = tsum / vc
		cell_tmax[c] = tmax
		cell_soc_prev[c] = cell_soc[c]
		cell_soc[c] = socsum / vc
		cell_self[c] = e_self_max
		if not parameters.rapid_enabled and e_self_max > 1.0:
			_mark_runaway(c, t + dt)
	max_rate = mrate
	_dt_diff = dt_d
	t += dt

	# 3) セルの防爆弁 → パック内へ
	var n_in := 0.0
	var h_in := 0.0
	for k in n:
		_eimp[k] = 0.0
	var q_wall_imp := 0.0
	for c in NCELL:
		cell_ejecta_rate[c] = 0.0
		_cell_vent(c, cell_gas[c], dt)
		var nd := cell_ndot[c]
		cell_ndot_smooth[c] = lerpf(cell_ndot_smooth[c], nd, 1.0 - exp(-dt / 0.15))
		if cell_runaway_t[c] >= 0.0:
			cell_ejecta_pending[c] += EJECTA_MASS * maxf(cell_soc_prev[c] - cell_soc[c], 0.0)
		if cell_vent[c] == 0 and cell_rupture[c] == 0:
			continue
		n_in += nd * dt
		# 噴き出すのは反応している高温部のガス・粒子
		var t_jet := maxf(cell_tavg[c], 0.3 * cell_tavg[c] + 0.7 * cell_tmax[c])
		cell_tjet[c] = t_jet
		var dT_jet := maxf(t_jet - t_pack, 0.0)
		# 基準温度からの顕熱をセルから差し引く。実際に取り出せた量だけ渡す。
		var e_gas := _remove_heat(c, nd * dt * C.CP_GAS_MOL * maxf(t_jet - C.T_AMB, 0.0), C.T_AMB)
		h_in += nd * dt * C.CP_GAS_MOL * C.T_AMB + e_gas
		var e_jet := maxf(e_gas - nd * dt * C.CP_GAS_MOL * (t_pack - C.T_AMB), 0.0)
		# 熱暴走中は噴出物がセルの熱を持ち出す（セルから差し引き、噴流に加える）
		if cell_ejecta_pending[c] > 0.0:
			var m_ej := cell_ejecta_pending[c] * (1.0 - exp(-dt / EJECTA_TAU))
			if cell_ejecta_pending[c] < 1e-5:   # 端数は出し切る
				m_ej = cell_ejecta_pending[c]
			cell_ejecta_pending[c] -= m_ej
			var e_ej := _remove_heat(c, m_ej * CP_SOLID * dT_jet, t_pack)
			cell_ejecta_rate[c] = m_ej / dt
			ejecta_mass += m_ej
			e_jet += e_ej
			h_in += e_ej
		# 噴流の当たり：熱量 [J] で集計し、全セルの放出計算後に反映する。
		# 弁（底面）と破裂口（側面）に面積比で分ける。
		var e_side := e_jet * cell_side_share[c]
		var e_bottom := e_jet - e_side
		var f_nb := IMPINGE_NB_PART if insulation else impinge_nb
		var f_side := IMPINGE_SIDE_INS if insulation else impinge_side
		var wsum := 0.0
		for nb in nb_of[c]:
			wsum += float(nb[1])
		for nb in nb_of[c]:
			var w: float = float(nb[1]) / wsum
			var q := f_nb * e_bottom * w
			# 底部の外周・中心に半々（タブレス集電体で底面と巻回体が熱的に近い）
			_eimp[idx(int(nb[0]), 0, 1)] += q * 0.5
			_eimp[idx(int(nb[0]), 0, 0)] += q * 0.5
			if e_side > 0.0:
				_eimp[idx(int(nb[0]), cell_rupture_z[c], 1)] += f_side * e_side * w
		q_wall_imp += IMPINGE_WALL * e_bottom / dt
		h_in -= (f_nb + IMPINGE_WALL) * e_bottom + f_side * e_side
	for c in NCELL:
		for z in NZ:
			for r in 2:
				var k := idx(c, z, r)
				temp[k] += _eimp[k] / _cap[r]
		_refresh_cell_temperature(c)
	n_smoke += n_in

	# 4) パック内ガス（後退オイラー）
	var g_wall := H_GAS * WALL_AREA_IN
	var n_new := n_pack + n_in
	pack_ndot = 0.0
	pack_v = 0.0
	if not pack_vent and maxf(p_pack, n_new * C.R_GAS * t_pack / V_PACK) >= P_PACK_BURST:
		pack_vent = true
		events.append([t, "pack_vent", -1])
	if pack_vent:
		var flow := _orifice(p_pack, t_pack, C.P_ATM, PACK_VENT_AREA, PACK_VENT_CD)
		if flow > 0.0:
			var n_amb := C.P_ATM * V_PACK / (C.R_GAS * t_pack)
			var kk := flow / maxf(n_pack - n_amb, 1e-12)
			var n2 := minf((n_new + kk * dt * n_amb) / (1.0 + kk * dt), n_new)
			pack_ndot = (n_new - n2) / dt
			n_new = n2
			pack_v = _exit_vel(p_pack, t_pack, C.P_ATM)
	var u_old := n_pack * CV_GAS * t_pack
	var t_new := (u_old + h_in + dt * (gt_gas_sum + g_wall * t_wall)) / (
		n_new * CV_GAS + pack_ndot * dt * C.CP_GAS_MOL + dt * (g_gas_sum + g_wall))
	if n_pack > 0.0:
		n_smoke = maxf(n_smoke - pack_ndot * dt * (n_smoke / maxf(n_pack + n_in, 1e-9)), 0.0)
	n_pack = n_new
	t_pack = t_new
	if pack_vent:
		n_pack = maxf(n_pack, C.P_ATM * V_PACK / (C.R_GAS * t_pack))   # 外気の流入
	p_pack = n_pack * C.R_GAS * t_pack / V_PACK
	mass_out += pack_ndot * dt * C.M_GAS
	var ks := 1.0 - exp(-dt / 0.2)
	pack_ndot_smooth = lerpf(pack_ndot_smooth, pack_ndot, ks)
	pack_v_smooth = lerpf(pack_v_smooth, pack_v, ks)

	# 5) 筐体
	var h_out := C.H_CONV + _h_rad(t_wall, C.T_AMB) * 0.5
	t_wall += dt * (g_wall * (t_pack - t_wall) + q_wall_imp - h_out * WALL_AREA_OUT * (t_wall - C.T_AMB)) / WALL_C

	t_max = 0.0
	for c in NCELL:
		t_max = maxf(t_max, cell_tmax[c])
	_update_phase()


## セルから熱量 e [J] を、周囲より高い分に比例して差し引く
func _remove_heat(c: int, e: float, reference_t: float) -> float:
	var w := 0.0
	for z in NZ:
		for r in 2:
			w += _cap[r] * maxf(temp[idx(c, z, r)] - reference_t, 0.0)
	if w <= 0.0 or e <= 0.0:
		return 0.0
	var f := minf(e / w, 1.0)
	for z in NZ:
		for r in 2:
			var k := idx(c, z, r)
			temp[k] -= f * maxf(temp[k] - reference_t, 0.0)
	return f * w


func _mark_runaway(c: int, at_time: float) -> void:
	if cell_runaway_t[c] >= 0.0:
		return
	cell_runaway_t[c] = at_time
	runaway_count += 1
	last_runaway_t = at_time
	events.append([at_time, "runaway", c])


func _refresh_cell_temperature(c: int) -> void:
	var tsum := 0.0
	var tmax := 0.0
	for z in NZ:
		for r in 2:
			var k := idx(c, z, r)
			tsum += temp[k] * _vol[r]
			tmax = maxf(tmax, temp[k])
			hist[k] = maxf(hist[k], temp[k])
	cell_tavg[c] = tsum / ((_vol[0] + _vol[1]) * NZ)
	cell_tmax[c] = tmax


## 1ノードの反応。戻り値 x=発熱 J/m3, y=ガス mol/m3
func _react(k: int, T: float, dt: float) -> Vector2:
	if cell_rapid[k / (NZ * 2)] == 1:
		return C.release_remaining(self, k, dt, _gk, _e_isc_vol)
	var e := 0.0
	var g := 0.0
	if T > 320.0:
		var inv_rt := 1.0 / (C.R_GAS * T)
		var c := c_sei[k]
		if c > 1e-7:
			var cn := c * exp(-C.A_SEI * exp(-C.E_SEI * inv_rt) * dt)
			e += C.H_SEI * C.W_C * (c - cn)
			g += _gk[0] * (c - cn)
			c_sei[k] = cn
		c = c_ne[k]
		if c > 1e-7:
			var kr := C.A_NE * exp(-C.E_NE * inv_rt) * exp(-t_sei[k] / C.T_SEI0)
			var cn := c * exp(-kr * dt)
			e += C.H_NE * C.W_C * (c - cn)
			g += _gk[1] * (c - cn)
			t_sei[k] += c - cn
			c_ne[k] = cn
		var a := alpha[k]
		if a < 0.9999:
			var kr := C.A_PE * exp(-C.E_PE * inv_rt)
			var an := 1.0 / (1.0 + (1.0 - a) / a * exp(-kr * dt))
			e += C.H_PE * C.W_P * (an - a)
			g += _gk[2] * (an - a)
			alpha[k] = an
		c = c_e[k]
		if c > 1e-7:
			var cn := c * exp(-C.A_E * exp(-C.E_E * inv_rt) * dt)
			e += C.H_E * C.W_E * (c - cn)
			g += _gk[3] * (c - cn)
			c_e[k] = cn
	if isc[k] == 0 and T > t_isc:
		isc[k] = 1
	if isc[k] == 1 and soc[k] > 1e-6:
		var sn := soc[k] * exp(-dt / parameters.isc_tau_s)
		e += _e_isc_vol * (soc[k] - sn)
		soc[k] = sn
	return Vector2(e, g)


func _p_vap(c: int, T: float) -> float:
	var p := C.P_ATM * exp(-C.L_VAP / C.R_GAS * (1.0 / T - 1.0 / C.T_BOIL))
	return minf(p, C.P_VAP_MAX) * (cell_solvent[c] / C.SOLVENT0)


func _cell_vent(c: int, gas: float, dt: float) -> void:
	cell_ngas[c] += gas
	var tg := cell_tavg[c]
	var pv := _p_vap(c, tg)
	var pg := cell_ngas[c] * C.R_GAS * tg / C.V_FREE
	var p := pg + pv
	cell_p[c] = p
	cell_ndot[c] = 0.0
	# 缶壁（外周ノード）の最高温度で破裂差圧を決め、その段を破裂位置とする
	var wall_t := 0.0
	var wall_z := 0
	for z in NZ:
		var tw := temp[idx(c, z, 1)]
		if tw > wall_t:
			wall_t = tw
			wall_z = z
	cell_burst[c] = parameters.burst_pa(wall_t)
	if cell_vent[c] == 0 and p - p_pack >= parameters.opening_mpa * 1e6:
		cell_vent[c] = 1
		events.append([t, "cell_vent", c])
	if parameters.burst_enabled and cell_rupture[c] == 0 and p - p_pack >= cell_burst[c]:
		cell_rupture[c] = 1
		cell_rupture_z[c] = wall_z
		cell_rupture_area[c] = parameters.rupture_area_mm2
		events.append([t, "cell_rupture", c])
	if cell_vent[c] == 0 and cell_rupture[c] == 0:
		cell_p_peak[c] = maxf(cell_p_peak[c], p)
		return
	var a_vent := parameters.vent_area_mm2 if cell_vent[c] == 1 else 0.0
	var a_rup := cell_rupture_area[c]
	cell_side_share[c] = a_rup / (a_vent + a_rup)
	var flow := _orifice(p, tg, p_pack, (a_vent + a_rup) * 1e-6, C.CD)
	if flow <= 0.0:
		_finish_cell_vent(c)
		return
	var x_g := pg / p
	var n_amb := maxf(p_pack - pv, 0.0) * C.V_FREE / (C.R_GAS * tg)
	var kk := flow * x_g / maxf(cell_ngas[c] - n_amb, 1e-12)
	var n_new := minf((cell_ngas[c] + kk * dt * n_amb) / (1.0 + kk * dt), cell_ngas[c])
	var ng_out := (cell_ngas[c] - n_new) / dt
	cell_ngas[c] = n_new
	var nv_out := minf(flow * (1.0 - x_g), cell_solvent[c] / dt)
	cell_solvent[c] -= nv_out * dt
	cell_ndot[c] = ng_out + nv_out
	cell_p[c] = cell_ngas[c] * C.R_GAS * tg / C.V_FREE + _p_vap(c, tg)
	_finish_cell_vent(c)


func _finish_cell_vent(c: int) -> void:
	cell_p_peak[c] = maxf(cell_p_peak[c], cell_p[c])
	# 排気後も破裂差圧を超えていれば裂け目が広がる（単セルと同じ）
	if cell_rupture[c] == 1 and cell_rupture_area[c] < C.RUPTURE_AREA_MAX_MM2:
		var ratio := (cell_p[c] - p_pack) / maxf(cell_burst[c], 1.0)
		if ratio > 1.0:
			cell_rupture_area[c] = minf(cell_rupture_area[c] * minf(ratio, C.RUPTURE_GROWTH_MAX), C.RUPTURE_AREA_MAX_MM2)


## 圧縮性オリフィス流れ [mol/s]
static func _orifice(p_in: float, T: float, p_out: float, area: float, cd: float) -> float:
	if p_in <= p_out:
		return 0.0
	var rs := C.R_GAS / C.M_GAS
	var g := C.GAMMA
	var pr_crit := pow(2.0 / (g + 1.0), g / (g - 1.0))
	var pr := maxf(p_out / p_in, pr_crit)
	var term := pow(pr, 2.0 / g) - pow(pr, (g + 1.0) / g)
	return cd * area * p_in * sqrt(2.0 * g / ((g - 1.0) * rs * T) * term) / C.M_GAS


static func _exit_vel(p_in: float, T: float, p_out: float) -> float:
	if p_in <= p_out:
		return 0.0
	var rs := C.R_GAS / C.M_GAS
	var g := C.GAMMA
	var pr_crit := pow(2.0 / (g + 1.0), g / (g - 1.0))
	var pr := maxf(p_out / p_in, pr_crit)
	return sqrt(2.0 * g / (g - 1.0) * rs * T * (1.0 - pow(pr, (g - 1.0) / g)))


func _update_phase() -> void:
	if triggered_cell < 0:
		phase = "standby"
	elif runaway_count == 0:
		phase = "trigger"
	elif runaway_count >= NCELL:
		phase = "burnt" if (t - last_runaway_t > 90.0 and pack_ndot_smooth < 0.01) else "all"
	elif t - last_runaway_t > 300.0 and max_rate < 0.5:
		phase = "stopped"
	else:
		phase = "propagating"
